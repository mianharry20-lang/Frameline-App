import Foundation

/// Builds 3-D colour lookup tables (sRGB-encoded in and out) that Core Image applies on the GPU
/// with CIColorCubeWithColorSpace. One table holds the whole global colour/tone stage.
enum ColorLUT {
    static let dim = 40

    // MARK: curves
    static func monotone(_ pts: [CurvePoint]) -> (Double) -> Double {
        let p = pts.sorted { $0.x < $1.x }
        let n = p.count
        if n < 2 { return { $0 } }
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
    static func parametric(_ s: DevelopSettings) -> (Double) -> Double {
        let regions: [(Double, Double, Double)] = [(s.pcShadows, 0, 0.25), (s.pcDarks, 0.25, 0.5), (s.pcLights, 0.5, 0.75), (s.pcHighlights, 0.75, 1)]
        if regions.allSatisfy({ $0.0 == 0 }) { return { $0 } }
        return { x in
            var y = x
            for (amt, a, b) in regions where amt != 0 {
                let c = (a + b) / 2, w = (b - a) * 1.25 + 0.08, t = (x - c) / w
                y += amt / 100 * 0.16 * exp(-t * t * 2.2) * min(1, x * 6, (1 - x) * 6)
            }
            return y
        }
    }
    /// 1-D tables for the curves (fast lookup inside the cube loop).
    static func table(_ f: (Double) -> Double, size: Int = 1024) -> [Double] {
        (0..<size).map { min(1, max(0, f(Double($0) / Double(size - 1)))) }
    }
    @inline(__always) static func lookup(_ t: [Double], _ x: Double) -> Double {
        let f = min(1, max(0, x)) * Double(t.count - 1)
        let i = Int(f), j = min(i + 1, t.count - 1), a = f - Double(i)
        return t[i] * (1 - a) + t[j] * a
    }

    // MARK: colour helpers
    @inline(__always) static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    static func rgb2hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 1e-9 {
            if mx == r { h = (g - b) / d; if h < 0 { h += 6 } }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
        }
        return (h, mx > 0 ? d / mx : 0, mx)
    }
    static func hsv2rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let hh = (h - floor(h)) * 6, i = Int(hh), f = hh - Double(i)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch i % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
    static let bandCenters: [Double] = [0, 30, 60, 120, 180, 240, 270, 300]
    static let centers9: [Double] = [0, 30, 60, 120, 180, 240, 270, 300, 360]
    /// weights of the 8 colour-mixer bands for a hue in degrees
    static func bandWeights(_ hueDeg: Double) -> [Double] {
        var w = [Double](repeating: 0, count: 8)
        let c = centers9
        for i in 0..<8 {
            var h = hueDeg
            if i == 0 && h > 300 { h -= 360 }
            let c0 = c[i], prev = i == 0 ? -60 : c[i - 1], next = c[i + 1]
            w[i] = h < c0 ? max(0, min(1, (h - prev) / (c0 - prev))) : max(0, min(1, 1 - (h - c0) / (next - c0)))
        }
        return w
    }

