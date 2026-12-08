import Foundation
import CoreImage

/// Multi-camera shoots: line up each camera's clock with a reference camera and match its colours.
/// Same rules as the Windows app.
enum CameraSync {
    static let unknown = "Unknown camera"
    static func camera(_ p: Photo) -> String { let c = p.exif.camera.trimmingCharacters(in: .whitespaces); return c.isEmpty ? unknown : c }

    struct Group: Identifiable {
        let camera: String
        let photos: [Photo]
        var id: String { camera }
        var first: Date { photos.map(\.captured).min() ?? Date() }
        var last: Date { photos.map(\.captured).max() ?? Date() }
    }

    static func groups(_ photos: [Photo]) -> [Group] {
        Dictionary(grouping: photos, by: camera).map { Group(camera: $0.key, photos: $0.value.sorted { $0.captured < $1.captured }) }
            .sorted { $0.photos.count > $1.photos.count }
    }

    /// Moves the photo so its camera clock is `shift` seconds off (undoing any earlier shift).
    static func setShift(_ p: inout Photo, _ shift: Double) {
        p.captured = p.captured.addingTimeInterval(shift - p.timeShift)
        p.timeShift = shift
    }

    /// The shift that puts `other` at the same moment as `reference`.
    static func shiftFromPair(reference: Photo, other: Photo) -> Double {
        reference.captured.timeIntervalSince(other.captured) + other.timeShift
    }

    static func format(_ s: Double) -> String {
        let t = Int(abs(s).rounded())
        return (s < 0 ? "−" : "+") + String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
    }

    /// "+1:02:03", "-0:00:30", "90" (seconds), "-5m" or "2h"; nil when it can't be read.
    static func parse(_ text: String) -> Double? {
        var s = text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: " ", with: "")
        if s.isEmpty { return 0 }
        var sign = 1.0
        if s.hasPrefix("-") { sign = -1; s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        if s.hasSuffix("h"), let v = Double(s.dropLast()) { return sign * v * 3600 }
        if s.hasSuffix("m"), let v = Double(s.dropLast()) { return sign * v * 60 }
        if s.hasSuffix("s") { s.removeLast() }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3, !parts.contains(where: { $0.isEmpty }) else { return nil }
        var total = 0.0
        for p in parts { guard let v = Double(p), v >= 0 else { return nil }; total = total * 60 + v }
        return sign * total
    }

    // MARK: colour
    struct Stats { var r, g, b, lum, sat: Double }
    typealias Delta = (temp: Double, tint: Double, exposure: Double, saturation: Double)

    /// Average colour of the mid-tones, middle brightness and saturation (linear RGB float pixels).
    static func measure(_ images: [[Float]]) -> Stats {
        var r = 0.0, g = 0.0, b = 0.0, sat = 0.0, n = 0.0
        var lums: [Float] = []
        for px in images {
            var i = 0
            while i + 3 < px.count {
                let R = px[i], G = px[i + 1], B = px[i + 2]
                let y = 0.2126 * R + 0.7152 * G + 0.0722 * B
                lums.append(y)
                if y >= 0.03 && y <= 0.8 {
                    r += Double(R); g += Double(G); b += Double(B)
                    let mx = max(R, G, B), mn = min(R, G, B)
                    sat += mx > 0 ? Double((mx - mn) / mx) : 0; n += 1
                }
                i += 4
            }
        }
        guard n > 0, !lums.isEmpty else { return Stats(r: 1, g: 1, b: 1, lum: 0.18, sat: 0) }
        lums.sort()
        return Stats(r: r / n, g: g / n, b: b / n, lum: Double(lums[lums.count / 2]), sat: sat / n)
    }

    /// What to add to a camera's Temp, Tint, Exposure and Saturation so it looks like the reference.
    static func match(_ ref: Stats, _ cam: Stats) -> Delta {
        let R = cam.r / max(1e-6, ref.r), G = cam.g / max(1e-6, ref.g), B = cam.b / max(1e-6, ref.b)
        let t = log(B / R) / 0.6, m = (log(G) - 0.5 * (log(R) + log(B))) / 0.25
        let exp = min(1.5, max(-1.5, (log2(max(1e-4, ref.lum) / max(1e-4, cam.lum)) * 100).rounded() / 100))
        let sat = cam.sat < 0.01 ? 0 : min(40, max(-40, ((ref.sat / cam.sat - 1) * 100).rounded()))
        return (min(100, max(-100, (t * 100).rounded())), min(100, max(-100, (m * 100).rounded())), exp, sat)
    }

    /// Match refined by rendering a few rounds.
    static func solve(_ ref: Stats, _ cam: Stats, render: (Delta) -> Stats) -> Delta {
        var d = match(ref, cam)
        for _ in 0..<3 {
            let r = match(ref, render(d))
            if abs(r.temp) < 2 && abs(r.tint) < 2 && abs(r.exposure) < 0.03 && abs(r.saturation) < 3 { break }
            d = (min(100, max(-100, d.temp + r.temp)), min(100, max(-100, d.tint + r.tint)),
                 min(2, max(-2, ((d.exposure + r.exposure) * 100).rounded() / 100)), min(60, max(-60, d.saturation + r.saturation)))
        }
        return d
    }
}

extension Engine {
    /// A developed preview as linear float RGBA pixels (for measuring colour).
    func linearPixels(_ img: CIImage, long: Double = 320) -> [Float] {
        let k = min(1, long / max(1, Double(max(img.extent.width, img.extent.height))))
        let s = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let r = s.extent.integral
        let w = Int(r.width), h = Int(r.height)
        guard w > 0, h > 0 else { return [] }
        var px = [Float](repeating: 0, count: w * h * 4)
        background.render(s, toBitmap: &px, rowBytes: w * 16, bounds: r, format: .RGBAf, colorSpace: linearSRGB)
        return px
    }
}
