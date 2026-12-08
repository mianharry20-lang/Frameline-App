import Foundation
import CoreImage

/// Built-in lens profiles for Lens Corrections. The numbers are typical values for each kind of lens
/// (barrel/pincushion distortion and corner darkening), not measurements of each individual lens.
struct LensProfile: Identifiable, Hashable {
    let id: String
    let make: String
    let name: String
    let minFocal: Double, maxFocal: Double
    // distortion at the short and long end (k1, k2 of r_src = r·(1 + k1·r² + k2·r⁴), r = 1 at the corner)
    let k1Wide: Double, k2Wide: Double, k1Tele: Double, k2Tele: Double
    // corner darkening in stops at the short and long end
    let vigWide: Double, vigTele: Double
    let keys: [String]                       // text that identifies the lens in a photo's EXIF

    /// Distortion and vignetting at a focal length (interpolated for zooms).
    func at(focal: Double) -> (k1: Double, k2: Double, vig: Double) {
        guard maxFocal > minFocal, focal > 0 else { return (k1Wide, k2Wide, vigWide) }
        // distortion changes fastest at the wide end: interpolate on a log scale
        let t = min(1, max(0, log(focal / minFocal) / log(maxFocal / minFocal)))
        return (k1Wide + (k1Tele - k1Wide) * t, k2Wide + (k2Tele - k2Wide) * t, vigWide + (vigTele - vigWide) * t)
    }
}

enum LensDB {
    private enum Kind { case ultraWideZoom, wideZoom, standardZoom, superZoom, travelZoom, kitZoom, teleZoom, superTele, widePrime, prime35, prime50, portrait, tele, macro, phone }

    private static func p(_ make: String, _ name: String, _ f0: Double, _ f1: Double, _ kind: Kind, _ keys: [String]) -> LensProfile {
        let c: (Double, Double, Double, Double, Double, Double)
        switch kind {
        case .ultraWideZoom: c = (-0.075, 0.020, 0.010, 0.000, 1.6, 1.0)
        case .wideZoom: c = (-0.060, 0.015, 0.015, 0.000, 1.4, 0.9)
        case .standardZoom: c = (-0.050, 0.012, 0.025, -0.004, 1.2, 0.8)
        case .superZoom: c = (-0.060, 0.015, 0.035, -0.006, 1.2, 0.8)
        case .travelZoom: c = (-0.080, 0.020, 0.040, -0.008, 1.3, 0.9)
        case .kitZoom: c = (-0.070, 0.018, 0.020, -0.003, 1.0, 0.7)
        case .teleZoom: c = (0.008, 0.000, 0.025, -0.004, 0.7, 0.8)
        case .superTele: c = (0.015, 0.000, 0.020, -0.003, 0.6, 0.7)
        case .widePrime: c = (-0.040, 0.010, -0.040, 0.010, 1.7, 1.7)
        case .prime35: c = (-0.022, 0.006, -0.022, 0.006, 1.5, 1.5)
        case .prime50: c = (-0.010, 0.003, -0.010, 0.003, 1.3, 1.3)
        case .portrait: c = (0.008, 0.000, 0.008, 0.000, 1.4, 1.4)
        case .tele: c = (0.012, 0.000, 0.012, 0.000, 0.9, 0.9)
        case .macro: c = (0.004, 0.000, 0.004, 0.000, 0.6, 0.6)
        case .phone: c = (-0.012, 0.004, -0.012, 0.004, 0.5, 0.5)
        }
        let id = (make + " " + name).lowercased().replacingOccurrences(of: " ", with: "-")
        return LensProfile(id: id, make: make, name: name, minFocal: f0, maxFocal: f1,
                           k1Wide: c.0, k2Wide: c.1, k1Tele: c.2, k2Tele: c.3, vigWide: c.4, vigTele: c.5, keys: keys)
    }

