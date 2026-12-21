import Foundation

typealias RGB = (Double, Double, Double)

/// 3×3 matrix helpers for colour-space conversion.
struct Mat3 {
    var m: [Double]   // row-major, 9 values
    static let identity = Mat3(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])
    func apply(_ v: RGB) -> RGB {
        (m[0] * v.0 + m[1] * v.1 + m[2] * v.2, m[3] * v.0 + m[4] * v.1 + m[5] * v.2, m[6] * v.0 + m[7] * v.1 + m[8] * v.2)
    }
    static func * (a: Mat3, b: Mat3) -> Mat3 {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { r[i * 3 + j] += a.m[i * 3 + k] * b.m[k * 3 + j] } } }
        return Mat3(m: r)
    }
    var inverse: Mat3 {
        let a = m
        let c0 = a[4] * a[8] - a[5] * a[7], c1 = a[5] * a[6] - a[3] * a[8], c2 = a[3] * a[7] - a[4] * a[6]
        let det = a[0] * c0 + a[1] * c1 + a[2] * c2
        let d = abs(det) < 1e-12 ? 1e-12 : det
        return Mat3(m: [c0 / d, (a[2] * a[7] - a[1] * a[8]) / d, (a[1] * a[5] - a[2] * a[4]) / d,
                        c1 / d, (a[0] * a[8] - a[2] * a[6]) / d, (a[2] * a[3] - a[0] * a[5]) / d,
                        c2 / d, (a[1] * a[6] - a[0] * a[7]) / d, (a[0] * a[4] - a[1] * a[3]) / d])
    }
    /// RGB → XYZ for a set of primaries (xy chromaticities) and white point.
    static func rgbToXYZ(r: (Double, Double), g: (Double, Double), b: (Double, Double), w: (Double, Double)) -> Mat3 {
        func xyz(_ p: (Double, Double)) -> RGB { (p.0 / p.1, 1, (1 - p.0 - p.1) / p.1) }
        let R = xyz(r), G = xyz(g), B = xyz(b), W = xyz(w)
        let P = Mat3(m: [R.0, G.0, B.0, R.1, G.1, B.1, R.2, G.2, B.2])
        let S = P.inverse.apply(W)
        return Mat3(m: [R.0 * S.0, G.0 * S.1, B.0 * S.2, R.1 * S.0, G.1 * S.1, B.1 * S.2, R.2 * S.0, G.2 * S.1, B.2 * S.2])
    }
}

enum Gamut {
    static let d65 = (0.3127, 0.3290)
    static let rec709 = Mat3.rgbToXYZ(r: (0.640, 0.330), g: (0.300, 0.600), b: (0.150, 0.060), w: d65)
    static let rec2020 = Mat3.rgbToXYZ(r: (0.708, 0.292), g: (0.170, 0.797), b: (0.131, 0.046), w: d65)
    static let sGamut3Cine = Mat3.rgbToXYZ(r: (0.766, 0.275), g: (0.225, 0.800), b: (0.089, -0.087), w: d65)
    static let sGamut3 = Mat3.rgbToXYZ(r: (0.730, 0.280), g: (0.140, 0.855), b: (0.100, -0.050), w: d65)
    static let cineTo709 = rec709.inverse * sGamut3Cine
    static let sg3To709 = rec709.inverse * sGamut3
    static let bt2020To709 = rec709.inverse * rec2020
}