    // MARK: main table
    static func cube(for s: DevelopSettings) -> Data {
        let n = dim
        var out = [Float](repeating: 0, count: n * n * n * 4)
        let master = table(monotone(s.curveRGB))
        let par = table(parametric(s))
        let cr = table(monotone(s.curveR)), cg = table(monotone(s.curveG)), cb = table(monotone(s.curveB))
        let identityCurves = s.curveRGB.count == 2 && s.curveRGB[0] == CurvePoint(0, 0) && s.curveRGB[1] == CurvePoint(1, 1)
            && [s.curveR, s.curveG, s.curveB].allSatisfy { $0.count == 2 && $0[0] == CurvePoint(0, 0) && $0[1] == CurvePoint(1, 1) }
            && s.pcShadows == 0 && s.pcDarks == 0 && s.pcLights == 0 && s.pcHighlights == 0
        let con = s.contrast / 100, wh = s.whites / 100, bl = s.blacks / 100
        let hiPos = max(0, s.highlights) / 100
        let sat = s.saturation / 100, vib = s.vibrance / 100
        let hsl = s.hsl
        let hslActive = !(hsl.hue.allSatisfy { $0 == 0 } && hsl.sat.allSatisfy { $0 == 0 } && hsl.lum.allSatisfy { $0 == 0 })
        let g = s.grading
        let gradeActive = [g.shadows, g.midtones, g.highlights, g.global].contains { $0.sat != 0 || $0.lum != 0 }
        let cal = s.calibration
        let calActive = cal != Calibration()
        func tint(_ w: GradeWheel, _ k: Double) -> (Double, Double, Double) {
            let (r, gg, b) = hsv2rgb(w.hue / 360, 1, 1)
            let a = w.sat / 100 * k
            return ((r - 0.5) * a, (gg - 0.5) * a, (b - 0.5) * a)
        }
        let tS = tint(g.shadows, 0.35), tM = tint(g.midtones, 0.3), tH = tint(g.highlights, 0.3), tG = tint(g.global, 0.25)
        let pivot = 0.5 - g.balance / 100 * 0.3, blend = 0.3 + 0.7 * g.blending / 100

        var idx = 0
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    var r = Double(ri) / Double(n - 1), gg = Double(gi) / Double(n - 1), b = Double(bi) / Double(n - 1)
                    // --- calibration (camera primaries) ---
                    if calActive {
                        let (h, sv, v) = rgb2hsv(r, gg, b)
                        let hd = h * 360
                        func near(_ c: Double) -> Double { let d = abs(((hd - c + 540).truncatingRemainder(dividingBy: 360)) - 180); return max(0, 1 - d / 90) }
                        let wr = near(0), wgr = near(120), wbl = near(240)
                        let dh = (wr * cal.redHue + wgr * cal.greenHue + wbl * cal.blueHue) / 100 * 20 / 360
                        let ds = 1 + (wr * cal.redSat + wgr * cal.greenSat + wbl * cal.blueSat) / 100 * 0.6
                        (r, gg, b) = hsv2rgb(h + dh, min(1, sv * ds), v)
                        if cal.shadowTint != 0 {
                            let w = pow(1 - min(1, luma(r, gg, b) * 2), 2)
                            gg -= cal.shadowTint / 100 * 0.06 * w
                            r += cal.shadowTint / 100 * 0.03 * w; b += cal.shadowTint / 100 * 0.03 * w
                        }
                    }
                    // --- tone on luminance (colour preserving) ---
                    let y0 = luma(r, gg, b)
                    var y = y0
                    let bp = -bl * 0.07
                    y = (y - bp) / (1 - bp)
                    y = y * (1 + wh * 0.32 * y * y)
                    if hiPos > 0 { let w = max(0, min(1, (y - 0.45) / 0.55)); y += hiPos * 0.18 * w * w * (1.2 - y) }
                    if con != 0 {
                        let p = 0.45, yc = min(1, max(0, y))
                        let S = yc < p ? p * pow(yc / p, 2) : 1 - (1 - p) * pow((1 - yc) / (1 - p), 2)
                        y += con * 0.85 * (S - yc)
                    }
                    y = max(0, y)
                    if y0 > 1e-5 {
                        // brightness follows the tone controls; colour grows less than brightness when lifted,
                        // and a black lift fades toward neutral (like Lightroom), so dark colours don't glow
                        let k = y / y0
                        var cs = k > 1 ? pow(k, 0.5) : k
                        if bl > 0 { cs *= 1 - 0.35 * bl * (1 - min(1, y * 2)) }
                        r = y + (r - y0) * cs; gg = y + (gg - y0) * cs; b = y + (b - y0) * cs
                        let mn = min(r, gg, b)
                        if mn < 0 && y > mn { let t = y / (y - mn); r = y + (r - y) * t; gg = y + (gg - y) * t; b = y + (b - y) * t }
                    } else { r = y; gg = y; b = y }
                    let mx = max(r, gg, b)
                    if mx > 1 { let t = min(1, (mx - 1) / mx); r = r / mx * (1 - t) + t; gg = gg / mx * (1 - t) + t; b = b / mx * (1 - t) + t }
                    // --- vibrance / saturation ---
                    var ly = luma(r, gg, b)
                    if sat != 0 || vib != 0 {
                        // relative saturation: a deep navy or burgundy is already a strong colour even though it is dark,
                        // so vibrance must not treat it as a dull one and push it
                        let cs = min(1, (max(r, gg, b) - min(r, gg, b)) / max(max(r, gg, b), 0.15))
                        let skin = (r > gg && gg > b) ? 0.5 : 0
                        let k = max(0, 1 + sat + vib * 1.2 * (1 - cs) * (vib > 0 ? (1 - skin) : 1))
                        r = ly + (r - ly) * k; gg = ly + (gg - ly) * k; b = ly + (b - ly) * k
                        // more saturation must not push a channel below zero (clipping it would make the colour purer)
                        let mn = min(r, gg, b)
                        if mn < 0 && ly > mn { let t = max(0, ly) / (ly - mn); r = ly + (r - ly) * t; gg = ly + (gg - ly) * t; b = ly + (b - ly) * t }
                    }
                    // --- colour mixer / B&W mix ---
                    if s.bw || hslActive {
                        let (h, sv, v) = rgb2hsv(min(1, max(0, r)), min(1, max(0, gg)), min(1, max(0, b)))
                        let w = bandWeights(h * 360)
                        var dh = 0.0, ds = 0.0, dl = 0.0
                        for i in 0..<8 { dh += w[i] * hsl.hue[i]; ds += w[i] * hsl.sat[i]; dl += w[i] * hsl.lum[i] }
                        dh /= 100; ds /= 100; dl /= 100
                        if s.bw {
                            let grey = max(0, ly + dl * 0.45 * sv * max(ly, 0.15))
                            r = grey; gg = grey; b = grey
                        } else {
                            let smooth = min(1, sv / 0.15)
                            let (nr, ng, nb) = hsv2rgb(h + dh * 30 / 360 * smooth, min(1, sv * (1 + ds)), v)
                            let ny = luma(nr, ng, nb)
                            let targ = ly * (1 + dl * 0.6 * min(1, sv / 0.3))
                            r = nr + (targ - ny); gg = ng + (targ - ny); b = nb + (targ - ny)
                        }
                        ly = luma(r, gg, b)
                    }
                    // --- colour grading ---
                    if gradeActive {
                        let l = min(1, max(0, ly))
                        let wS = 1 - smoothstep(0, pivot * (0.6 + blend), l)
                        let wHh = smoothstep(1 - (1 - pivot) * (0.6 + blend), 1, l)
                        let wM = max(0, 1 - wS - wHh)
                        var tr = wS * tS.0 + wM * tM.0 + wHh * tH.0 + tG.0
                        var tg = wS * tS.1 + wM * tM.1 + wHh * tH.1 + tG.1
                        var tb = wS * tS.2 + wM * tM.2 + wHh * tH.2 + tG.2
                        let tl = luma(tr, tg, tb); tr -= tl; tg -= tl; tb -= tl
                        let lum = wS * g.shadows.lum * 0.0025 + wM * g.midtones.lum * 0.0025 + wHh * g.highlights.lum * 0.0025 + g.global.lum * 0.002
                        // a tint can only take away colour a channel has: in a dark, deep colour (a navy suit)
                        // it must not drive a channel to zero, which would make the colour electric
                        func take(_ c: Double, _ t: Double) -> Double { t >= 0 ? t : t * max(0, c) / (max(0, c) + -t) }
                        r += take(r, tr) + lum; gg += take(gg, tg) + lum; b += take(b, tb) + lum
                    }
                    // --- tone curves ---
                    if !identityCurves {
                        r = lookup(cr, lookup(master, lookup(par, r)))
                        gg = lookup(cg, lookup(master, lookup(par, gg)))
                        b = lookup(cb, lookup(master, lookup(par, b)))
                    }
                    out[idx] = Float(min(1, max(0, r))); out[idx + 1] = Float(min(1, max(0, gg))); out[idx + 2] = Float(min(1, max(0, b))); out[idx + 3] = 1
                    idx += 4
                }
            }
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Small table for a mask's local tone/colour (contrast, whites, blacks, saturation).
    static func localCube(_ a: LocalAdjust) -> Data {
        var s = DevelopSettings()
        s.contrast = a.contrast; s.whites = a.whites; s.blacks = a.blacks; s.saturation = a.saturation
        s.highlights = max(0, a.highlights)
        return cube(for: s)
    }

    /// Table turning a colour into a range-mask weight (white = selected).
    static func rangeCube(_ rr: RangeRefine) -> Data {
        let n = 32
        var out = [Float](repeating: 0, count: n * n * n * 4)
        var idx = 0
        let lo = rr.lo / 100, hi = rr.hi / 100, sm = max(0.005, rr.smooth / 100 * 0.25)
        for bi in 0..<n { for gi in 0..<n { for ri in 0..<n {
            let r = Double(ri) / Double(n - 1), g = Double(gi) / Double(n - 1), b = Double(bi) / Double(n - 1)
            var w = 1.0
            if rr.mode == 1 {
                let y = luma(r, g, b)
                w = smoothstep(lo - sm, lo + sm, y) * (1 - smoothstep(hi - sm, hi + sm, y))
            } else if rr.mode == 2 {
                let (h, sv, _) = rgb2hsv(r, g, b)
                let d = abs(((h * 360 - rr.hue + 540).truncatingRemainder(dividingBy: 360)) - 180)
                let half = max(5, rr.hueRange / 2)
                w = (1 - smoothstep(half, half * 1.6, d)) * smoothstep(rr.satMin / 100 * 0.6, rr.satMin / 100 + 0.05, sv)
            }
            let f = Float(w)
            out[idx] = f; out[idx + 1] = f; out[idx + 2] = f; out[idx + 3] = 1
            idx += 4
        } } }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    @inline(__always) static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
    }
}
