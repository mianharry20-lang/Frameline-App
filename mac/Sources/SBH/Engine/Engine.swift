import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision
import Metal
import CryptoKit

/// GPU develop engine built on Core Image (Metal). Non-destructive: originals are only read.
final class Engine {
    static let shared = Engine()

    let device: MTLDevice?
    let context: CIContext
    /// Thumbnails, analysis and export: the same GPU, but at low priority, so the Mac's own screen drawing
    /// (WindowServer) always gets the GPU first, even while hundreds of photos are processed.
    let background: CIContext
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    let linearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    private let lock = NSLock()
    private var sources: [String: CIImage] = [:]
    private var sourceOrder: [String] = []
    private var cubes: [Int: Data] = [:]
    private var brushCache: [Int: CIImage] = [:]
    private var aiCache: [String: CIImage] = [:]
    private var averageCache: [Int: (Double, Double, Double)] = [:]

    private init() {
        device = MTLCreateSystemDefaultDevice()
        let opts: [CIContextOption: Any] = [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: true, .name: "SBH"]
        if let d = device { context = CIContext(mtlDevice: d, options: opts) } else { context = CIContext(options: opts) }
        var low = opts; low[.priorityRequestLow] = true; low[.name] = "SBH-background"; low[.cacheIntermediates] = false   // batch work: do not keep big in-between pictures in memory
        if let d = device { background = CIContext(mtlDevice: d, options: low) } else { background = CIContext(options: low) }
        memoryThumbs.totalCostLimit = DeviceProfile.shared.thumbCacheBytes
        // memory running short: hand back everything that can be made again
        DeviceProfile.shared.onMemoryPressure.append { [weak self] in
            guard let self else { return }
            self.memoryThumbs.removeAllObjects()
            self.context.clearCaches(); self.background.clearCaches()
            self.lock.lock(); self.aiCache.removeAll(); self.lock.unlock()
        }
    }

    // MARK: - Warm-up

    private let warmGroup = DispatchGroup()
    private var warmStarted = false

