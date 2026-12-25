import Foundation
import CoreImage

/// Auto Tone learned from Lightroom Classic. Lightroom's own Auto is a closed Adobe algorithm, so Bildfang learns it:
/// the photographer applies Auto in Lightroom to some photos and saves the metadata (⌘S / XMP); Bildfang reads the
/// values Lightroom chose (Exposure, Contrast, Highlights, Shadows, Whites, Blacks, Vibrance, Saturation), measures
/// the same photos itself and fits how Lightroom decides. From then on Auto Tone in Bildfang sets what Lightroom
/// would set. Without a learned model Bildfang uses its own Auto Tone.
struct LightroomAutoModel: Codable {
    static let outputs = ["exposure", "contrast", "highlights", "shadows", "whites", "blacks", "vibrance", "saturation"]
    var coef: [[Double]]          // one row per output, one weight per feature
    var samples: Int
    var meanError: [Double]       // average difference to Lightroom on the learning photos, per output
    var learned = Date()

    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SBH", isDirectory: true).appendingPathComponent("lightroom-auto.json")
    }
    static func load() -> LightroomAutoModel? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LightroomAutoModel.self, from: d)
    }
    func save() throws {
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.url, options: .atomic)
    }
    static func forget() { try? FileManager.default.removeItem(at: url) }

    /// What the photo looks like before any edit: tone percentiles, clipping and mean of the neutral render.
    static func features(_ h: Engine.Histogram) -> [Double] {
        func pct(_ a: [Float], _ q: Float) -> Double {
            let total = max(1e-6, a.reduce(0, +))
            var acc: Float = 0
            for i in 0..<256 { acc += a[i]; if acc >= q * total { return Double(i) / 255 } }
            return 1
        }
        let total = Double(max(1e-6, h.l.reduce(0, +)))
        var mean = 0.0
        for i in 0..<256 { mean += Double(h.l[i]) * Double(i) / 255 }
        mean /= total
        let hiSum: Float = h.l[245...].reduce(0, +), loSum: Float = h.l[..<10].reduce(0, +)
        let hi: Double = Double(hiSum) / total, lo: Double = Double(loSum) / total
        let qs: [Float] = [0.005, 0.05, 0.1, 0.25, 0.5, 0.75, 0.9, 0.995]
        var out: [Double] = [1]
        for q in qs { out.append(pct(h.l, q)) }
        out.append(mean); out.append(hi); out.append(lo)
        return out
    }

    func predict(_ f: [Double]) -> [Double] {
        var out: [Double] = []
        for row in coef {
            var sum: Double = 0
            for (a, b) in zip(row, f) { sum += a * b }
            out.append(sum)
        }
        return out
    }

    /// The settings Lightroom would choose for this photo (on top of `base`: white balance and the rest stay).
    func apply(_ f: [Double], to base: DevelopSettings) -> DevelopSettings {
        let v = predict(f)
        func c(_ x: Double, _ lo: Double, _ hi: Double, _ step: Double = 1) -> Double { (min(hi, max(lo, x)) / step).rounded() * step }
        var s = base
        s.exposure = c(v[0], -5, 5, 0.05)
        s.contrast = c(v[1], -100, 100); s.highlights = c(v[2], -100, 100); s.shadows = c(v[3], -100, 100)
        s.whites = c(v[4], -100, 100); s.blacks = c(v[5], -100, 100)
        s.vibrance = c(v[6], -100, 100); s.saturation = c(v[7], -100, 100)
        return s
    }

    /// Least squares with a little ridge, solved with Gaussian elimination (features × features).
    /// The features are standardized first (feature 0 is the bias), so the ridge treats a feature with a small range
    /// (like the share of clipped highlights) the same as one with a large range; the weights are turned back after.
    static func fit(_ X: [[Double]], _ Y: [[Double]], ridge: Double = 0.02) -> LightroomAutoModel {
        let n = X.count, k = X.first?.count ?? 0
        var mean = [Double](repeating: 0, count: k), sd = [Double](repeating: 1, count: k)
        if n > 0 {
            for j in 1..<max(1, k) {
                var m: Double = 0
                for i in 0..<n { m += X[i][j] }
                m /= Double(n)
                var v: Double = 0
                for i in 0..<n { let d = X[i][j] - m; v += d * d }
                let s: Double = (v / Double(n)).squareRoot()
                mean[j] = m; sd[j] = s > 1e-9 ? s : 1
            }
        }
        var Z: [[Double]] = X
        for i in 0..<n { for j in 1..<max(1, k) { Z[i][j] = (X[i][j] - mean[j]) / sd[j] } }
        var rows: [[Double]] = []
        var errs: [Double] = []
        for o in 0..<outputs.count {
            var A = [[Double]](repeating: [Double](repeating: 0, count: k + 1), count: k)
            for i in 0..<n { for a in 0..<k {
                for b in 0..<k { A[a][b] += Z[i][a] * Z[i][b] }
                A[a][k] += Z[i][a] * Y[i][o]
            } }
            for a in 1..<k { A[a][a] += ridge * Double(n) }      // not on the bias
            // solve
            for col in 0..<k {
                let piv = (col..<k).max { abs(A[$0][col]) < abs(A[$1][col]) }!
                A.swapAt(col, piv)
                let d = A[col][col]
                guard abs(d) > 1e-12 else { continue }
                for j in col...k { A[col][j] /= d }
                for r in 0..<k where r != col {
                    let f = A[r][col]
                    if f != 0 { for j in col...k { A[r][j] -= f * A[col][j] } }
                }
            }
            let ws: [Double] = (0..<k).map { A[$0][k] }
            var w: [Double] = ws
            if k > 0 {
                var bias: Double = ws[0]
                for j in 1..<k { w[j] = ws[j] / sd[j]; bias -= ws[j] * mean[j] / sd[j] }
                w[0] = bias
            }
            rows.append(w)
            var errSum: Double = 0
            for i in 0..<n {
                var pred: Double = 0
                for (a, b) in zip(w, X[i]) { pred += a * b }
                errSum += abs(pred - Y[i][o])
            }
            let e: Double = errSum / Double(max(1, n))
            errs.append(e)
        }
        return LightroomAutoModel(coef: rows, samples: n, meanError: errs)
    }

    /// Lightroom's Auto values from a photo's XMP (a sidecar .xmp next to it, or the XMP inside JPEG / DNG / TIFF).
    static func lightroomValues(for photo: URL) -> [Double]? {
        var texts: [String] = []
        let side = photo.deletingPathExtension().appendingPathExtension("xmp")
        if let t = try? String(contentsOf: side, encoding: .utf8) { texts.append(t) }
        if let h = try? FileHandle(forReadingFrom: photo) {
            let d = h.readData(ofLength: 4 << 20); try? h.close()
            let t = String(decoding: d, as: UTF8.self)
            if let r = t.range(of: "<x:xmpmeta"), let e = t.range(of: "</x:xmpmeta>", range: r.upperBound..<t.endIndex) {
                texts.append(String(t[r.lowerBound..<e.upperBound]))
            }
        }
        for t in texts {
            func num(_ k: String) -> Double? {
                for p in ["crs:\(k)=\"([^\"]*)\"", "<crs:\(k)>([^<]*)</crs:\(k)>"] {
                    if let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                       let r = Range(m.range(at: 1), in: t) {
                        var s = t[r].trimmingCharacters(in: .whitespaces); if s.hasPrefix("+") { s.removeFirst() }
                        return Double(s)
                    }
                }
                return nil
            }
            guard let ex = num("Exposure2012") else { continue }
            var v: [Double] = [ex]
            for key in ["Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012", "Vibrance", "Saturation"] {
                v.append(num(key) ?? 0)
            }
            if v.contains(where: { $0 != 0 }) { return v }
        }
        return nil
    }
}

extension Engine {
    /// The features of a photo as it comes, with only its white balance (what Lightroom's Auto looks at).
    func lightroomFeatures(_ src: CIImage, base: DevelopSettings) -> [Double] {
        var neutral = DevelopSettings(); neutral.temp = base.temp; neutral.tint = base.tint
        return LightroomAutoModel.features(histogram(output(src, neutral, Options())))
    }
}