    static let all: [LensProfile] = [
        // Canon
        p("Canon", "RF 15-35mm F2.8 L IS USM", 15, 35, .ultraWideZoom, ["15-35"]),
        p("Canon", "RF 24-70mm F2.8 L IS USM", 24, 70, .standardZoom, ["24-70"]),
        p("Canon", "RF 24-105mm F4 L IS USM", 24, 105, .superZoom, ["24-105"]),
        p("Canon", "RF 24-240mm F4-6.3 IS USM", 24, 240, .travelZoom, ["24-240"]),
        p("Canon", "RF 70-200mm F2.8 L IS USM", 70, 200, .teleZoom, ["70-200"]),
        p("Canon", "RF 100-500mm F4.5-7.1 L IS USM", 100, 500, .superTele, ["100-500"]),
        p("Canon", "RF 35mm F1.8 Macro IS STM", 35, 35, .prime35, ["rf35mm", "35mm f1.8"]),
        p("Canon", "RF 50mm F1.2 L USM", 50, 50, .prime50, ["50mm f1.2"]),
        p("Canon", "RF 50mm F1.8 STM", 50, 50, .prime50, ["50mm f1.8"]),
        p("Canon", "RF 85mm F1.2 L USM", 85, 85, .portrait, ["85mm f1.2"]),
        p("Canon", "RF 100mm F2.8 L Macro IS USM", 100, 100, .macro, ["100mm f2.8 l macro"]),
        p("Canon", "EF 16-35mm f/2.8L III USM", 16, 35, .ultraWideZoom, ["16-35"]),
        p("Canon", "EF 24-70mm f/2.8L II USM", 24, 70, .standardZoom, ["24-70"]),
        p("Canon", "EF 70-200mm f/2.8L IS III USM", 70, 200, .teleZoom, ["70-200"]),
        p("Canon", "EF 50mm f/1.8 STM", 50, 50, .prime50, ["ef50mm", "50mm f/1.8"]),
        p("Canon", "EF-S 18-55mm f/3.5-5.6 IS STM", 18, 55, .kitZoom, ["18-55"]),
        // Nikon
        p("Nikon", "NIKKOR Z 14-24mm f/2.8 S", 14, 24, .ultraWideZoom, ["14-24"]),
        p("Nikon", "NIKKOR Z 24-70mm f/2.8 S", 24, 70, .standardZoom, ["24-70"]),
        p("Nikon", "NIKKOR Z 24-120mm f/4 S", 24, 120, .superZoom, ["24-120"]),
        p("Nikon", "NIKKOR Z 70-200mm f/2.8 VR S", 70, 200, .teleZoom, ["70-200"]),
        p("Nikon", "NIKKOR Z 35mm f/1.8 S", 35, 35, .prime35, ["35mm f/1.8"]),
        p("Nikon", "NIKKOR Z 50mm f/1.8 S", 50, 50, .prime50, ["50mm f/1.8"]),
        p("Nikon", "NIKKOR Z 85mm f/1.8 S", 85, 85, .portrait, ["85mm f/1.8"]),
        p("Nikon", "AF-S NIKKOR 24-70mm f/2.8E ED VR", 24, 70, .standardZoom, ["24-70"]),
        p("Nikon", "AF-S DX NIKKOR 18-55mm f/3.5-5.6G VR", 18, 55, .kitZoom, ["18-55"]),
        p("Nikon", "AF-S NIKKOR 50mm f/1.8G", 50, 50, .prime50, ["50mm f/1.8g"]),
        // Sony
        p("Sony", "FE 16-35mm F2.8 GM II", 16, 35, .ultraWideZoom, ["16-35"]),
        p("Sony", "FE 24-70mm F2.8 GM II", 24, 70, .standardZoom, ["24-70"]),
        p("Sony", "FE 24-105mm F4 G OSS", 24, 105, .superZoom, ["24-105"]),
        p("Sony", "FE 28-70mm F3.5-5.6 OSS", 28, 70, .kitZoom, ["28-70"]),
        p("Sony", "FE 70-200mm F2.8 GM OSS II", 70, 200, .teleZoom, ["70-200"]),
        p("Sony", "FE 200-600mm F5.6-6.3 G OSS", 200, 600, .superTele, ["200-600"]),
        p("Sony", "FE 24mm F1.4 GM", 24, 24, .widePrime, ["24mm f1.4"]),
        p("Sony", "FE 35mm F1.4 GM", 35, 35, .prime35, ["35mm f1.4"]),
        p("Sony", "FE 50mm F1.8", 50, 50, .prime50, ["50mm f1.8"]),
        p("Sony", "FE 85mm F1.4 GM", 85, 85, .portrait, ["85mm f1.4"]),
        p("Sony", "FE 90mm F2.8 Macro G OSS", 90, 90, .macro, ["90mm f2.8 macro"]),
        p("Sony", "E PZ 16-50mm F3.5-5.6 OSS", 16, 50, .kitZoom, ["16-50"]),
        // Fujifilm
        p("Fujifilm", "XF 10-24mm F4 R OIS WR", 10, 24, .ultraWideZoom, ["10-24"]),
        p("Fujifilm", "XF 16-55mm F2.8 R LM WR", 16, 55, .standardZoom, ["16-55"]),
        p("Fujifilm", "XF 18-55mm F2.8-4 R LM OIS", 18, 55, .kitZoom, ["18-55"]),
        p("Fujifilm", "XF 50-140mm F2.8 R LM OIS WR", 50, 140, .teleZoom, ["50-140"]),
        p("Fujifilm", "XF 23mm F1.4 R LM WR", 23, 23, .prime35, ["23mm"]),
        p("Fujifilm", "XF 33mm F1.4 R LM WR", 33, 33, .prime50, ["33mm"]),
        p("Fujifilm", "XF 56mm F1.2 R WR", 56, 56, .portrait, ["56mm"]),
        // Sigma / Tamron
        p("Sigma", "24-70mm F2.8 DG DN | Art", 24, 70, .standardZoom, ["24-70"]),
        p("Sigma", "14-24mm F2.8 DG DN | Art", 14, 24, .ultraWideZoom, ["14-24"]),
        p("Sigma", "35mm F1.4 DG DN | Art", 35, 35, .prime35, ["35mm f1.4"]),
        p("Sigma", "85mm F1.4 DG DN | Art", 85, 85, .portrait, ["85mm f1.4"]),
        p("Sigma", "18-35mm F1.8 DC HSM | Art", 18, 35, .wideZoom, ["18-35"]),
        p("Tamron", "28-75mm F/2.8 Di III VXD G2", 28, 75, .standardZoom, ["28-75"]),
        p("Tamron", "17-28mm F/2.8 Di III RXD", 17, 28, .ultraWideZoom, ["17-28"]),
        p("Tamron", "70-180mm F/2.8 Di III VXD", 70, 180, .teleZoom, ["70-180"]),
        p("Tamron", "28-200mm F/2.8-5.6 Di III RXD", 28, 200, .travelZoom, ["28-200"]),
        // Phones
        p("Apple", "iPhone main camera", 24, 26, .phone, ["iphone"]),
        // Generic
        p("Generic", "Ultra-wide zoom", 14, 35, .ultraWideZoom, []),
        p("Generic", "Standard zoom (24-70)", 24, 70, .standardZoom, []),
        p("Generic", "Kit zoom (18-55)", 18, 55, .kitZoom, []),
        p("Generic", "Telephoto zoom (70-200)", 70, 200, .teleZoom, []),
        p("Generic", "Wide prime (20-28 mm)", 24, 24, .widePrime, []),
        p("Generic", "35 mm prime", 35, 35, .prime35, []),
        p("Generic", "50 mm prime", 50, 50, .prime50, []),
        p("Generic", "Portrait prime (85 mm)", 85, 85, .portrait, []),
    ]

