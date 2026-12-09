import Foundation
import CoreImage
import Vision

/// "Balance Tone": looks at what a photo really renders to (not a guess from sliders) and fine-tunes
/// Highlights, Shadows, Whites, Blacks (and, for faces, a little Exposure) until the result is clean:
/// no blown highlights, no crushed or muddy shadows, faces well exposed. Moves stay close to the
/// photo's current settings, so a preset keeps its look and is only fitted to this particular photo.
extension Engine {
    struct ToneStats {
        var p005 = 0.0, p05 = 0.0, p50 = 0.0, p95 = 0.0, p995 = 0.0
        var clipHigh = 0.0      // share of pixels that hit white
        var crushed = 0.0       // share of pixels that are pure black
        var face: Double? = nil // average brightness of the faces (sRGB 0…1)
        var faceClip = 0.0      // share of face pixels that hit white
    }

    /// What changed, in words (for the toast).
    struct BalanceReport { var settings: DevelopSettings; var notes: [String] }

    func toneStats(_ src: CIImage, _ s0: DevelopSettings, faces: [CGRect]) -> ToneStats {
        // Brightness only: measure on a ~400 px copy and leave out the detail work (Denoise, noise reduction,
        // sharpening, grain), which does not move the tones but made Balance with Denoise on very slow.
        let srcLong = max(src.extent.width, src.extent.height)
        let src = srcLong > 420 ? src.samplingLinear().transformed(by: CGAffineTransform(scaleX: 400 / srcLong, y: 400 / srcLong)) : src
        var s = s0
        s.denoise = 0; s.nrLuminance = 0; s.nrColor = 0; s.sharpenAmount = 0; s.grainAmount = 0
        var opt = Options(); opt.fullScale = min(1, 400 / srcLong)
        let img = output(src, s, opt)
        let ext = img.extent
        let long = max(ext.width, ext.height)
        guard long > 0 else { return ToneStats() }
        let k = min(1, 360 / long)
        let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard w > 4, h > 4 else { return ToneStats() }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        background.render(small, toBitmap: &px, rowBytes: w * 4,
                       bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: CGFloat(w), height: CGFloat(h)),
                       format: .RGBA8, colorSpace: srgb)
        var hist = [Int](repeating: 0, count: 256)
        var clip = 0, crush = 0
        var faceSum = 0.0, faceN = 0, faceClip = 0
        // faces arrive in normalised coordinates with the origin at the bottom left; the bitmap's first row is the top
        let fr = faces.map { CGRect(x: $0.minX * CGFloat(w), y: (1 - $0.maxY) * CGFloat(h), width: $0.width * CGFloat(w), height: $0.height * CGFloat(h)) }
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                let l = (2126 * r + 7152 * g + 722 * b) / 10000
                hist[min(255, l)] += 1
                if l >= 246 && max(r, g, b) >= 254 { clip += 1 }   // a saturated colour touching 255 in one channel is not blown
                if l <= 2 { crush += 1 }
                if !fr.isEmpty, fr.contains(where: { $0.insetBy(dx: $0.width * 0.2, dy: $0.height * 0.15).contains(CGPoint(x: x, y: y)) }) {
                    faceSum += Double(l) / 255; faceN += 1
                    if max(r, g, b) >= 252 { faceClip += 1 }
                }
            }
        }
        let n = Double(w * h)
        func pct(_ q: Double) -> Double {
            var acc = 0
            for i in 0..<256 { acc += hist[i]; if Double(acc) >= q * n { return Double(i) / 255 } }
            return 1
        }
        var st = ToneStats()
        st.p005 = pct(0.005); st.p05 = pct(0.05); st.p50 = pct(0.5); st.p95 = pct(0.95); st.p995 = pct(0.995)
        st.clipHigh = Double(clip) / n; st.crushed = Double(crush) / n
        if faceN > 20 { st.face = faceSum / Double(faceN); st.faceClip = Double(faceClip) / Double(faceN) }
        return st
    }

    /// Normalised face rectangles (bottom-left origin) found in the photo, largest first (at most 6).
    func faceRects(_ src: CIImage) -> [CGRect] {
        let ext = src.extent
        let k = min(1, 900 / max(ext.width, ext.height))
        let small = src.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let cg = background.createCGImage(small, from: small.extent) else { return [] }
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        let faces = (req.results ?? []).map(\.boundingBox).filter { $0.width * $0.height > 0.0008 }
        return Array(faces.sorted { $0.width * $0.height > $1.width * $1.height }.prefix(6))
    }

    func balanceTone(_ src: CIImage, _ start: DevelopSettings, faces knownFaces: [CGRect]? = nil) -> BalanceReport {
        // work on a small copy: the measurements need ~360 px, and this keeps Auto Tone instant
        let long = max(src.extent.width, src.extent.height)
        let src = long > 1000 ? src.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": 1000 / long, "inputAspectRatio": 1]) : src
        let faces = knownFaces ?? faceRects(output(src, start, Options()))   // after crop, like the stats
        var s = start
        var notes: [String] = []
        let first = toneStats(src, s, faces: faces)

        // Scene: night / stage photos have lamps that may clip; low-key keeps its dark mood
        var plain = DevelopSettings(); plain.temp = s.temp; plain.tint = s.tint; plain.exposure = s.exposure
        let raw = toneStats(src, plain, faces: [])
        let night = raw.p50 < 0.16 && raw.p995 > 0.55
        let lowKey = !night && raw.p50 < 0.3
        // a dark photo whose brightest parts are dull too is under-exposed, not a deliberate low-key image
        let underExposed = !night && raw.p50 < 0.34 && raw.p995 < 0.72
        let hiTol = night ? 0.02 : 0.004

        // the preset's intent: a matte / faded look lifts its blacks on purpose
        let lift0 = s.curveRGB.sorted { $0.x < $1.x }.first.map { $0.x < 0.02 ? $0.y : 0 } ?? 0
        let matte = lift0 >= 0.04 || start.blacks >= 12
        let shadowCap: Double = night ? 25 : 75
        let shadowMax = max(start.shadows, min(shadowCap, start.shadows + 40))
        let shadowMin = min(start.shadows, start.shadows - 40)

        var st = first
        for _ in 0..<6 {
            var changed = false
            // 1 · highlights: recover anything that blows out (faces count double – a white face is never right)
            let blown = max(st.clipHigh, st.faceClip * 2)
            if blown > hiTol {
                if s.highlights > -100 {
                    s.highlights = max(-100, s.highlights - min(35, 10 + blown * 2500).rounded())
                } else if s.whites > start.whites - 50 {
                    s.whites = max(-100, s.whites - 10)
                } else if s.exposure > start.exposure - 0.6 {
                    s.exposure = ((s.exposure - 0.15) * 100).rounded() / 100
                }
                changed = true
            } else if !night && !lowKey && st.p995 < 0.9 && st.clipHigh < hiTol / 4 && s.whites < start.whites + 30 {
                // dull top end: let the brightest parts reach near white
                s.whites = min(100, s.whites + max(4, ((0.95 - st.p995) * 90).rounded())); changed = true
            }

            // 2 · shadows: open crushed shadows, but never into a grey, flat or noisy lift
            let shadowFlatAt = matte ? 0.30 : lowKey ? 0.16 : 0.22
            if st.crushed > (night ? 0.08 : 0.02) && st.p05 < 0.035 && s.shadows < shadowMax {
                s.shadows = min(shadowMax, s.shadows + min(20, max(6, (st.crushed * 300).rounded()))); changed = true
            } else if st.p05 > shadowFlatAt && s.shadows > shadowMin && s.shadows > 0 {
                s.shadows = max(shadowMin, max(0, s.shadows - 12)); changed = true
            }

            // 3 · blacks: a clean photo has a true black somewhere (unless the look is matte on purpose)
            if !matte {
                if st.p005 > (night ? 0.03 : 0.07) && s.blacks > start.blacks - 30 {
                    s.blacks = max(-100, s.blacks - 6); changed = true
                } else if st.p005 < 0.004 && st.crushed > 0.04 && s.blacks < start.blacks + 15 {
                    s.blacks = min(100, s.blacks + 5); changed = true
                }
            }

            // far too dark or too bright overall (not night or low-key): move exposure toward a usable middle
            if !night && (!lowKey || underExposed) {
                if st.p50 < 0.40 && st.p995 < 0.93 && (st.face ?? 0) < 0.6 && s.exposure < start.exposure + 1.0 {
                    s.exposure = ((s.exposure + min(0.4, (0.52 - st.p50) * 3)) * 100).rounded() / 100; changed = true
                } else if st.p50 > 0.84 && (st.face ?? 1) > 0.5 && s.exposure > start.exposure - 1.0 {
                    s.exposure = ((s.exposure - min(0.4, (st.p50 - 0.72) * 3)) * 100).rounded() / 100; changed = true
                }
            }

            // 4 · faces: well exposed skin is what a wedding client sees first
            if let f = st.face {
                if f < (night || lowKey ? 0.3 : 0.38) {
                    if s.shadows < shadowMax { s.shadows = min(shadowMax, s.shadows + 8); changed = true }
                    if f < 0.28 && s.exposure < start.exposure + 0.6 { s.exposure = ((s.exposure + 0.1) * 100).rounded() / 100; changed = true }
                } else if f > 0.78 && s.exposure > start.exposure - 0.6 {
                    s.exposure = ((s.exposure - 0.1) * 100).rounded() / 100
                    s.highlights = max(-100, s.highlights - 8); changed = true
                }
            }
            if !changed { break }
            st = toneStats(src, s, faces: faces)
        }

        func note(_ name: String, _ a: Double, _ b: Double, _ fmt: String = "%+.0f") {
            if abs(a - b) >= 0.5 || (name == "Exposure" && abs(a - b) >= 0.04) { notes.append("\(name) \(String(format: fmt, b - a))") }
        }
        note("Highlights", start.highlights, s.highlights); note("Shadows", start.shadows, s.shadows)
        note("Whites", start.whites, s.whites); note("Blacks", start.blacks, s.blacks)
        note("Exposure", start.exposure, s.exposure, "%+.2f")
        return BalanceReport(settings: s, notes: notes)
    }
}