/// Camera transfer functions (published formulas) and the display transform.
enum Transfer {
    /// Sony S-Log3 → scene linear (0.18 = mid grey). `v` is the normalised video-range signal
    /// (0 = code 64, 1 = code 940), which is what the decoder hands us.
    static func slog3(_ v: Double) -> Double {
        let code = v * 876 + 64
        if code >= 171.2102946929 { return pow(10, (code - 420) / 261.5) * (0.18 + 0.01) - 0.01 }
        return (code - 95) * 0.01125 / (171.2102946929 - 95)
    }
    static func slog3Encode(_ x: Double) -> Double {   // inverse, used by tests
        let code: Double = x >= 0.01125 ? 420 + log10((x + 0.01) / (0.18 + 0.01)) * 261.5 : (x * (171.2102946929 - 95) / 0.01125) + 95
        return (code - 64) / 876
    }
    /// Apple Log → scene linear.
    static func appleLog(_ v: Double) -> Double {
        let r0 = -0.05641088, rt = 0.01, c = 47.28711236, beta = 0.00964052, gamma = 0.08550479, delta = 0.69336945
        let pt = c * (rt - r0) * (rt - r0)
        if v >= pt { return pow(2, (v - delta) / gamma) - beta }
        if v > 0 { return (v / c).squareRoot() + r0 }
        return r0
    }
    /// HLG signal → scene linear (scaled so reference white lands near 1).
    static func hlg(_ v: Double) -> Double {
        let a = 0.17883277, b = 0.28466892, c = 0.55991073
        let e = v <= 0.5 ? v * v / 3 : (exp((v - c) / a) + b) / 12
        return e * 3.4
    }
    /// Filmic highlight roll-off for scene-linear values, then the Rec.709 camera curve.
    static func display(_ x: Double) -> Double {
        let e = max(0, x) * 0.8
        let t = (e * (2.51 * e + 0.03)) / (e * (2.43 * e + 0.59) + 0.14)
        return oetf709(min(1, max(0, t)))
    }
    static func oetf709(_ l: Double) -> Double { l < 0.018 ? 4.5 * l : 1.099 * pow(l, 0.45) - 0.099 }
    static func eotf(_ v: Double) -> Double { pow(max(0, v), 2.4) }
    static func eotfInv(_ l: Double) -> Double { pow(max(0, l), 1 / 2.4) }
}

/// A .cube LUT file (1D or 3D), as exported by Resolve, Premiere, cameras and LUT packs.
struct CubeLUT {
    var size = 0
    var is3D = true
    var domainMin: RGB = (0, 0, 0)
    var domainMax: RGB = (1, 1, 1)
    var data: [Float] = []   // r fastest, then g, then b

    static func load(_ path: String) -> CubeLUT? {
        guard let s = (try? String(contentsOfFile: path, encoding: .utf8)) ?? (try? String(contentsOfFile: path, encoding: .isoLatin1)) else { return nil }
        return parse(s)
    }
    static func parse(_ s: String) -> CubeLUT? {
        var l = CubeLUT()
        var vals: [Float] = []
        vals.reserveCapacity(65 * 65 * 65 * 3)
        for raw in s.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first else { continue }
            switch first.uppercased() {
            case "LUT_3D_SIZE": l.size = Int(parts.last ?? "") ?? 0; l.is3D = true
            case "LUT_1D_SIZE": l.size = Int(parts.last ?? "") ?? 0; l.is3D = false
            case "DOMAIN_MIN": if parts.count >= 4 { l.domainMin = (Double(parts[1]) ?? 0, Double(parts[2]) ?? 0, Double(parts[3]) ?? 0) }
            case "DOMAIN_MAX": if parts.count >= 4 { l.domainMax = (Double(parts[1]) ?? 1, Double(parts[2]) ?? 1, Double(parts[3]) ?? 1) }
            case "TITLE", "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE": continue
            default:
                if parts.count >= 3, let a = Float(parts[0]), let b = Float(parts[1]), let c = Float(parts[2]) { vals += [a, b, c] }
            }
        }
        guard l.size >= 2, l.size <= 256 else { return nil }
        let need = l.is3D ? l.size * l.size * l.size * 3 : l.size * 3
        guard vals.count >= need else { return nil }
        l.data = Array(vals.prefix(need))
        return l
    }

    func apply(_ c: RGB) -> RGB {
        let n = size
        func norm(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(1, max(0, (v - lo) / max(hi - lo, 1e-9))) * Double(n - 1) }
        let fr = norm(c.0, domainMin.0, domainMax.0), fg = norm(c.1, domainMin.1, domainMax.1), fb = norm(c.2, domainMin.2, domainMax.2)
        if !is3D {
            func lerp1(_ f: Double, _ ch: Int) -> Double {
                let i = min(n - 2, Int(f)), t = f - Double(i)
                return Double(data[i * 3 + ch]) * (1 - t) + Double(data[(i + 1) * 3 + ch]) * t
            }
            return (lerp1(fr, 0), lerp1(fg, 1), lerp1(fb, 2))
        }
        let r0 = min(n - 2, Int(fr)), g0 = min(n - 2, Int(fg)), b0 = min(n - 2, Int(fb))
        let tr = fr - Double(r0), tg = fg - Double(g0), tb = fb - Double(b0)
        func at(_ r: Int, _ g: Int, _ b: Int, _ ch: Int) -> Double { Double(data[((b * n + g) * n + r) * 3 + ch]) }
        var out = [0.0, 0.0, 0.0]
        for ch in 0..<3 {
            let c00 = at(r0, g0, b0, ch) * (1 - tr) + at(r0 + 1, g0, b0, ch) * tr
            let c10 = at(r0, g0 + 1, b0, ch) * (1 - tr) + at(r0 + 1, g0 + 1, b0, ch) * tr
            let c01 = at(r0, g0, b0 + 1, ch) * (1 - tr) + at(r0 + 1, g0, b0 + 1, ch) * tr
            let c11 = at(r0, g0 + 1, b0 + 1, ch) * (1 - tr) + at(r0 + 1, g0 + 1, b0 + 1, ch) * tr
            let c0 = c00 * (1 - tg) + c10 * tg, c1 = c01 * (1 - tg) + c11 * tg
            out[ch] = c0 * (1 - tb) + c1 * tb
        }
        return (out[0], out[1], out[2])
    }
}