    static var makes: [String] { var seen: [String] = []; for l in all where !seen.contains(l.make) { seen.append(l.make) }; return seen }
    static func find(_ id: String) -> LensProfile? { id.isEmpty ? nil : all.first { $0.id == id } }

    /// Best profile for a lens name from EXIF (and the camera, for the maker).
    static func match(lens: String, camera: String) -> LensProfile? {
        let l = lens.lowercased(), cam = camera.lowercased()
        guard !l.isEmpty || cam.contains("iphone") else { return nil }
        if l.contains("iphone") || cam.contains("iphone") { return all.first { $0.make == "Apple" } }
        let compact = l.replacingOccurrences(of: " ", with: "")
        var best: (LensProfile, Int)?
        for p in all where p.make != "Generic" {
            var score = 0
            for k in p.keys {
                let kc = k.replacingOccurrences(of: " ", with: "")
                if compact.contains(kc) { score += 10 + kc.count }
            }
            guard score > 0 else { continue }
            let mk = p.make.lowercased()
            if l.contains(mk) || cam.contains(mk) || (mk == "fujifilm" && (l.hasPrefix("xf") || cam.contains("fuji"))) { score += 5 }
            if mk == "sony" && (l.hasPrefix("fe ") || l.hasPrefix("e ")) { score += 5 }
            if mk == "canon" && (l.hasPrefix("rf") || l.hasPrefix("ef")) { score += 5 }
            if mk == "nikon" && (l.contains("nikkor")) { score += 5 }
            if (l.hasPrefix("rf") && p.name.hasPrefix("EF")) || (l.hasPrefix("ef") && p.name.hasPrefix("RF")) { score -= 4 }
            if best == nil || score > best!.1 { best = (p, score) }
        }
        return best?.0
    }
}

