import Foundation
import CoreImage

/// Lightroom-style white balance presets. Temperatures in kelvin; tint in Bildfang's −100…100 units.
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

    /// Bildfang's Temp slider for a target colour temperature, given the photo's as-shot temperature.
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

    /// Auto white balance: mixes the average colour of the scene (grey world) with the colour of its
    /// brightest, not-clipped parts (white patch), ignoring very saturated colours. Returns temp and tint.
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
            guard mx > 0.01, mx < 0.95 else { continue }                 // skip black and clipped
            if (mx - mn) / mx > 0.6 { continue }                         // skip very saturated colours
            sum.0 += r; sum.1 += g; sum.2 += b; n += 1
            bright.append((r + g + b, r, g, b))
        }
        guard n > 50 else { return nil }
        bright.sort { $0.0 > $1.0 }
        let top = bright.prefix(max(10, bright.count / 20))
        var tb = (0.0, 0.0, 0.0)
        for t in top { tb.0 += t.1; tb.1 += t.2; tb.2 += t.3 }
        func norm(_ c: (Double, Double, Double)) -> (Double, Double, Double) {
            let m = max(c.0, c.1, c.2, 1e-6); return (c.0 / m * 0.5, c.1 / m * 0.5, c.2 / m * 0.5)
        }
        let a = norm(sum), b = norm(tb)
        let mix = (0.55 * a.0 + 0.45 * b.0, 0.55 * a.1 + 0.45 * b.1, 0.55 * a.2 + 0.45 * b.2)
        guard let wb = whiteBalance(pick: mix) else { return nil }
        // stay gentle: auto never swings further than most real scenes need
        return (min(80, max(-80, wb.0)), min(60, max(-60, wb.1)))
    }
}
