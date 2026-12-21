import Foundation
import CoreImage

/// Night Mode: measures how noisy a photo really is and sets noise reduction to match; dark photos also get
/// Auto Tone. Same measurement and numbers as the Windows app.
enum Night {
    static func encode(_ v: Float) -> Float { v <= 0 ? 0 : v >= 1 ? 1 : v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055 }

    /// Noise (standard deviation, sRGB-encoded 0…1): Immerkær's method on the flatter half of the picture.
    static func noise(rgba px: [Float], w W: Int, h H: Int) -> Double {
        guard W >= 8, H >= 8, px.count >= W * H * 4 else { return 0 }
        var g = [Float](repeating: 0, count: W * H)
        for i in 0..<(W * H) { g[i] = encode(0.2126 * px[i * 4] + 0.7152 * px[i * 4 + 1] + 0.0722 * px[i * 4 + 2]) }
        let step = max(1, Int((Double(W * H) / 400_000).squareRoot()))
        var resp: [(grad: Float, lap: Float)] = []
        resp.reserveCapacity(W * H / (step * step))
        var y = 1
        while y < H - 1 {
            var x = 1
            while x < W - 1 {
                let i = y * W + x
                let a = g[i - W - 1], b = g[i - W], c = g[i - W + 1], d = g[i - 1], e = g[i], f = g[i + 1], h0 = g[i + W - 1], k = g[i + W], l = g[i + W + 1]
                if e >= 0.02 && e <= 0.98 {
                    let lap = a - 2 * b + c - 2 * d + 4 * e - 2 * f + h0 - 2 * k + l
                    let gx = (c + 2 * f + l) - (a + 2 * d + h0), gy = (h0 + 2 * k + l) - (a + 2 * b + c)
                    resp.append((abs(gx) + abs(gy), abs(lap)))
                }
                x += step
            }
            y += step
        }
        guard resp.count >= 50 else { return 0 }
        resp.sort { $0.grad < $1.grad }
        let flat = resp.prefix(max(50, resp.count / 2))
        let mean = flat.reduce(0.0) { $0 + Double($1.lap) } / Double(flat.count)
        return (Double.pi / 2).squareRoot() / 6 * mean
    }

    struct Result { var settings: DevelopSettings; var noise: Double; var note: String }

    /// src is the undeveloped photo; fullLong is the original's long edge in pixels.
    static func apply(_ e: Engine, src: CIImage, base b: DevelopSettings, fullLong: Double, iso: Int) -> Result {
        let long = Double(max(src.extent.width, src.extent.height))
        let work = min(1600, long)
        let px = e.linearPixels(src, long: work)
        let k = min(1, work / max(1, long))
        let ww = max(1, Int((src.transformed(by: CGAffineTransform(scaleX: k, y: k)).extent.integral.width)))
        let hh = px.count / 4 / ww
        let f = fullLong > 0 ? max(1, fullLong / work) : 1
        let sigma = noise(rgba: px, w: ww, h: hh) * pow(f, 0.8)
        var sum: Double = 0
        let n = max(1, px.count / 4)
        for i in 0..<n { sum += Double(0.2126 * px[i * 4] + 0.7152 * px[i * 4 + 1] + 0.0722 * px[i * 4 + 2]) }
        let mean = Double(encode(Float(sum / Double(n))))
        var s = mean < 0.32 ? e.autoTone(src, base: b) : b
        let eff = sigma * pow(2, max(0, s.exposure - b.exposure) / 2.2)
        var dn = min(max((eff - 0.003) * 2600, 0), 85)
        if iso >= 6400 { dn = max(dn, 40) } else if iso >= 3200 { dn = max(dn, 25) }
        dn = dn.rounded()
        // light, fast noise reduction only (Denoise was removed: it was too slow on 24 MP RAW files)
        let nrL = min(60, (dn * 0.7).rounded())
        s.nrLuminance = max(b.nrLuminance, nrL)
        s.nrColor = max(b.nrColor, min(80, (25 + dn * 0.6).rounded()))
        if nrL >= 30 { s.sharpenAmount = min(s.sharpenAmount, 30) }
        let level = eff < 0.006 ? "low" : eff < 0.015 ? "medium" : eff < 0.03 ? "high" : "very high"
        return Result(settings: s, noise: eff, note: "Noise \(level) → noise reduction \(Int(s.nrLuminance)) / colour \(Int(s.nrColor))" + (mean < 0.32 ? ", Auto Tone for the dark photo" : ""))
    }
}
