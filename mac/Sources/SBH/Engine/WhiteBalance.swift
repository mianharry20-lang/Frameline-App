import Foundation
import CoreImage

/// Lightroom-style white balance presets. Temperatures in kelvin; tint in Editwise's −100…100 units.
struct WBPreset: Identifiable, Hashable {
    let name: String
    let kelvin: Double
    let tint: Double
    var id: String { name }

    static let all: [WBPreset] = [
        .init(name: "Daylight", kelvin: 5500, tint: 5),
        .init(name: "Cloudy", kelvin: 6500, tint: 5),
        .init(name: "Shade", kelvin: 7500, tint: 5),
        .init(name: "Tungsten", kelvin: 2850, tint: 0),
        .init(name: "Fluorescent", kelvin: 3800, tint: 10),
        .init(name: "Flash", kelvin: 5500, tint: 0),
    ]

    /// Editwise's Temp slider for a target colour temperature, given the photo's as-shot temperature.
    /// The slider's red/blue balance works out to one unit per mired (10⁶ / kelvin).
    static func temp(forKelvin k: Double, asShot: Double) -> Double {
        min(100, max(-100, (1e6 / asShot - 1e6 / k).rounded()))
    }
    /// The colour temperature a Temp slider value stands for.
    static func kelvin(forTemp t: Double, asShot: Double) -> Double {
        let mired = 1e6 / asShot - t
        return mired > 20 ? 1e6 / mired : 50000
    }
}

extension Engine {
    /// The camera's as-shot colour temperature of a RAW file, if it records one.
    func asShotKelvin(url: URL) -> Double? {
        guard let raw = CIRAWFilter(imageURL: url) else { return nil }
        let k = Double(raw.neutralTemperature)
        return k > 1500 && k < 50000 ? k : nil
    }

    /// Auto white balance: measures the colour of the light from the near-neutral parts of the picture,
    /// leaving big coloured areas out. Returns temp and tint.
    func autoWhiteBalance(_ src: CIImage) -> (Double, Double)? {
        var neutral = DevelopSettings(); neutral.crop = .full
        let img0 = developed(src, neutral, Options())
        let long = max(img0.extent.width, img0.extent.height)
        let k = min(1, 256 / long)
        let small = img0.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard w > 4, h > 4 else { return nil }
        var px = [Float](repeating: 0, count: w * h * 4)
        background.render(small, toBitmap: &px, rowBytes: w * 16, bounds: small.extent, format: .RGBAf, colorSpace: linearSRGB)
        var sum = (0.0, 0.0, 0.0), n = 0.0
        var bright: [(Double, Double, Double, Double)] = []
        for i in 0..<(w * h) {
            let r = Double(px[i * 4]), g = Double(px[i * 4 + 1]), b = Double(px[i * 4 + 2])
            let mx = max(r, g, b), mn = min(r, g, b)
            guard mx > 0.03, mx < 0.95 else { continue }                 // skip black and clipped
            if (mx - mn) / mx > 0.6 { continue }                         // skip very saturated colours
            sum.0 += r; sum.1 += g; sum.2 += b; n += 1
            bright.append((r + g + b, r, g, b))
        }
        guard n > 50 else { return nil }
        bright.sort { $0.0 > $1.0 }
        let top = bright.prefix(max(10, bright.count / 20))
        var tb = (0.0, 0.0, 0.0)
        for t in top { tb.0 += t.1; tb.1 += t.2; tb.2 += t.3 }
        // Start from grey world mixed with white patch (the light's colour as gains relative to green), then
        // keep only the pixels that look neutral under that guess (white dress, grey suit, walls) and measure
        // again. Big coloured areas (a red lehenga, gold decor, grass) are then left out instead of being read
        // as the colour of the light. With hardly any neutral pixels the correction is made gentler.
        let N = Double(w * h)
        var gr = 0.55 * sum.0 / max(sum.1, 1e-6) + 0.45 * tb.0 / max(tb.1, 1e-6)
        var gb = 0.55 * sum.2 / max(sum.1, 1e-6) + 0.45 * tb.2 / max(tb.1, 1e-6)
        var share = 0.0
        for tol in [0.32, 0.24, 0.18, 0.14, 0.14] {
            var nr = 0.0, ng = 0.0, nb = 0.0, cnt = 0.0
            for p in bright {
                let r = p.1 / gr, g = p.2, b = p.3 / gb
                let mx = max(r, g, b), mn = min(r, g, b)
                if (mx - mn) / mx > tol { continue }
                let wt = p.0 * p.0                     // bright neutrals (white walls, curtains, shirts) show the light best; dark suits do not
                nr += p.1 * wt; ng += p.2 * wt; nb += p.3 * wt; cnt += 1
            }
            share = cnt / N
            if cnt < max(30, N * 0.01) { break }
            gr = nr / ng; gb = nb / ng
        }
        let m = max(1, gr, gb)
        guard let wb = whiteBalance(pick: (gr * 0.5 / m, 0.5 / m, gb * 0.5 / m)) else { return nil }
        let conf = share < 0.02 ? 0.6 : 1
        var temp = wb.0 * conf
        // Only very strong cooling is softened a little (red and gold decor can read as a "cast"); warm hall
        // light is otherwise corrected to neutral, so the photo does not keep a golden tint.
        if temp < -45 { temp = -45 + (temp + 45) * 0.8 }
        return (min(80, max(-80, temp.rounded())), min(60, max(-60, (wb.1 * conf).rounded())))
    }
}