extension Engine {
    private static let lensWarp: CIWarpKernel? = try? CIWarpKernel(source: """
    kernel vec2 lensWarp(vec2 c, float k1, float k2, float sc) {
        vec2 d = destCoord() - c;
        vec2 n = d / length(c);
        float r2 = dot(n, n);
        return c + d * (1.0 + k1 * r2 + k2 * r2 * r2) / sc;
    }
    """)
    private static let lensVignette: CIKernel? = try? CIKernel(source: """
    kernel vec4 lensVig(sampler s, vec2 c, float stops) {
        vec2 n = (destCoord() - c) / length(c);
        float r2 = dot(n, n);
        vec4 p = sample(s, samplerCoord(s));
        return vec4(p.rgb * exp2(stops * r2 * (0.6 + 0.4 * r2)), p.a);
    }
    """)

    /// Applies a lens profile: straightens distortion (filling the frame) and brightens dark corners.
    func applyLensProfile(_ img: CIImage, _ p: LensProfile, focal: Double, distortion: Double, vignette: Double) -> CIImage {
        let ext = img.extent
        let c = CIVector(x: ext.midX, y: ext.midY)
        let v = p.at(focal: focal)
        var out = img
        let k1 = v.k1 * distortion, k2 = v.k2 * distortion
        if abs(k1) + abs(k2) > 0.0001, let w = Engine.lensWarp {
            let sc = max(1, 1 + k1 + k2)            // zoom in a little when corners would come from outside the photo
            out = w.apply(extent: ext, roiCallback: { _, _ in ext }, image: img.clampedToExtent(),
                          arguments: [c, Float(k1), Float(k2), Float(sc)])?.cropped(to: ext) ?? img
        }
        let stops = v.vig * vignette
        if stops > 0.01, let k = Engine.lensVignette {
            out = k.apply(extent: ext, roiCallback: { _, r in r }, arguments: [out, c, Float(stops)])?.cropped(to: ext) ?? out
        }
        return out
    }

    private static let keepLuma: CIColorKernel? = try? CIColorKernel(source: """
    kernel vec4 keepLuma(__sample o, __sample b, float k) {
        vec3 w = vec3(0.2126, 0.7152, 0.0722);
        vec3 c = b.rgb + (dot(o.rgb, w) - dot(b.rgb, w));
        return vec4(mix(o.rgb, c, k), o.a);
    }
    """)

    /// Denoise: smooths colour noise strongly and grain in brightness gently, keeping edges.
    /// `pixel` is the size of one original pixel in this image (smaller in previews).
    func denoise(_ img: CIImage, amount k: Double, pixel: Double) -> CIImage {
        guard k > 0 else { return img }
        let ext = img.extent
        var out = img
        // colour noise: take colour from a blurred copy, brightness from the photo
        if let kl = Engine.keepLuma {
            let blur = img.clampedToExtent().applyingGaussianBlur(sigma: max(0.6, (1.5 + 3.5 * k) * pixel)).cropped(to: ext)
            out = kl.apply(extent: ext, arguments: [img, blur, Float(min(1, 0.4 + k))]) ?? img
        }
        // brightness noise: edge-aware smoothing, more passes for stronger settings
        let level = 0.01 + 0.06 * k
        // lower edge sharpening: a high value re-sharpens single bright noise grains into white specks
        out = out.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": level, "inputSharpness": 0.55 - 0.35 * k])
        // a 3x3 median removes the lone bright/dark specks (hot pixels, high-ISO grain) that survive the above
        if k > 0.2 && pixel > 0.4 { out = out.clampedToExtent().applyingFilter("CIMedianFilter").cropped(to: ext) }
        return out.cropped(to: ext)
    }
}