/// Turns a Grade into one function rgb → rgb, and that function into a 3-D LUT for the GPU.
enum ColorEngine {
    static let lutDim = 48

    private static let lutLock = NSLock()
    private static var cubeFiles: [String: CubeLUT] = [:]
    private static var cache: [Int: Data] = [:]
    private static var cacheOrder: [Int] = []

    static func cube(_ path: String) -> CubeLUT? {
        lutLock.lock(); defer { lutLock.unlock() }
        if let c = cubeFiles[path] { return c }
        guard let c = CubeLUT.load(path) else { return nil }
        cubeFiles[path] = c
        return c
    }
    static func forgetCube(_ path: String) { lutLock.lock(); cubeFiles[path] = nil; cache.removeAll(); cacheOrder.removeAll(); lutLock.unlock() }

    static func monotone(_ pts: [CurvePoint]) -> ((Double) -> Double)? {
        let p = pts.sorted { $0.x < $1.x }
        let n = p.count
        if n < 2 { return nil }
        let xs = p.map(\.x), ys = p.map(\.y)
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (ys[i + 1] - ys[i]) / max(xs[i + 1] - xs[i], 1e-6) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]; m[n - 1] = d[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 } }
        for i in 0..<(n - 1) {
            if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        return { x in
            if x <= xs[0] { return ys[0] }
            if x >= xs[n - 1] { return ys[n - 1] }
            var i = 0
            while x > xs[i + 1] { i += 1 }
            let h = xs[i + 1] - xs[i], t = (x - xs[i]) / h, t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h * m[i + 1]
        }
    }

    /// Input transform: camera signal → display Rec.709 signal.
    static func inputTransform(_ input: ColorInput, convert: Bool, exposure: Double) -> (RGB) -> RGB {
        let gainEV = pow(2, exposure)
        if !input.isLog || !convert {
            if exposure == 0 { return { $0 } }
            return { c in (Transfer.eotfInv(Transfer.eotf(c.0) * gainEV), Transfer.eotfInv(Transfer.eotf(c.1) * gainEV), Transfer.eotfInv(Transfer.eotf(c.2) * gainEV)) }
        }
        let curve: (Double) -> Double
        let mat: Mat3
        switch input {
        case .slog3Cine: curve = Transfer.slog3; mat = Gamut.cineTo709
        case .slog3: curve = Transfer.slog3; mat = Gamut.sg3To709
        case .appleLog: curve = Transfer.appleLog; mat = Gamut.bt2020To709
        case .hlg: curve = Transfer.hlg; mat = Gamut.bt2020To709
        case .rec709: curve = { $0 }; mat = .identity
        }
        return { c in
            var l = mat.apply((curve(c.0), curve(c.1), curve(c.2)))
            l = (l.0 * gainEV, l.1 * gainEV, l.2 * gainEV)
            // gamut-compress negatives softly so saturated lights do not clip to odd colours
            let mn = min(l.0, l.1, l.2)
            if mn < 0 { let y = max(0, 0.2126 * l.0 + 0.7152 * l.1 + 0.0722 * l.2); let k = y / max(y - mn, 1e-9); l = (y + (l.0 - y) * k, y + (l.1 - y) * k, y + (l.2 - y) * k) }
            return (Transfer.display(l.0), Transfer.display(l.1), Transfer.display(l.2))
        }
    }

    /// One node as a function on display-referred Rec.709 values.
    static func nodeFunction(_ n: GradeNode) -> (RGB) -> RGB {
        if n.isIdentity { return { $0 } }
        if n.kind == .lut {
            guard let p = n.lutPath, let lut = cube(p) else { return { $0 } }
            let mix = min(1, max(0, n.lutMix))
            return { c in let o = lut.apply(c); return (c.0 + (o.0 - c.0) * mix, c.1 + (o.1 - c.1) * mix, c.2 + (o.2 - c.2) * mix) }
        }
        // white balance as gains in light
        let wt = n.temp / 100, wn = n.tint / 100
        let wb = (1 + 0.18 * wt - 0.04 * wn, 1 - 0.10 * wn, 1 - 0.20 * wt - 0.04 * wn)
        let wbNorm = 0.2126 * wb.0 + 0.7152 * wb.1 + 0.0722 * wb.2
        let wbg = (wb.0 / wbNorm, wb.1 / wbNorm, wb.2 / wbNorm)
        let hasWB = n.temp != 0 || n.tint != 0
        let lift = n.lift.rgb, gam = n.gamma.rgb, gain = n.gain.rgb, off = n.offset.rgb
        let L = (n.lift.master * 0.5 + lift.0 * 0.20, n.lift.master * 0.5 + lift.1 * 0.20, n.lift.master * 0.5 + lift.2 * 0.20)
        let G = (1 + n.gain.master + gain.0 * 0.45, 1 + n.gain.master + gain.1 * 0.45, 1 + n.gain.master + gain.2 * 0.45)
        let Gm = (exp(n.gamma.master * 0.9 + gam.0 * 0.45), exp(n.gamma.master * 0.9 + gam.1 * 0.45), exp(n.gamma.master * 0.9 + gam.2 * 0.45))
        let O = (n.offset.master * 0.25 + off.0 * 0.12, n.offset.master * 0.25 + off.1 * 0.12, n.offset.master * 0.25 + off.2 * 0.12)
        let contrast = max(0.05, n.contrast), pivot = min(0.95, max(0.05, n.pivot))
        let sat = max(0, n.saturation)
        let hr = n.hue * .pi / 180, hc = cos(hr), hs = sin(hr)
        let sh = n.shadows / 100, hl = n.highlights / 100
        let cm = monotone(n.curveMaster), cr = monotone(n.curveR), cg = monotone(n.curveG), cb = monotone(n.curveB)

        func lgg(_ x: Double, _ l: Double, _ g: Double, _ gm: Double, _ o: Double) -> Double {
            var y = x * g + l * (1 - x)
            y = y > 0 ? pow(y, 1 / gm) : y
            return y + o
        }
        func con(_ y: Double) -> Double {
            if contrast == 1 { return y }
            let c = min(1, max(0, y))
            let r = c < pivot ? pivot * pow(c / pivot, contrast) : 1 - (1 - pivot) * pow((1 - c) / (1 - pivot), contrast)
            return r + (y - c)
        }
        return { c in
            var (r, g, b) = c
            if hasWB {
                r = Transfer.eotfInv(Transfer.eotf(r) * wbg.0); g = Transfer.eotfInv(Transfer.eotf(g) * wbg.1); b = Transfer.eotfInv(Transfer.eotf(b) * wbg.2)
            }
            r = lgg(r, L.0, G.0, Gm.0, O.0); g = lgg(g, L.1, G.1, Gm.1, O.1); b = lgg(b, L.2, G.2, Gm.2, O.2)
            r = con(r); g = con(g); b = con(b)
            if sh != 0 || hl != 0 {
                let y = min(1, max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b))
                let ws = exp(-pow((y - 0.15) / 0.22, 2)), wh = exp(-pow((y - 0.85) / 0.22, 2))
                let d = sh * 0.18 * ws + hl * 0.18 * wh
                r += d; g += d; b += d
            }
            if sat != 1 || n.hue != 0 {
                let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                var cb2 = (b - y) * sat, cr2 = (r - y) * sat
                if n.hue != 0 { let a = cb2 * hc - cr2 * hs, d = cb2 * hs + cr2 * hc; cb2 = a; cr2 = d }
                // back from (y, b−y, r−y) using Rec.709 luma weights
                r = y + cr2; b = y + cb2; g = (y - 0.2126 * r - 0.0722 * b) / 0.7152
            }
            if let f = cm { r = f(r); g = f(g); b = f(b) }
            if let f = cr { r = f(r) }
            if let f = cg { g = f(g) }
            if let f = cb { b = f(b) }
            return (r, g, b)
        }
    }

    static func function(_ grade: Grade, input: ColorInput) -> (RGB) -> RGB {
        if grade.bypass { return { $0 } }
        let inp = inputTransform(grade.inputOverride ?? input, convert: grade.convertLog, exposure: grade.exposure)
        let fns = grade.nodes.filter { !$0.isIdentity }.map(nodeFunction)
        return { c in
            var v = inp(c)
            for f in fns { v = f(v) }
            return (min(1, max(0, v.0)), min(1, max(0, v.1)), min(1, max(0, v.2)))
        }
    }

    static func cacheKey(_ grade: Grade, input: ColorInput, dim: Int) -> Int {
        var h = Hasher()
        h.combine(grade); h.combine(input); h.combine(dim)
        return h.finalize()
    }

    /// RGBA float cube data for CIColorCube, or nil when the grade changes nothing.
    static func cubeData(_ grade: Grade, input: ColorInput, dim: Int = lutDim) -> Data? {
        let eff = grade.inputOverride ?? input
        if grade.isIdentity(for: eff) { return nil }
        let key = cacheKey(grade, input: input, dim: dim)
        lutLock.lock()
        if let d = cache[key] { lutLock.unlock(); return d }
        lutLock.unlock()
        let f = function(grade, input: input)
        let count = dim * dim * dim * 4
        let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
        defer { p.deallocate() }
        let s = 1 / Double(dim - 1)
        DispatchQueue.concurrentPerform(iterations: dim) { b in
            for g in 0..<dim {
                for r in 0..<dim {
                    let o = f((Double(r) * s, Double(g) * s, Double(b) * s))
                    let i = ((b * dim + g) * dim + r) * 4
                    p[i] = Float(o.0); p[i + 1] = Float(o.1); p[i + 2] = Float(o.2); p[i + 3] = 1
                }
            }
        }
        let d = Data(bytes: p, count: count * MemoryLayout<Float>.size)
        lutLock.lock()
        cache[key] = d; cacheOrder.append(key)
        if cacheOrder.count > 64 { cache[cacheOrder.removeFirst()] = nil }
        lutLock.unlock()
        return d
    }
}
