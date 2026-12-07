import Foundation
import CoreImage

/// Measures the "look" of a reference picture (an edited photo, a screenshot of one) and works out develop
/// settings that give a photo the same look: brightness, contrast, faded or deep blacks, soft or bright
/// whites, colour cast, colour in shadows and highlights, saturation and vignette.
extension Engine {
    struct LookProfile {
        var p01 = 0.0, p10 = 0.0, p50 = 0.0, p90 = 0.0, p99 = 0.0
        var cast: [(Double, Double, Double)] = [(0, 0, 0), (0, 0, 0), (0, 0, 0)]   // mean colour offset (rgb − luma): shadows, mids, highlights
        var chroma = 0.0            // mean colourfulness
        var edgeRatio = 1.0         // brightness of the border ÷ brightness of the centre (vignette)
    }

    /// Profile of an image as it is shown (sRGB). `crop` is a normalised rect with a top-left origin.
    func lookProfile(_ image: CIImage, crop: CGRect? = nil) -> LookProfile {
        var img = image
        let e = img.extent
        if let c = crop, c.width > 0.05, c.height > 0.05 {
            let r = CGRect(x: e.minX + c.minX * e.width, y: e.minY + (1 - c.maxY) * e.height, width: c.width * e.width, height: c.height * e.height)
            img = img.cropped(to: r)
        }
        let ext = img.extent
        let k = min(1, 300 / max(ext.width, ext.height))
        let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard w > 8, h > 8 else { return LookProfile() }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        context.render(small, toBitmap: &px, rowBytes: w * 4,
                       bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: CGFloat(w), height: CGFloat(h)),
                       format: .RGBA8, colorSpace: srgb)
        var hist = [Int](repeating: 0, count: 256)
        var sums = [(0.0, 0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 0.0)]
        var chroma = 0.0
        var edge = 0.0, edgeN = 0.0, centre = 0.0, centreN = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
                let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                hist[min(255, Int(l * 255))] += 1
                chroma += max(r, g, b) - min(r, g, b)
                let z = l < 0.3 ? 0 : l < 0.7 ? 1 : 2
                // weight mid-saturated pixels: they show the grade; very saturated objects would mislead
                let wgt = 1 - min(1, (max(r, g, b) - min(r, g, b)) * 1.6)
                sums[z].0 += (r - l) * wgt; sums[z].1 += (g - l) * wgt; sums[z].2 += (b - l) * wgt; sums[z].3 += wgt
                let dx = Double(x) / Double(w) - 0.5, dy = Double(y) / Double(h) - 0.5
                let d = (dx * dx + dy * dy).squareRoot()
                if d > 0.45 { edge += l; edgeN += 1 } else if d < 0.2 { centre += l; centreN += 1 }
            }
        }
        let n = Double(w * h)
        func pct(_ q: Double) -> Double {
            var acc = 0
            for i in 0..<256 { acc += hist[i]; if Double(acc) >= q * n { return Double(i) / 255 } }
            return 1
        }
        var p = LookProfile()
        p.p01 = pct(0.01); p.p10 = pct(0.10); p.p50 = pct(0.5); p.p90 = pct(0.9); p.p99 = pct(0.99)
        p.cast = sums.map { (v: (Double, Double, Double, Double)) -> (Double, Double, Double) in
            v.3 > 1 ? (v.0 / v.3, v.1 / v.3, v.2 / v.3) : (0.0, 0.0, 0.0)
        }
        p.chroma = chroma / n
        p.edgeRatio = edgeN > 0 && centreN > 0 && centre > 0 ? (edge / edgeN) / (centre / centreN) : 1
        return p
    }

    /// Partial develop settings that turn `target` (rendered with `base`) toward the reference's look.
    func matchLook(reference ref: LookProfile, target src: CIImage, base: DevelopSettings) -> [String: Any] {
        var neutral = DevelopSettings()
        neutral.crop = base.crop; neutral.angle = base.angle; neutral.aspect = base.aspect
        neutral.lensProfile = base.lensProfile
        let t = lookProfile(output(src, neutral, Options()))
        var d: [String: Any] = [:]
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)).rounded() }

        // black & white?
        if ref.chroma < 0.015 && t.chroma > 0.04 { d["bw"] = true }

        // brightness and contrast
        let ev = log2(pow(max(ref.p50, 0.02) / max(t.p50, 0.02), 2.2)) * 0.75
        d["exposure"] = (min(2, max(-2, ev)) * 100).rounded() / 100
        let spreadRef = max(0.05, ref.p90 - ref.p10), spreadT = max(0.05, t.p90 - t.p10)
        d["contrast"] = clamp((spreadRef / spreadT - 1) * 110, -60, 60)

        // ends of the tonal range: faded (matte) blacks / soft whites go into the curve, deep ones into the sliders
        var curve: [[String: Double]] = []
        let lift = ref.p01 - t.p01
        if ref.p01 > 0.06 && lift > 0.03 {
            curve.append(["x": 0, "y": min(0.2, ref.p01 * 0.85)]); d["blacks"] = 0.0
        } else {
            curve.append(["x": 0, "y": 0]); d["blacks"] = clamp(lift * 280, -60, 30)
        }
        let drop = ref.p99 - t.p99
        if ref.p99 < 0.93 && drop < -0.03 {
            curve.append(["x": 1, "y": max(0.8, ref.p99 + 0.03)]); d["whites"] = 0.0
        } else {
            curve.append(["x": 1, "y": 1]); d["whites"] = clamp(drop * 200, -50, 50)
        }
        if curve[0]["y"]! > 0 || curve[1]["y"]! < 1 {
            d["curveRGB"] = [curve[0], ["x": 0.25, "y": 0.25 + curve[0]["y"]! * 0.4], ["x": 0.75, "y": 0.75 - (1 - curve[1]["y"]!) * 0.4], curve[1]]
        }
        // shadows/highlights: keep the reference's dark mood or open look
        d["shadows"] = clamp((ref.p10 - t.p10) * 160, -40, 50)
        d["highlights"] = clamp((ref.p90 - t.p90) * 160, -60, 30)

        // overall colour cast (mid-tones) → white balance
        let mR = ref.cast[1], mT = t.cast[1]
        let dr = mR.0 - mT.0, dg = mR.1 - mT.1, db = mR.2 - mT.2
        d["temp"] = clamp((dr - db) * 260, -60, 60)
        d["tint"] = clamp(((dr + db) / 2 - dg) * 260, -40, 40)

        // colour in shadows and highlights (relative to the mids) → colour grading
        func wheel(_ z: Int) -> [String: Double]? {
            let rr = (ref.cast[z].0 - ref.cast[1].0) - (t.cast[z].0 - t.cast[1].0)
            let gg = (ref.cast[z].1 - ref.cast[1].1) - (t.cast[z].1 - t.cast[1].1)
            let bb = (ref.cast[z].2 - ref.cast[1].2) - (t.cast[z].2 - t.cast[1].2)
            let mx = max(rr, gg, bb), mn = min(rr, gg, bb)
            let span = mx - mn
            guard span > 0.008 else { return nil }
            let (h, _, _) = ColorLUT.rgb2hsv(rr - mn, gg - mn, bb - mn)
            return ["hue": (h * 360).rounded(), "sat": min(60, (span / 0.3 * 100).rounded()), "lum": 0]
        }
        var grading: [String: Any] = [:]
        if let s = wheel(0) { grading["shadows"] = s }
        if let h = wheel(2) { grading["highlights"] = h }
        if !grading.isEmpty { grading["blending"] = 50.0; grading["balance"] = 0.0; d["grading"] = grading }

        // saturation
        if d["bw"] == nil {
            let ratio = ref.chroma / max(0.01, t.chroma)
            d["saturation"] = clamp((ratio - 1) * 80, -70, 45)
        }
        // vignette
        d["vignetteAmount"] = clamp((ref.edgeRatio - t.edgeRatio) * 160, -60, 25)
        return d
    }
}