    /// The first time Core Image meets a new combination of effects it compiles GPU code for it, which takes
    /// a second or two; after that the same edit renders in a few milliseconds. Editwise does this once,
    /// in the background, right after launch (tiny picture, low priority), so the first preset or slider
    /// the photographer touches is already fast. `wait` blocks until it is done (tests use this).
    func warmUp(wait: Bool = false) {
        lock.lock()
        let first = !warmStarted
        if first { warmStarted = true; warmGroup.enter() }
        lock.unlock()
        if first {
            DispatchQueue.global(qos: .utility).async { [self] in
                defer { warmGroup.leave() }
                let ramp = CIFilter(name: "CILinearGradient", parameters: [
                    "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 384, y: 256),
                    "inputColor0": CIColor(red: 0.02, green: 0.02, blue: 0.03), "inputColor1": CIColor(red: 0.95, green: 0.88, blue: 0.8)])!
                    .outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 384, height: 256))
                var px = [UInt8](repeating: 0, count: 32 * 32 * 4)
                func draw(_ s: DevelopSettings) {
                    let img = output(ramp, s, Options())
                    let k = 32 / max(img.extent.width, img.extent.height, 1)
                    let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
                    context.render(small, toBitmap: &px, rowBytes: 32 * 4,
                                   bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: 32, height: 32),
                                   format: .RGBA8, colorSpace: srgb)
                }
                draw(DevelopSettings())
                for p in Presets.builtin { draw(SettingsDict.applyLook(p.dict, to: DevelopSettings())) }
                var all = DevelopSettings()
                for change in Engine.warmEdits { var s = DevelopSettings(); change(&s); draw(s); change(&all) }
                draw(all)
            }
        }
        if wait { warmGroup.wait() }
    }

    /// One entry per slider group: the edits a photographer is most likely to make first.
    static let warmEdits: [(inout DevelopSettings) -> Void] = [
        { $0.exposure = 0.6 }, { $0.contrast = 40 }, { $0.highlights = -80 }, { $0.shadows = 70 },
        { $0.whites = 40 }, { $0.blacks = -40 }, { $0.temp = 40 }, { $0.tint = 30 },
        { $0.vibrance = 60 }, { $0.saturation = -60 }, { $0.texture = 60 }, { $0.clarity = 60 }, { $0.dehaze = 50 },
        { $0.curveRGB = [CurvePoint(0, 0.2), CurvePoint(0.5, 0.7), CurvePoint(1, 1)] },
        { $0.hsl.sat = [80, 80, 80, 80, 80, 80, 80, 80]; $0.hsl.hue[3] = 60 },
        { $0.grading.shadows.hue = 200; $0.grading.shadows.sat = 60; $0.grading.highlights.hue = 40; $0.grading.highlights.sat = 60 },
        { $0.bw = true }, { $0.sharpenAmount = 120 }, { $0.nrLuminance = 60; $0.nrColor = 60 },
        { $0.vignetteAmount = -60 }, { $0.grainAmount = 60 }, { $0.glowAmount = 80; $0.glowThreshold = 30 },
        { $0.starAmount = 90; $0.starThreshold = 40 }, { $0.lensVignetting = 80 }, { $0.lensDistortion = 40 },
        { $0.tVertical = 30 }, { $0.angle = 8 }, { $0.calibration.redHue = 60; $0.calibration.blueSat = 80 },
    ]

    // MARK: - Sources

    /// Decoded, oriented source. `maxPixels` nil = full resolution.
    func source(url: URL, isRaw: Bool, maxPixels: Int?, settings s: DevelopSettings) -> CIImage? {
        let key = "\(url.path)|\(maxPixels ?? 0)|\(isRaw ? "\(s.lensProfile)|\(Int(s.nrLuminance))|\(Int(s.nrColor))" : "")"
        lock.lock()
        if let c = sources[key] { lock.unlock(); return c }
        lock.unlock()
        var img: CIImage?
        if isRaw, let raw = CIRAWFilter(imageURL: url) {
            let native = raw.nativeSize
            if let mp = maxPixels, max(native.width, native.height) > CGFloat(mp) {
                raw.scaleFactor = Float(CGFloat(mp) / max(native.width, native.height))
            }
            if raw.isLensCorrectionSupported { raw.isLensCorrectionEnabled = s.lensProfile }
            if raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = Float(s.nrLuminance / 100) }
            if raw.isColorNoiseReductionSupported { raw.colorNoiseReductionAmount = Float(s.nrColor / 100) }
            img = raw.outputImage
        }
        if img == nil {
            if let mp = maxPixels, let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: mp,
                                          kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) { img = CIImage(cgImage: cg) }
            } else {
                img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
            }
        }
        guard var out = img else { return nil }
        out = out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY)).insertingIntermediate(cache: true)
        lock.lock()
        if maxPixels == nil {
            // a full-size picture is big (a 45 MP photo is hundreds of MB in memory): keep only the newest one
            for k in sourceOrder where k.contains("|0|") || k.hasSuffix("|0") { sources.removeValue(forKey: k) }
            sourceOrder.removeAll { $0.contains("|0|") || $0.hasSuffix("|0") }
        }
        sources[key] = out; sourceOrder.append(key)
        while sourceOrder.count > 6 { sources.removeValue(forKey: sourceOrder.removeFirst()) }
        lock.unlock()
        return out
    }

    func forget(url: URL) {
        lock.lock()
        for k in sources.keys where k.hasPrefix(url.path + "|") { sources.removeValue(forKey: k) }
        sourceOrder.removeAll { $0.hasPrefix(url.path + "|") }
        lock.unlock()
    }

    // MARK: - Pipeline

    struct Options {
        var before = false
        var cropMode = false
        var showMask: UUID? = nil
        var fullScale: Double = 1      // this image's long edge ÷ the original's long edge
        var maskDir: URL? = nil
        var hdr = false                // render HDR highlights (only for HDR screens and HDR exports)
    }

    /// Everything before geometry (in source space).
    func developed(_ src: CIImage, _ s0: DevelopSettings, _ o: Options) -> CIImage {
        let s = o.before ? s0.beforeVersion : s0.effective
        let ext = src.extent
        let W = Double(ext.width), H = Double(ext.height), L = max(W, H)
        var img = gamutCompress(src)

        // spot removal / healing
        for sp in s.spots { img = applySpot(img, sp, W: W, H: H) }


        // white balance (linear light)
        if s.temp != 0 || s.tint != 0 { img = whiteBalance(img, temp: s.temp, tint: s.tint) }
        // dehaze
        if s.dehaze != 0 { img = dehaze(img, s.dehaze) }
        // exposure
        if s.exposure != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": s.exposure]) }
        // highlights & shadows (local)
        if s.highlights < 0 || s.shadows != 0 {
            img = shadowsHighlights(img, shadows: s.shadows / 100, highlights: min(0, s.highlights) / 100, radius: 0.03)
        }
        // dynamic range: compress tones at a large radius so both ends keep detail
        if s.dynamicRange > 0 {
            let k = s.dynamicRange / 100
            img = shadowsHighlights(img, shadows: 0.7 * k, highlights: -0.75 * k, radius: 0.06)
            // keep some local contrast so the result doesn't look flat
            img = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": L * 0.01, "inputIntensity": 0.25 * k]).cropped(to: ext)
        }
        // clarity & texture (local contrast at two scales)
        if s.clarity != 0 { img = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": L * 0.012, "inputIntensity": s.clarity / 100 * 0.7]) }
        if s.texture != 0 { img = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": max(1, L * 0.0013), "inputIntensity": s.texture / 100 * 1.4]) }
        // noise reduction for non-RAW sources (RAW uses Apple's RAW engine)
        if s.nrLuminance > 0 { img = img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": s.nrLuminance / 100 * 0.05, "inputSharpness": 0.4]) }
        // global colour & tone table
        img = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": ColorLUT.dim, "inputCubeData": cube(for: s), "inputColorSpace": srgb,
        ])
        img = img.cropped(to: ext)

        // local adjustments
        let base = img
        for m in s.masks where !m.hidden && !m.adj.isZero {
            guard let mk = mask(m, base: base, W: W, H: H, dir: o.maskDir) else { continue }
            let adj = localAdjusted(base: img, m.adj, L: L)
            img = adj.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mk]).cropped(to: ext)
        }
        if let sel = o.showMask, let m = s0.masks.first(where: { $0.id == sel }), let mk = mask(m, base: base, W: W, H: H, dir: o.maskDir) {
            let red = CIImage(color: CIColor(red: 1, green: 0.15, blue: 0.2, alpha: 0.55)).cropped(to: ext)
            let tinted = red.applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: img])
            img = tinted.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mk]).cropped(to: ext)
        }

        // sharpening (radius is in original-resolution pixels)
        if s.sharpenAmount > 0 {
            let r = max(0.3, s.sharpenRadius * o.fullScale)
            let amt = s.sharpenAmount / 100 * (0.9 + s.sharpenDetail / 100 * 0.8)
            let sharp = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": r, "inputIntensity": amt])
            if s.sharpenMasking > 0 {
                let edges = img.applyingFilter("CIEdges", parameters: ["inputIntensity": 2 + (100 - s.sharpenMasking) / 100 * 10])
                    .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1 + s.sharpenMasking / 25])
                    .applyingGaussianBlur(sigma: 1).cropped(to: ext)
                img = sharp.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: edges]).cropped(to: ext)
            } else { img = sharp.cropped(to: ext) }
        }
        // lens: profile for the chosen lens, then the manual sliders
        if let lp = LensDB.find(s.lensID) {
            img = applyLensProfile(img, lp, focal: s.lensFocal, distortion: s.lensDistortionAmount / 100, vignette: s.lensVignettingAmount / 100)
        }
        // lens: vignetting correction, distortion, chromatic aberration
        if s.lensVignetting != 0 {
            img = img.applyingFilter("CIVignetteEffect", parameters: [
                "inputCenter": CIVector(x: W / 2, y: H / 2), "inputRadius": hypot(W, H) / 2 * 0.95,
                "inputIntensity": -s.lensVignetting / 100 * 0.8, "inputFalloff": 0.6,
            ]).cropped(to: ext)
        }
        if s.lensDistortion != 0 {
            img = img.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: [
                "inputCenter": CIVector(x: W / 2, y: H / 2), "inputRadius": hypot(W, H) / 2 * 1.05, "inputScale": -s.lensDistortion / 100 * 0.35,
            ]).cropped(to: ext)
        }
        if s.caRemoval != 0 { img = chromatic(img, s.caRemoval, W: W, H: H) }
        return img
    }

    /// Full render: developed + geometry + post-crop effects.
    func output(_ src: CIImage, _ s0: DevelopSettings, _ o: Options) -> CIImage {
        let s = o.before ? s0.beforeVersion : s0.effective
        var img = developed(src, s0, o)
        let W = Double(src.extent.width), H = Double(src.extent.height)
        let g = Geometry(s0, width: W, height: H, cropMode: o.cropMode)
        if g.usePerspective {
            let q = g.quad
            img = img.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputBottomLeft": CIVector(cgPoint: q[0]), "inputBottomRight": CIVector(cgPoint: q[1]),
                "inputTopRight": CIVector(cgPoint: q[2]), "inputTopLeft": CIVector(cgPoint: q[3]),
            ])
        }
        img = img.clampedToExtent().transformed(by: g.affine).cropped(to: g.cropRect)
        img = img.transformed(by: CGAffineTransform(translationX: -g.cropRect.minX, y: -g.cropRect.minY))
        let ext = img.extent
        // post-crop vignette
        if s.vignetteAmount != 0 && !o.cropMode {
            let r = hypot(ext.width, ext.height) / 2 * (0.35 + 0.85 * s.vignetteMidpoint / 100)
            img = img.applyingFilter("CIVignetteEffect", parameters: [
                "inputCenter": CIVector(x: ext.midX, y: ext.midY), "inputRadius": r,
                "inputIntensity": -s.vignetteAmount / 100, "inputFalloff": 0.15 + s.vignetteFeather / 100 * 0.85,
            ]).cropped(to: ext)
        }
        // light effects: glow (bloom) and starburst (rays from bright points)
        if s.glowAmount > 0 && !o.cropMode { img = glow(img, s) }
        if s.starAmount > 0 && !o.cropMode { img = starburst(img, s) }
        // film grain
        if s.grainAmount > 0 && !o.cropMode { img = grain(img, s, fullScale: o.fullScale) }
        // HDR: lift the brightest parts above SDR white
        if s.hdr && o.hdr && !o.cropMode { img = hdrBoost(img, stops: 2 * s.hdrAmount / 100) }
        return img
    }

    /// Soft gamut mapping (working space is linear sRGB): colours a RAW file holds outside sRGB, such as the
    /// deep blue of a navy suit, would otherwise lose their negative channels when clipped and turn electric.
    /// Here they move toward grey at the same brightness, and the most saturated colours ease in softly.
    private static let gamutKernel: CIColorKernel? = try? CIColorKernel(source: """
    kernel vec4 gamutCompress(__sample s) {
        vec3 c = s.rgb;
        float y = dot(c, vec3(0.2126, 0.7152, 0.0722));
        if (y <= 0.0) { return vec4(vec3(0.0), s.a); }
        float m = min(c.r, min(c.g, c.b));
        float r = (y - m) / y;            // 1.0 = on the sRGB edge, above 1 = outside
        float knee = 0.75;
        if (r > knee) {
            float rr = knee + (1.0 - knee) * (1.0 - exp(-(r - knee) / (1.0 - knee)));
            c = y + (c - y) * (rr / r);
        }
        return vec4(c, s.a);
    }
    """)
    func gamutCompress(_ img: CIImage) -> CIImage {
        guard let k = Engine.gamutKernel else { return img }
        return k.apply(extent: img.extent, arguments: [img]) ?? img
    }

    /// Shadows / Highlights / Dynamic Range, Lightroom style.
    /// The brightness of large areas ("base") is found with an edge-aware guided filter, so a tone change
    /// stops at edges instead of leaking across them (no halos, no grey glow around people). The base is
    /// re-mapped by a smooth curve and the fine detail on top is kept as it was. Colour grows less than
    /// brightness when lifted, so dark clothes keep their real colour.
    private static let toneKernels: (pair: CIColorKernel, coef: CIColorKernel, tone: CIColorKernel)? = {
        guard let pair = try? CIColorKernel(source: """
            kernel vec4 lumaPair(__sample s) {
                float y = max(dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0);
                float p = pow(y, 1.0 / 2.2);
                return vec4(p, p * p, 0.0, 1.0);
            }
            """),
              let coef = try? CIColorKernel(source: """
            kernel vec4 guideCoef(__sample m, float eps) {
                float v = max(m.g - m.r * m.r, 0.0);
                float a = v / (v + eps);
                return vec4(a, m.r - a * m.r, 0.0, 1.0);
            }
            """),
              let tone = try? CIColorKernel(source: """
            kernel vec4 shadowTone(__sample s, __sample ab, float sh, float hi) {
                vec3 w = vec3(0.2126, 0.7152, 0.0722);
                float y = max(dot(s.rgb, w), 0.0);
                float p = pow(y, 1.0 / 2.2);
                float base = clamp(ab.r * p + ab.g, 0.0, 1.0);
                float nb = base;
                float ws = (1.0 - base) * (1.0 - base);
                if (sh > 0.0) { nb += ws * ((1.0 - pow(1.0 - base, 1.0 + sh * 1.3)) - base); }
                else if (sh < 0.0) { nb -= ws * (base - pow(base, 1.0 - sh * 0.9)); }
                if (hi < 0.0) { nb -= base * base * (base - pow(base, 1.0 - hi * 1.3)); }
                float np = max(p + (nb - base), 0.0);
                float ny = pow(np, 2.2);
                if (y < 0.000001) { return vec4(vec3(ny), s.a); }
                float k = ny / y;
                float cs = k > 1.0 ? pow(k, 0.45) : k;
                return vec4(ny + (s.rgb - y) * cs, s.a);
            }
            """) else { return nil }
        return (pair, coef, tone)
    }()

    /// - Parameters: shadows / highlights in -1…1, radius as a fraction of the long edge.
    func shadowsHighlights(_ img: CIImage, shadows: Double, highlights: Double, radius: Double) -> CIImage {
        guard let k = Engine.toneKernels, shadows != 0 || highlights < 0 else { return img }
        let ext = img.extent
        let L = max(ext.width, ext.height)
        guard L > 8 else { return img }
        // the guide is worked out on a small copy (same look in preview and export, and fast)
        let sc = min(1, 768 / L)
        let small = sc < 1 ? img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": sc, "inputAspectRatio": 1]) : img
        guard let pair = k.pair.apply(extent: small.extent, arguments: [small]) else { return img }
        let r = max(2, Double(L * sc) * radius)
        func box(_ i: CIImage) -> CIImage {
            i.clampedToExtent().applyingFilter("CIBoxBlur", parameters: ["inputRadius": r]).cropped(to: i.extent)
        }
        let m = box(pair)
        guard let coef = k.coef.apply(extent: m.extent, arguments: [m, 0.012]) else { return img }
        let ab = box(coef).clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: 1 / sc, y: 1 / sc))
            .cropped(to: ext)
        return k.tone.apply(extent: ext, arguments: [img, ab, Float(shadows), Float(highlights)])?.cropped(to: ext) ?? img
    }

    private static let hdrKernel: CIColorKernel? = try? CIColorKernel(source: """
    kernel vec4 hdrBoost(__sample s, float gain) {
        float l = dot(max(s.rgb, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
        float t = smoothstep(0.35, 1.0, l);
        return vec4(s.rgb * (1.0 + (gain - 1.0) * t * t), s.a);
    }
    """)
    /// Extends highlights up to 2^stops × SDR white (working space is linear light).
    func hdrBoost(_ img: CIImage, stops: Double) -> CIImage {
        guard stops > 0.01, let k = Engine.hdrKernel else { return img }
        return k.apply(extent: img.extent, arguments: [img, Float(pow(2, stops))]) ?? img
    }

    /// Bright parts above a threshold, rescaled to 0…1 (everything darker becomes black).
    private func brightParts(_ img: CIImage, threshold t: Double, power: Double = 1) -> CIImage {
        let k = 1 / max(0.02, 1 - t)
        var hi = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputBiasVector": CIVector(x: -t * k, y: -t * k, z: -t * k, w: 0),
        ]).applyingFilter("CIColorClamp")
        if power != 1 { hi = hi.applyingFilter("CIGammaAdjust", parameters: ["inputPower": power]) }
        return hi
    }

    /// Works on a small copy (≈900 px) so big blurs stay fast at any resolution, then scales back up.
    private func atWorkingSize(_ img: CIImage, _ body: (CIImage, Double) -> CIImage) -> CIImage {
        let ext = img.extent
        let L = Double(max(ext.width, ext.height))
        let f = min(1, 900 / max(L, 1))
        let small = img.transformed(by: CGAffineTransform(scaleX: f, y: f))
        let out = body(small, L * f)
        return out.transformed(by: CGAffineTransform(scaleX: 1 / f, y: 1 / f)).cropped(to: ext)
    }

    private func glow(_ img: CIImage, _ s: DevelopSettings) -> CIImage {
        let ext = img.extent
        let t = 0.35 + s.glowThreshold / 100 * 0.6
        let radius: Double = 0.006 + s.glowSize / 100 * 0.06
        let bloom = atWorkingSize(brightParts(img, threshold: t)) { (small: CIImage, L: Double) -> CIImage in
            let r: Double = L * radius
            return small.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": r])
                .cropped(to: small.extent)
        }
        let a: Double = s.glowAmount / 100 * 1.4
        let w: Double = s.glowWarmth / 100 * 0.3
        let tinted = bloom.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: a * (1 + w), y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: a, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: a * (1 - w), w: 0),
        ])
        return tinted.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": img]).cropped(to: ext)
    }

    private func starburst(_ img: CIImage, _ s: DevelopSettings) -> CIImage {
        let ext = img.extent
        let t = 0.6 + s.starThreshold / 100 * 0.38
        let points = max(2, Int(s.starPoints.rounded()))
        let lengthShare: Double = 0.015 + s.starLength / 100 * 0.16
        let startAngle: Double = s.starAngle
        let lines = max(1, points / 2)                            // each motion blur draws a line through the point: 2 rays
        let rays = atWorkingSize(brightParts(img, threshold: t, power: 1.6)) { (small: CIImage, L: Double) -> CIImage in
            let len: Double = L * lengthShare
            let src: CIImage = small.clampedToExtent()
            var sum: CIImage? = nil
            for i in 0..<lines {
                let deg: Double = startAngle + Double(i) * 180 / Double(lines)
                let ang: Double = deg * Double.pi / 180
                let streak: CIImage = src.applyingFilter("CIMotionBlur", parameters: ["inputRadius": len, "inputAngle": ang])
                if let prev = sum {
                    sum = streak.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": prev])
                } else {
                    sum = streak
                }
            }
            return (sum ?? small).cropped(to: small.extent)
        }
        // motion blur spreads a point's light along the ray: give it back so the rays are visible
        let g: Double = s.starAmount / 100 * (2 + s.starLength / 100 * 10)
        let boosted = rays.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: g, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: g, w: 0),
        ]).applyingFilter("CIColorClamp")
        return boosted.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": img]).cropped(to: ext)
    }

    // MARK: - building blocks

    private func whiteBalance(_ img: CIImage, temp: Double, tint: Double) -> CIImage {
        var r = exp(0.30 * temp / 100), g = exp(-0.25 * tint / 100), b = exp(-0.30 * temp / 100)
        let n = 0.2126 * r + 0.7152 * g + 0.0722 * b
        r /= n; g /= n; b /= n
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
        ])
    }
    /// Dehaze lifts the haze (a veil of light, "airlight") off the photo. The veil is taken out in proportion
    /// to brightness, so dark colours (a navy suit, black hair) get deeper but never crushed to pure black,
    /// and every channel keeps its share, so a dark colour does not turn into an electric one.
    /// Skin smoothing: takes out blotches (mid-size detail), keeps fine texture and strong edges. Same formula as Windows.
    private static let smoothKernel: CIColorKernel? = try? CIColorKernel(source: """
    kernel vec4 smoothSkin(__sample s, __sample fine, __sample broad, float k) {
        vec3 d3 = broad.rgb - fine.rgb;
        float d = dot(d3, vec3(0.2126, 0.7152, 0.0722));
        float lum = max(0.02, dot(fine.rgb, vec3(0.2126, 0.7152, 0.0722)));
        float e = d / lum / 0.25;
        float w = k / (1.0 + e * e);
        return vec4(s.rgb + d3 * w, s.a);
    }
    """)
    func smoothSkin(_ img: CIImage, L: Double, amount: Double) -> CIImage {
        guard amount > 0, let k = Engine.smoothKernel else { return img }
        let c = img.clampedToExtent()
        let fine = c.applyingGaussianBlur(sigma: max(0.6, L * 0.0012))
        let broad = c.applyingGaussianBlur(sigma: max(2, L * 0.007))
        return k.apply(extent: img.extent, arguments: [img, fine, broad, Float(min(1, amount / 100))]) ?? img
    }
    private static let dehazeKernel: CIColorKernel? = try? CIColorKernel(source: """
    kernel vec4 dehaze(__sample s, float k, float ka) {
        float y = max(dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0);
        if (y <= 0.0) { return vec4(vec3(0.0), s.a); }
        float yt = (y - ka * y / (y + 2.0 * ka)) / (1.0 - k);
        return vec4(s.rgb * (yt / y), s.a);
    }
    """)
    private func dehaze(_ img: CIImage, _ d: Double) -> CIImage {
        let k = abs(d) / 100 * 0.35, A = 0.85
        if d > 0 {
            let lifted = Engine.dehazeKernel?.apply(extent: img.extent, arguments: [img, Float(k), Float(k * A)]) ?? img
            return lifted.applyingFilter("CIColorControls", parameters: ["inputSaturation": 1 + d / 100 * 0.45])
        }
        let sc = 1 - k, bias = k * A * 0.6
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: sc, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: sc, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: sc, w: 0), "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
        ]).applyingFilter("CIColorControls", parameters: ["inputSaturation": 1 + d / 100 * 0.3])
    }
    private func localAdjusted(base: CIImage, _ a: LocalAdjust, L: Double) -> CIImage {
        var img = base
        if a.temp != 0 || a.tint != 0 { img = whiteBalance(img, temp: a.temp, tint: a.tint) }
        if a.dehaze != 0 { img = dehaze(img, a.dehaze) }
        if a.exposure != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": a.exposure]) }
        if a.highlights < 0 || a.shadows != 0 {
            img = shadowsHighlights(img, shadows: a.shadows / 100, highlights: min(0, a.highlights) / 100, radius: 0.03)
        }
        if a.smooth > 0 { img = smoothSkin(img, L: L, amount: a.smooth) }
        if a.clarity != 0 { img = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": L * 0.012, "inputIntensity": a.clarity / 100 * 0.7]) }
        if a.contrast != 0 || a.whites != 0 || a.blacks != 0 || a.saturation != 0 || a.highlights > 0 {
            img = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": ColorLUT.dim, "inputCubeData": localCube(a), "inputColorSpace": srgb,
            ])
        }
        if a.sharpness != 0 { img = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": max(1, L * 0.0008), "inputIntensity": a.sharpness / 100 * 1.5]) }
        return img.cropped(to: base.extent)
    }

    private func cube(for s: DevelopSettings) -> Data {
        var k = s
        // only colour/tone fields matter for the table
        k.temp = 0; k.tint = 0; k.exposure = 0; k.highlights = max(0, s.highlights); k.shadows = 0
        k.dynamicRange = 0; k.hdr = false; k.hdrAmount = 50
        k.texture = 0; k.clarity = 0; k.dehaze = 0; k.sharpenAmount = 0; k.sharpenRadius = 1; k.sharpenDetail = 0; k.sharpenMasking = 0
        k.nrLuminance = 0; k.nrColor = 0; k.lensID = ""; k.lensFocal = 0; k.lensDistortionAmount = 100; k.lensVignettingAmount = 100; k.lensProfile = true; k.lensDistortion = 0; k.lensVignetting = 0; k.caRemoval = 0
        k.tVertical = 0; k.tHorizontal = 0; k.tScale = 100; k.tOffsetX = 0; k.tOffsetY = 0
        k.vignetteAmount = 0; k.vignetteMidpoint = 50; k.vignetteFeather = 50; k.grainAmount = 0; k.grainSize = 25; k.grainRoughness = 50
        k.glowAmount = 0; k.glowSize = 40; k.glowThreshold = 60; k.glowWarmth = 0
        k.starAmount = 0; k.starLength = 40; k.starPoints = 6; k.starAngle = 15; k.starThreshold = 80
        k.crop = .full; k.angle = 0; k.aspect = ""; k.flipH = false; k.masks = []; k.spots = []; k.off = [:]
        let h = k.hashValue
        lock.lock(); defer { lock.unlock() }
        if let c = cubes[h] { return c }
        let d = ColorLUT.cube(for: k)
        if cubes.count > 24 { cubes.removeAll() }
        cubes[h] = d
        return d
    }
    private func localCube(_ a: LocalAdjust) -> Data {
        let h = Hasher.key(["local", a.contrast, a.whites, a.blacks, a.saturation, max(0, a.highlights)])
        lock.lock(); defer { lock.unlock() }
        if let c = cubes[h] { return c }
        let d = ColorLUT.localCube(a); cubes[h] = d; return d
    }

    // MARK: masks
    func mask(_ m: Mask, base: CIImage, W: Double, H: Double, dir: URL?) -> CIImage? {
        let ext = CGRect(x: 0, y: 0, width: W, height: H)
        let white = CIColor(red: 1, green: 1, blue: 1), black = CIColor(red: 0, green: 0, blue: 0)
        var shape: CIImage?
        switch m.kind {
        case .radial:
            let fe = min(0.98, m.feather / 100)
            let g = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": 1 - fe, "inputRadius1": 1.0,
                "inputColor0": white, "inputColor1": black,
            ])?.outputImage
            let t = CGAffineTransform(scaleX: max(1, m.rx * W), y: max(1, m.ry * W))
                .concatenating(CGAffineTransform(rotationAngle: m.angle * .pi / 180))
                .concatenating(CGAffineTransform(translationX: m.cx * W, y: (1 - m.cy) * H))
            shape = g?.transformed(by: t)
        case .linear:
            shape = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: m.x0 * W, y: (1 - m.y0) * H), "inputPoint1": CIVector(x: m.x1 * W, y: (1 - m.y1) * H),
                "inputColor0": white, "inputColor1": black,
            ])?.outputImage
        case .brush:
            shape = brushMask(m.dabs, W: W, H: H)
            if let s = shape, m.feather > 0 { shape = s.clampedToExtent().applyingGaussianBlur(sigma: m.feather / 100 * max(W, H) * 0.006) }
        case .subject, .people, .sky:
            guard let f = m.aiFile, let dir, Library.isSafeFileName(f) else { return nil }
            shape = aiMask(dir.appendingPathComponent(f), W: W, H: H)
            if let s = shape, m.feather > 0 { shape = s.clampedToExtent().applyingGaussianBlur(sigma: m.feather / 100 * max(W, H) * 0.004) }
        case .luminance, .color:
            shape = CIImage(color: white)
        }
        guard var out = shape?.cropped(to: ext) else { return nil }
        var rr = m.range
        if m.kind == .luminance { rr.mode = 1 } else if m.kind == .color { rr.mode = 2 }
        if rr.mode != 0 {
            let h = rr.hashValue
            lock.lock()
            let data = cubes[h] ?? ColorLUT.rangeCube(rr)
            cubes[h] = data
            lock.unlock()
            let rm = base.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": 32, "inputCubeData": data, "inputColorSpace": srgb])
                .applyingGaussianBlur(sigma: 1.5).cropped(to: ext)
            out = rm.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: ext)
        }
        if m.invert { out = out.applyingFilter("CIColorInvert").cropped(to: ext) }
        return out
    }

    private func brushMask(_ dabs: [BrushDab], W: Double, H: Double) -> CIImage? {
        var hs = Hasher(); hs.combine(dabs); hs.combine(W); hs.combine(H)
        let key = hs.finalize()
        lock.lock()
        if let c = brushCache[key] { lock.unlock(); return c }
        lock.unlock()
        let mw = W >= H ? 1024 : max(16, Int(1024 * W / H)), mh = W >= H ? max(16, Int(1024 * H / W)) : 1024
        let gray = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: nil, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: 0, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: mw, height: mh))
        for d in dabs {
            let c = CGPoint(x: d.x * Double(mw), y: (1 - d.y) * Double(mh)), r = max(1, d.r * Double(mw))
            if d.erase {
                ctx.setBlendMode(.multiply)
                if let g = CGGradient(colorSpace: gray, colorComponents: [CGFloat(1 - d.flow), 1, 1, 1], locations: [0, 1], count: 2) {
                    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
                }
            } else {
                ctx.setBlendMode(.lighten)
                if let g = CGGradient(colorSpace: gray, colorComponents: [CGFloat(d.flow), 1, 0, 1], locations: [0, 1], count: 2) {
                    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
                }
            }
        }
        guard let cg = ctx.makeImage() else { return nil }
        let img = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: W / Double(mw), y: H / Double(mh)))
        lock.lock(); if brushCache.count > 16 { brushCache.removeAll() }; brushCache[key] = img; lock.unlock()
        return img
    }

    private func aiMask(_ url: URL, W: Double, H: Double) -> CIImage? {
        lock.lock()
        let cached = aiCache[url.path]
        lock.unlock()
        let img: CIImage
        if let c = cached { img = c } else {
            guard let i = CIImage(contentsOf: url) else { return nil }
            img = i.insertingIntermediate(cache: true)
            lock.lock(); aiCache[url.path] = img; lock.unlock()
        }
        return img.transformed(by: CGAffineTransform(scaleX: W / img.extent.width, y: H / img.extent.height))
    }

    /// Drops a cached AI mask so a file written again is read again.
    func forgetAIMask(_ url: URL) { lock.lock(); aiCache.removeValue(forKey: url.path); lock.unlock() }

    /// Creates a subject / people / sky mask with on-device AI (Vision) and saves it as PNG.
    func makeAIMask(kind: MaskKind, from src: CIImage, saveTo url: URL) throws {
        let long = max(src.extent.width, src.extent.height)
        let k = min(1, 1536 / long)
        let small = src.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let cg = background.createCGImage(small, from: small.extent, format: .RGBA8, colorSpace: srgb) else { throw SBHError("Could not read the photo") }
        var maskCI: CIImage?
        switch kind {
        case .subject:
            let req = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            try handler.perform([req])
            guard let obs = req.results?.first else { throw SBHError("No subject found in this photo") }
            let pb = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
            maskCI = CIImage(cvPixelBuffer: pb)
        case .people:
            let req = VNGeneratePersonSegmentationRequest()
            req.qualityLevel = .accurate
            req.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try VNImageRequestHandler(cgImage: cg).perform([req])
            guard let pb = req.results?.first?.pixelBuffer else { throw SBHError("No people found in this photo") }
            maskCI = CIImage(cvPixelBuffer: pb)
        case .sky:
            maskCI = skyMask(cg)
        default: break
        }
        guard var m = maskCI else { throw SBHError("The mask could not be created") }
        m = m.transformed(by: CGAffineTransform(scaleX: CGFloat(cg.width) / m.extent.width, y: CGFloat(cg.height) / m.extent.height))
        guard let out = background.createCGImage(m, from: CGRect(x: 0, y: 0, width: cg.width, height: cg.height), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw SBHError("Could not save the mask") }
        CGImageDestinationAddImage(dest, out, nil)
        guard CGImageDestinationFinalize(dest) else { throw SBHError("Could not save the mask") }
        lock.lock(); aiCache.removeValue(forKey: url.path); lock.unlock()
    }

    /// Sky: bright / blue pixels connected to the top edge (flood fill), then softened.
    private func skyMask(_ cg: CGImage) -> CIImage? {
        let w = 384, h = max(8, Int(384 * Double(cg.height) / Double(cg.width)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = ctx.data else { return nil }
        let px = Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        // row 0 of the buffer is the TOP of the image
        var lum = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { lum[i] = (0.2126 * Float(px[i * 4]) + 0.7152 * Float(px[i * 4 + 1]) + 0.0722 * Float(px[i * 4 + 2])) / 255 }
        // local detail: textured walls and siding are not sky
        var grad = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let dx = lum[y * w + min(w - 1, x + 1)] - lum[y * w + max(0, x - 1)]
            let dy = lum[min(h - 1, y + 1) * w + x] - lum[max(0, y - 1) * w + x]
            grad[y * w + x] = abs(dx) + abs(dy)
        } }
        let tex = Engine.boxBlur(grad, w, h, 3)
        // people are never sky
        var people = [Float](repeating: 0, count: w * h)
        do {
            let req = VNGeneratePersonSegmentationRequest()
            req.qualityLevel = .balanced
            req.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try VNImageRequestHandler(cgImage: cg).perform([req])
            if let pb = req.results?.first?.pixelBuffer {
                let pm = Engine.readMask(pb, w: w, h: h)   // top-down, like px
                for i in 0..<(w * h) { people[i] = Float(pm[i]) / 255 }
            }
        } catch {}
        func cand(_ i: Int) -> Bool {
            if tex[i] > 0.022 || people[i] > 0.4 { return false }
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let y = Double(lum[i])
            let mx = max(r, g, b), mn = min(r, g, b), sat = mx > 0 ? (mx - mn) / mx : 0
            let blue = b > r * 1.05 && b >= g * 0.92 && y > 0.25 && sat > 0.12
            let bright = y > 0.8 && sat < 0.22
            let warmSky = y > 0.55 && r > b && sat > 0.1 && sat < 0.45 && g > b   // sunset / overcast
            return blue || ((bright || warmSky) && tex[i] < 0.015)
        }
        var mask = [UInt8](repeating: 0, count: w * h)
        var stack: [Int] = []
        for x in 0..<w where cand(x) { stack.append(x); mask[x] = 255 }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                let j = ny * w + nx
                if mask[j] == 0 && cand(j) { mask[j] = 255; stack.append(j) }
            }
        }
        // The texture test above looks at a 7-pixel box, so it also refuses clear sky next to every roof and tree, which
        // left a bright halo around them. Grow the sky back up to the real edge: only into pixels of the same colour.
        var edge = (0..<(w * h)).filter { mask[$0] > 0 }
        for _ in 0..<6 {
            var next: [Int] = []
            for i in edge {
                let x = i % w, y = i / w
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                    let j = ny * w + nx
                    if mask[j] > 0 || people[j] > 0.4 { continue }
                    let d = (0..<3).map { abs(Int(px[i * 4 + $0]) - Int(px[j * 4 + $0])) }.max() ?? 255
                    if d <= 14 { mask[j] = 255; next.append(j) }
                }
            }
            if next.isEmpty { break }
            edge = next
        }
        // fill small holes (birds, wires, leaves)
        let closed = Engine.boxBlur(mask.map { Float($0) / 255 }, w, h, 2)
        for i in 0..<(w * h) where closed[i] > 0.6 && people[i] < 0.4 { mask[i] = 255 }
        guard mask.filter({ $0 > 0 }).count >= w * h / 100 else { return nil }
        let gray = CGColorSpaceCreateDeviceGray()
        guard let provider = CGDataProvider(data: Data(mask) as CFData),
              let mcg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: gray,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                                shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: mcg).clampedToExtent().applyingGaussianBlur(sigma: 2).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// Mean over a (2r+1)² box, edges clamped.
    static func boxBlur(_ s: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var t = [Float](repeating: 0, count: w * h), o = t
        for y in 0..<h {
            var acc: Float = 0
            for x in -r...r { acc += s[y * w + min(max(x, 0), w - 1)] }
            for x in 0..<w {
                t[y * w + x] = acc / Float(2 * r + 1)
                acc += s[y * w + min(w - 1, x + r + 1)] - s[y * w + max(0, x - r)]
            }
        }
        for x in 0..<w {
            var acc: Float = 0
            for y in -r...r { acc += t[min(max(y, 0), h - 1) * w + x] }
            for y in 0..<h {
                o[y * w + x] = acc / Float(2 * r + 1)
                acc += t[min(h - 1, y + r + 1) * w + x] - t[max(0, y - r) * w + x]
            }
        }
        return o
    }

    // MARK: healing
    private func applySpot(_ img: CIImage, _ sp: Spot, W: Double, H: Double) -> CIImage {
        let ext = img.extent
        let d = CGPoint(x: sp.x * W, y: (1 - sp.y) * H), s = CGPoint(x: sp.sx * W, y: (1 - sp.sy) * H)
        let r = max(2, sp.r * W)
        var patch = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: d.x - s.x, y: d.y - s.y))
        if sp.heal {
            let a = average(img, CGRect(x: d.x - r * 1.4, y: d.y - r * 1.4, width: r * 2.8, height: r * 2.8), key: Hasher.key(["d", sp.x, sp.y, sp.r, W]))
            let b = average(img, CGRect(x: s.x - r * 1.4, y: s.y - r * 1.4, width: r * 2.8, height: r * 2.8), key: Hasher.key(["s", sp.sx, sp.sy, sp.r, W]))
            func ratio(_ x: Double, _ y: Double) -> Double { min(2, max(0.5, (x + 0.002) / (y + 0.002))) }
            patch = patch.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: ratio(a.0, b.0), y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: ratio(a.1, b.1), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: ratio(a.2, b.2), w: 0),
            ])
        }
        let fe = min(0.95, sp.feather / 100)
        guard let m = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(cgPoint: d), "inputRadius0": r * (1 - fe), "inputRadius1": r,
            "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: 0, green: 0, blue: 0),
        ])?.outputImage else { return img }
        return patch.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: m]).cropped(to: ext)
    }

    private func average(_ img: CIImage, _ rect: CGRect, key: Int) -> (Double, Double, Double) {
        lock.lock()
        if let c = averageCache[key] { lock.unlock(); return c }
        lock.unlock()
        let r = rect.intersection(img.extent)
        guard !r.isNull, r.width > 0 else { return (1, 1, 1) }
        let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
        var px = [Float](repeating: 0, count: 4)
        background.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        let v = (Double(px[0]), Double(px[1]), Double(px[2]))
        lock.lock(); if averageCache.count > 500 { averageCache.removeAll() }; averageCache[key] = v; lock.unlock()
        return v
    }

    private func chromatic(_ img: CIImage, _ amount: Double, W: Double, H: Double) -> CIImage {
        let ext = img.extent, k = amount / 100 * 0.0025
        func channel(_ v: (Double, Double, Double), alpha: Double) -> CIImage {
            img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: v.0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: v.1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: v.2, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
            ])
        }
        func scaled(_ i: CIImage, _ s: Double) -> CIImage {
            i.clampedToExtent().transformed(by: CGAffineTransform(translationX: -W / 2, y: -H / 2)
                .concatenating(CGAffineTransform(scaleX: 1 + s, y: 1 + s))
                .concatenating(CGAffineTransform(translationX: W / 2, y: H / 2))).cropped(to: ext)
        }
        let r = scaled(channel((1, 0, 0), alpha: 0), -k), g = channel((0, 1, 0), alpha: 1), b = scaled(channel((0, 0, 1), alpha: 0), k)
        return r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: g])
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b]).cropped(to: ext)
    }

    private func grain(_ img: CIImage, _ s: DevelopSettings, fullScale: Double) -> CIImage {
        let ext = img.extent
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return img }
        let size = max(0.5, (1 + s.grainSize / 100 * 3) * fullScale)
        let amt = s.grainAmount / 100 * 0.16
        func layer(_ scale: Double, _ a: Double) -> CIImage {
            noise.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).cropped(to: ext)
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: a, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: a, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -a / 2, y: -a / 2, z: -a / 2, w: 0),
                ])
        }
        let rough = s.grainRoughness / 100
        var g = layer(size, amt * (1 - rough * 0.5))
        if rough > 0 { g = layer(size * 0.5, amt * rough * 0.6).applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: g]) }
        return g.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
    }

    // MARK: - Analysis

    struct Histogram { var r = [Float](repeating: 0, count: 256), g = [Float](repeating: 0, count: 256), b = [Float](repeating: 0, count: 256), l = [Float](repeating: 0, count: 256)
        var clipHigh: Float = 0, clipLow: Float = 0 }

    func histogram(_ image: CIImage) -> Histogram {
        let long = max(image.extent.width, image.extent.height)
        let k = min(1, 400 / long)
        let small = image.transformed(by: CGAffineTransform(scaleX: k, y: k)).applyingFilter("CILinearToSRGBToneCurve")
        func hist(_ i: CIImage) -> [Float] {
            let h = i.applyingFilter("CIAreaHistogram", parameters: [kCIInputExtentKey: CIVector(cgRect: i.extent), "inputCount": 256, "inputScale": 1])
            var px = [Float](repeating: 0, count: 256 * 4)
            background.render(h, toBitmap: &px, rowBytes: 256 * 16, bounds: CGRect(x: 0, y: 0, width: 256, height: 1), format: .RGBAf, colorSpace: nil)
            return px
        }
        let rgb = hist(small)
        let lum = hist(small.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0), "inputGVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
            "inputBVector": CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0),
        ]))
        var out = Histogram()
        for i in 0..<256 { out.r[i] = rgb[i * 4]; out.g[i] = rgb[i * 4 + 1]; out.b[i] = rgb[i * 4 + 2]; out.l[i] = lum[i * 4] }
        out.clipHigh = max(out.r[255], out.g[255], out.b[255])
        out.clipLow = out.l[0]
        return out
    }

    /// Auto tone from the histogram of the undeveloped image. Scene-aware: night and low-key photos stay
    /// dark with deep blacks (only lifted a little), high-key photos stay bright, and when the dark parts have
    /// a strong colour cast (a blue night sky, coloured street light) they are not lifted and colour is not boosted.
    func autoTone(_ src: CIImage, base: DevelopSettings) -> DevelopSettings {
        // learned from the photographer's own Lightroom Classic: set what Lightroom's Auto would set
        if let m = LightroomAutoModel.load(), m.samples >= 8 {
            return m.apply(lightroomFeatures(src, base: base), to: base)
        }
        var neutral = DevelopSettings(); neutral.temp = base.temp; neutral.tint = base.tint
        let h = histogram(output(src, neutral, Options()))
        func pct(_ a: [Float], _ q: Float) -> Double {
            let total = max(1e-6, a.reduce(0, +))
            var acc: Float = 0
            for i in 0..<256 { acc += a[i]; if acc >= q * total { return Double(i) / 255 } }
            return 1
        }
        let total = max(1e-6, h.l.reduce(0, +))
        let p01 = pct(h.l, 0.005), p10 = pct(h.l, 0.10), p50 = pct(h.l, 0.5), p90 = pct(h.l, 0.90), p99 = pct(h.l, 0.995)
        let hiFrac = Double(h.l[240...].reduce(0, +) / total), loFrac = Double(h.l[..<16].reduce(0, +) / total)

        // Scene key
        let night = p50 < 0.12 && p99 > 0.6 && p90 < 0.4        // mostly dark with small lights in it (a dim hall is just under-exposed)
        let lowKey = !night && p50 < 0.28 && p90 > 0.55
        let highKey = p50 > 0.68 && p10 > 0.35

        // Colour cast in the shadows: compare the channels' 10th percentiles (sRGB)
        let r10 = pct(h.r, 0.10), g10 = pct(h.g, 0.10), b10 = pct(h.b, 0.10)
        let shadowCast = (max(r10, g10, b10) - min(r10, g10, b10)) / max(0.03, (r10 + g10 + b10) / 3)
        let castyShadows = shadowCast > 0.45

        // Exposure: bring the mid-tones toward a target that suits the scene, and never blow the highlights.
        // A photo whose middle grey is already in a good range keeps its own brightness (a bright, airy
        // wedding photo is meant to be bright); only photos outside the range are brought into it.
        let lo = night ? 0.20 : lowKey ? 0.28 : 0.50, hi = night ? 0.30 : lowKey ? 0.40 : highKey ? 0.84 : 0.78
        let target = min(hi, max(lo, p50))
        var ev = log2(pow(target / max(p50, 0.02), 2.2)) * 0.9
        let maxUp = night ? 0.6 : lowKey ? 0.9 : 1.8
        // under-exposed but with mid-tones still "in range": the whites are dull grey. Lift until the brightest
        // parts are nearly white, without pushing the mid-tones past the top of the range.
        if !night && !lowKey && p99 < 0.88 && p50 < 0.62 {
            let toWhite = log2(pow(0.91 / max(p99, 0.05), 2.2))
            let midRoom = log2(pow(hi / max(p50, 0.02), 2.2))
            if toWhite > ev { ev = max(ev, min(toWhite, midRoom)) }
        }
        let headroom = log2(pow(0.98 / max(p99, 0.05), 2.2))   // stops before the brightest 0.5 % clips
        ev = min(ev, max(0, headroom) + (night ? 0.3 : 0.5), maxUp)
        ev = max(-2, ev)
        let k = pow(2, ev / 2.2)

        var s = base
        s.exposure = (ev * 100).rounded() / 100
        let spread = p99 - p01
        s.contrast = night || lowKey ? min(20, max(0, ((0.7 - spread) * 40).rounded()))
                                     : min(25, max(0, ((0.6 - spread) * 50).rounded()))   // never flatter: keeps the detail
        s.highlights = -min(45, max(0, (hiFrac * 400 + (p99 * k > 0.96 ? 20 : 0) + (night ? 15 : 0)).rounded()))
        // shadows: a strong lift on a dark photo makes halos and shows noise and colour casts
        let shadowCap: Double = night ? 15 : castyShadows ? 20 : 40
        s.shadows = min(shadowCap, max(0, (loFrac * 400 + (p50 < 0.3 ? 10 : 0)).rounded()))
        s.whites = min(35, max(-30, ((0.97 - min(1, p99 * k)) * 110).rounded()))
        // blacks: keep a true black (night skies stay black, not lifted to a coloured grey)
        let blackTarget = night ? 0.0 : lowKey ? 0.015 : 0.03
        s.blacks = min(night || castyShadows ? 0 : 10, max(-40, ((blackTarget - p01 * k) * 300).rounded()))
        if night || castyShadows { s.blacks = min(s.blacks, -8) }
        s.vibrance = base.vibrance   // no extra colour: extra vibrance turned warm light golden
        // then measure the real result and fine-tune highlights, shadows, whites, blacks and faces
        return balanceTone(src, s).settings
    }

    /// Neutral-grey picker: returns temp/tint that make the sampled (undeveloped) colour neutral.
    func whiteBalance(pick rgbLinear: (Double, Double, Double)) -> (Double, Double)? {
        let (R, G, B) = (max(rgbLinear.0, 1e-4), max(rgbLinear.1, 1e-4), max(rgbLinear.2, 1e-4))
        if max(R, G, B) > 0.97 { return nil }
        let t = log(B / R) / 0.6, m = (log(G) - 0.5 * (log(R) + log(B))) / 0.25
        return (min(100, max(-100, (t * 100).rounded())), min(100, max(-100, (m * 100).rounded())))
    }
    func sample(_ image: CIImage, at p: CGPoint, radius: Double = 3) -> (Double, Double, Double) {
        let r = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2).intersection(image.extent)
        guard !r.isNull, r.width > 0 else { return (0, 0, 0) }
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
        var px = [Float](repeating: 0, count: 4)
        background.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return (Double(px[0]), Double(px[1]), Double(px[2]))
    }

    // MARK: - Thumbnails

    /// Hash that stays the same between launches (Swift's hashValue is seeded per process).
    static func stableHash(_ s: DevelopSettings) -> String {
        guard let d = try? JSONEncoder.sbh.encode(s) else { return "0" }
        return SHA256.hash(data: d).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    private let thumbDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SBH/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Thumbnails already decoded this session (≈ the last few thousand), so scrolling back is instant.
    private let memoryThumbs: NSCache<NSString, PlatformImage> = {
        let c = NSCache<NSString, PlatformImage>()
        c.totalCostLimit = 200 << 20
        return c
    }()

    static func thumbKey(_ p: Photo, size: Int) -> String { "\(p.id.uuidString)-\(Engine.stableHash(p.settings))-\(size).jpg" }

    /// Memory-only lookup: no disk, no decoding. Safe to call while drawing.
    func cachedThumbnail(key: String) -> PlatformImage? { memoryThumbs.object(forKey: key as NSString) }

    func thumbnail(for p: Photo, url: URL, maskDir: URL, size: Int = 480) -> PlatformImage? {
        let key = Engine.thumbKey(p, size: size)
        if let m = memoryThumbs.object(forKey: key as NSString) { return m }
        let cacheURL = thumbDir.appendingPathComponent(key)
        if let img = PlatformImage.load(cacheURL) {
            remember(img, key)
            return img
        }
        guard let src = source(url: url, isRaw: p.isRaw, maxPixels: size * 2, settings: p.settings) else { return nil }
        let long = Double(max(src.extent.width, src.extent.height))
        var o = Options(); o.maskDir = maskDir; o.fullScale = long / Double(max(p.width, p.height, 1))
        var out = p.edited ? output(src, p.settings, o) : output(src, p.settings.beforeVersion, o)
        let k = Double(size) / Double(max(out.extent.width, out.extent.height))
        if k < 1 { out = out.transformed(by: CGAffineTransform(scaleX: k, y: k)) }
        guard let cg = background.createCGImage(out, from: out.extent.integral, format: .RGBA8, colorSpace: srgb) else { return nil }
        if let data = ImageFile.jpeg(cg, quality: 0.8) { try? data.write(to: cacheURL) }
        let ns = PlatformImage.from(cg)
        remember(ns, key)
        return ns
    }

    private func remember(_ img: PlatformImage, _ key: String) {
        let px = img.pixelCount
        memoryThumbs.setObject(img, forKey: key as NSString, cost: max(1, px * 4))
    }

    // MARK: - Export

    struct ExportOptions: Codable, Equatable {
        enum Format: String, Codable, CaseIterable {
            case jpeg = "JPEG", heic = "HEIC", heicHDR = "HEIC (HDR)", tiff = "TIFF (16-bit)", png = "PNG"
            var fileExtension: String {
                switch self { case .jpeg: return "jpg"; case .heic, .heicHDR: return "heic"; case .tiff: return "tif"; case .png: return "png" }
            }
        }
        enum Space: String, Codable, CaseIterable { case srgb = "sRGB", p3 = "Display P3" }
        var format: Format = .jpeg
        var quality: Double = 100        // full quality like Lightroom's 100 (no colour subsampling)
        var resize = false
        var longEdge: Double = 2048
        var space: Space = .srgb
        var naming = 0                  // 0 original, 1 name-edit, 2 custom+seq
        var custom = "Shot-by-Haris"
        var watermark = false
        var watermarkText = "© Shot by Haris"
        var watermarkSize: Double = 3   // % of long edge
        var watermarkOpacity: Double = 70
        var copyright = "Shot by Haris"
        var keepMetadata = false   // privacy: client photos leave without camera/GPS data unless asked
        var outputSharpen = 0           // 0 none, 1 screen, 2 print
        var watermarkPos = 0            // 0 bottom right, 1 bottom left, 2 bottom centre, 3 top right, 4 top left, 5 centre
        var logoPath = ""               // PNG logo ("" = none)
        var logoSize: Double = 12       // width, % of the long edge
        var social = 0                  // 0 original, 1 4:5, 2 9:16, 3 1:1, 4 1.91:1
        var socialFit = 0               // 0 fill (crop), 1 whole photo + blurred border, 2 whole photo + white border

        static let socialSizes: [(id: Int, title: String, w: Double, h: Double)] = [
            (0, "Original shape", 0, 0), (1, "Instagram portrait 4:5 (1080×1350)", 1080, 1350), (2, "Story / Reel 9:16 (1080×1920)", 1080, 1920),
            (3, "Square 1:1 (1080×1080)", 1080, 1080), (4, "Landscape 1.91:1 (1080×566)", 1080, 566),
        ]
        static let socialFits = ["Fill (crop the edges)", "Whole photo, blurred border", "Whole photo, white border"]
        static let positions = ["Bottom right", "Bottom left", "Bottom centre", "Top right", "Top left", "Centre"]

        init() {}
        // settings saved by older versions lack the newer keys
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            let o = ExportOptions()
            format = try c.decodeIfPresent(Format.self, forKey: .format) ?? o.format
            quality = try c.decodeIfPresent(Double.self, forKey: .quality) ?? o.quality
            if quality == 90 { quality = 100 }   // 90 was the old default: it softened colour edges and fine detail
            resize = try c.decodeIfPresent(Bool.self, forKey: .resize) ?? o.resize
            longEdge = try c.decodeIfPresent(Double.self, forKey: .longEdge) ?? o.longEdge
            space = try c.decodeIfPresent(Space.self, forKey: .space) ?? o.space
            naming = try c.decodeIfPresent(Int.self, forKey: .naming) ?? o.naming
            custom = try c.decodeIfPresent(String.self, forKey: .custom) ?? o.custom
            watermark = try c.decodeIfPresent(Bool.self, forKey: .watermark) ?? o.watermark
            watermarkText = try c.decodeIfPresent(String.self, forKey: .watermarkText) ?? o.watermarkText
            watermarkSize = try c.decodeIfPresent(Double.self, forKey: .watermarkSize) ?? o.watermarkSize
            watermarkOpacity = try c.decodeIfPresent(Double.self, forKey: .watermarkOpacity) ?? o.watermarkOpacity
            copyright = try c.decodeIfPresent(String.self, forKey: .copyright) ?? o.copyright
            keepMetadata = try c.decodeIfPresent(Bool.self, forKey: .keepMetadata) ?? o.keepMetadata
            outputSharpen = try c.decodeIfPresent(Int.self, forKey: .outputSharpen) ?? o.outputSharpen
            watermarkPos = try c.decodeIfPresent(Int.self, forKey: .watermarkPos) ?? o.watermarkPos
            logoPath = try c.decodeIfPresent(String.self, forKey: .logoPath) ?? o.logoPath
            logoSize = try c.decodeIfPresent(Double.self, forKey: .logoSize) ?? o.logoSize
            social = try c.decodeIfPresent(Int.self, forKey: .social) ?? o.social
            socialFit = try c.decodeIfPresent(Int.self, forKey: .socialFit) ?? o.socialFit
        }

        /// Bottom-left origin of a w×h mark at `pos` in a W×H picture, margin m.
        static func place(_ pos: Int, W: Double, H: Double, w: Double, h: Double, m: Double) -> CGPoint {
            switch pos {
            case 1: return CGPoint(x: m, y: m)
            case 2: return CGPoint(x: (W - w) / 2, y: m)
            case 3: return CGPoint(x: W - w - m, y: H - h - m)
            case 4: return CGPoint(x: m, y: H - h - m)
            case 5: return CGPoint(x: (W - w) / 2, y: (H - h) / 2)
            default: return CGPoint(x: W - w - m, y: m)
            }
        }
    }

    /// Logo and / or text (logo above the text) at the chosen position; image origin at 0,0.
    func watermark(_ img: CIImage, _ x: ExportOptions) -> CIImage {
        let ext = img.extent
        let W = Double(ext.width), H = Double(ext.height), longEdge = max(W, H)
        let a = x.watermarkOpacity / 100
        let fs = max(10, longEdge * x.watermarkSize / 100)
        var text: CIImage?
        let words = x.watermarkText.trimmingCharacters(in: .whitespaces)
        if !words.isEmpty, let t = CIFilter(name: "CITextImageGenerator", parameters: ["inputText": words, "inputFontName": "HelveticaNeue-Medium", "inputFontSize": fs, "inputScaleFactor": 1.0])?.outputImage {
            text = t.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a),
                "inputBiasVector": CIVector(x: a, y: a, z: a, w: 0),
            ])
        }
        var logo: CIImage?
        if !x.logoPath.isEmpty, let l = CIImage(contentsOf: URL(fileURLWithPath: x.logoPath)), l.extent.width > 0 {
            let k = longEdge * x.logoSize / 100 / Double(l.extent.width)
            logo = l.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": k, "inputAspectRatio": 1.0])
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
        }
        guard text != nil || logo != nil else { return img }
        let tw = Double(text?.extent.width ?? 0), th = Double(text?.extent.height ?? 0)
        let lw = Double(logo?.extent.width ?? 0), lh = Double(logo?.extent.height ?? 0)
        let gap = text != nil && logo != nil ? fs * 0.3 : 0
        let bw = max(tw, lw), bh = th + gap + lh, m = max(fs, longEdge * 0.02) * 0.8
        let o = ExportOptions.place(x.watermarkPos, W: W, H: H, w: bw, h: bh, m: m)
        let cx = Double(o.x) + bw / 2
        var out = img
        if let t = text {
            out = t.transformed(by: CGAffineTransform(translationX: cx - tw / 2 - t.extent.minX, y: Double(o.y) - t.extent.minY))
                .applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: out])
        }
        if let l = logo {
            out = l.transformed(by: CGAffineTransform(translationX: cx - lw / 2 - l.extent.minX, y: Double(o.y) + th + gap - l.extent.minY))
                .applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: out])
        }
        return out.cropped(to: ext)
    }

    /// The photo framed for a social-media size (see ExportOptions.socialSizes); origin at 0,0.
    func socialFrame(_ src: CIImage, size id: Int, fit: Int) -> CIImage {
        guard let s = ExportOptions.socialSizes.first(where: { $0.id == id }), s.w > 0 else { return src }
        let img = src.transformed(by: CGAffineTransform(translationX: -src.extent.minX, y: -src.extent.minY))
        let W = s.w, H = s.h, iw = Double(img.extent.width), ih = Double(img.extent.height)
        let frame = CGRect(x: 0, y: 0, width: W, height: H)
        func scaled(_ k: Double) -> CIImage {
            img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": k, "inputAspectRatio": 1.0])
        }
        func centred(_ i: CIImage) -> CIImage {
            i.transformed(by: CGAffineTransform(translationX: (W - Double(i.extent.width)) / 2 - Double(i.extent.minX), y: (H - Double(i.extent.height)) / 2 - Double(i.extent.minY)))
        }
        let fill = centred(scaled(max(W / iw, H / ih)))
        if fit == 0 { return fill.cropped(to: frame) }
        let bg: CIImage
        if fit == 1 {
            bg = fill.clampedToExtent().applyingGaussianBlur(sigma: 40)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.55, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.55, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.55, w: 0)])
                .cropped(to: frame)
        } else {
            bg = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: frame)
        }
        return centred(scaled(min(W / iw, H / ih))).composited(over: bg).cropped(to: frame)
    }

    func export(_ p: Photo, sourceURL: URL, maskDir: URL, to dest: URL, options x: ExportOptions) throws {
        guard let src = source(url: sourceURL, isRaw: p.isRaw, maxPixels: nil, settings: p.settings) else { throw SBHError("Could not open \(p.name)") }
        var o = Options(); o.maskDir = maskDir; o.fullScale = 1
        o.hdr = x.format == .heicHDR
        var img = output(src, p.settings, o)
        if x.social > 0 {
            img = socialFrame(img, size: x.social, fit: x.socialFit)
        } else if x.resize {
            let k = x.longEdge / Double(max(img.extent.width, img.extent.height))
            if k < 1 { img = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": k, "inputAspectRatio": 1.0]) }
        }
        if x.outputSharpen > 0 {
            let keep = img.extent
            img = img.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": x.outputSharpen == 1 ? 0.8 : 1.6, "inputIntensity": 0.35]).cropped(to: keep)
        }
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let ext = img.extent.integral
        img = img.cropped(to: ext)
        if x.watermark { img = watermark(img, x).cropped(to: ext) }
        if x.format == .heicHDR {
            // 10-bit HEIC in HDR (Rec. 2100 PQ): highlights stay brighter than white on HDR screens.
            guard let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ) else { throw SBHError("HDR is not available on this Mac") }
            let data = try background.heif10Representation(of: img, colorSpace: pq,
                                                         options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): x.quality / 100])
            try data.write(to: dest, options: .atomic)
            return
        }
        let space = x.space == .p3 ? p3 : srgb
        let fmt: CIFormat = x.format == .tiff ? .RGBA16 : .RGBA8
        guard let cg = background.createCGImage(img, from: ext, format: fmt, colorSpace: space) else { throw SBHError("Rendering failed for \(p.name)") }
        let type: UTType
        switch x.format {
        case .jpeg: type = .jpeg
        case .heic, .heicHDR: type = .heic
        case .tiff: type = .tiff
        case .png: type = .png
        }
        guard let d = CGImageDestinationCreateWithURL(dest as CFURL, type.identifier as CFString, 1, nil) else { throw SBHError("Cannot write \(dest.lastPathComponent)") }
        var props: [CFString: Any] = [:]
        if x.keepMetadata, let s = CGImageSourceCreateWithURL(sourceURL as CFURL, nil), let meta = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] {
            for k in [kCGImagePropertyExifDictionary, kCGImagePropertyIPTCDictionary] { if let v = meta[k] { props[k] = v } }
            var tiff = meta[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFOrientation] = 1
            if !x.copyright.isEmpty { tiff[kCGImagePropertyTIFFCopyright] = x.copyright }
            props[kCGImagePropertyTIFFDictionary] = tiff
        } else if !x.copyright.isEmpty {
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCopyright: x.copyright]
        }
        props[kCGImagePropertyOrientation] = 1
        if x.format == .jpeg || x.format == .heic { props[kCGImageDestinationLossyCompressionQuality] = x.quality / 100 }
        CGImageDestinationAddImage(d, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw SBHError("Could not save \(dest.lastPathComponent)") }
    }
}

struct SBHError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

extension Hasher {
    static func key(_ parts: [AnyHashable]) -> Int { var h = Hasher(); for p in parts { h.combine(p) }; return h.finalize() }
}
