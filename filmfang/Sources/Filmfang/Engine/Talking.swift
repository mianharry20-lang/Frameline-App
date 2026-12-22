import CoreVideo
import Foundation
import Vision

/// One face at one moment, for finding people who talk.
struct MouthSample {
    var t: Double
    var x: Double, y: Double      // middle of the face, 0…1
    var size: Double              // face height / frame height
    var motion: Double            // how much the picture of the mouth changed since the last sample (0: still)
    var still: Double             // the same for the nose: the head itself moving
    var open: Double              // inner lips opening, % of the face height
    var width: Double             // lips width, % of the face height
    var frontal: Bool             // looking at the camera
}

/// The same person over time.
struct MouthTrack { var samples: [MouthSample] = [] }

/// Follows every face of a clip and looks at its mouth 15 times a second. Checked by eye on 77 wedding clips
/// (S-Log3, faces from 7 % of the frame height): 11 of 15 talking parts found, no laugh, smile or kiss taken for talking.
final class MouthReader {
    static let perSecond = 15.0
    private static let w = 32, h = 24
    private(set) var tracks: [MouthTrack] = []
    private var last: [(mouth: [Float], nose: [Float])] = []

    func add(_ pb: CVPixelBuffer, orientation: CGImagePropertyOrientation, faces: [VNFaceObservation], t: Double) {
        guard faces.contains(where: { $0.boundingBox.height > 0.05 }) else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let raw = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return }
        let base = raw.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let rw = Double(CVPixelBufferGetWidthOfPlane(pb, 0)), rh = Double(CVPixelBufferGetHeightOfPlane(pb, 0))
        let turned = orientation == .right || orientation == .left
        let W = turned ? rh : rw, H = turned ? rw : rh                 // the upright picture

        for f in faces where f.boundingBox.height > 0.05 {
            guard let l = f.landmarks, let le = l.leftEye, let re = l.rightEye, let inner = l.innerLips, let outer = l.outerLips else { continue }
            func points(_ g: VNFaceLandmarkRegion2D) -> [(Double, Double)] {
                g.pointsInImage(imageSize: CGSize(width: W, height: H)).map { (Double($0.x), H - Double($0.y)) }
            }
            func middle(_ v: [(Double, Double)]) -> (Double, Double) {
                (v.map(\.0).reduce(0, +) / Double(max(1, v.count)), v.map(\.1).reduce(0, +) / Double(max(1, v.count)))
            }
            let e1 = middle(points(le)), e2 = middle(points(re)), lips = points(outer), m = middle(lips)
            var ux = e2.0 - e1.0, uy = e2.1 - e1.1
            let eyes = (ux * ux + uy * uy).squareRoot()
            guard eyes > 2 else { continue }
            ux /= eyes; uy /= eyes
            if ux < 0 { ux = -ux; uy = -uy }
            let vx = -uy, vy = ux, fh = Double(f.boundingBox.height) * H
            func extent(_ v: [(Double, Double)], _ x: Double, _ y: Double) -> Double {
                let s = v.map { $0.0 * x + $0.1 * y }
                return (s.max() ?? 0) - (s.min() ?? 0)
            }
            // the patches hang on the eyes, not on the lips
            let ec = ((e1.0 + e2.0) / 2, (e1.1 + e2.1) / 2)
            let down = (m.0 - ec.0) * vx + (m.1 - ec.1) * vy, side = (m.0 - ec.0) * ux + (m.1 - ec.1) * uy
            func patch(_ du: Double, _ dv: Double) -> [Float] {
                var out = [Float](repeating: 0, count: Self.w * Self.h)
                for y in 0..<Self.h { for x in 0..<Self.w {
                    let a = (Double(x) + 0.5) / Double(Self.w) - 0.5, b = (Double(y) + 0.5) / Double(Self.h) - 0.5
                    let X = ec.0 + ux * (du + a * fh * 0.42) + vx * (dv + b * fh * 0.32)
                    let Y = ec.1 + uy * (du + a * fh * 0.42) + vy * (dv + b * fh * 0.32)
                    let (px, py): (Double, Double)                     // back to the picture as it is stored
                    switch orientation {
                    case .right: (px, py) = (Y, rh - X)
                    case .left: (px, py) = (rw - Y, X)
                    case .down: (px, py) = (rw - X, rh - Y)
                    default: (px, py) = (X, Y)
                    }
                    let x0 = min(max(px, 0), rw - 2), y0 = min(max(py, 0), rh - 2), xi = Int(x0), yi = Int(y0)
                    let fx = Float(x0 - Double(xi)), fy = Float(y0 - Double(yi)), p = base + yi * stride + xi
                    out[y * Self.w + x] = (Float(p[0]) * (1 - fx) + Float(p[1]) * fx) * (1 - fy) + (Float(p[stride]) * (1 - fx) + Float(p[stride + 1]) * fx) * fy
                } }
                // independent of brightness and contrast (log footage, shade)
                let mean = out.reduce(0, +) / Float(out.count)
                let sd = (out.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(out.count)).squareRoot() + 3
                return out.map { ($0 - mean) / sd }
            }
            let now = (mouth: patch(side, down), nose: patch(side * 0.4, down * 0.4))
            var s = MouthSample(t: t, x: Double(f.boundingBox.midX), y: Double(f.boundingBox.midY), size: Double(f.boundingBox.height), motion: -1, still: 0,
                                open: extent(points(inner), vx, vy) / fh * 100, width: extent(lips, ux, uy) / fh * 100,
                                frontal: abs(f.yaw?.doubleValue ?? 0) < 0.3 && abs(f.pitch?.doubleValue ?? 0) < 0.35)
            // the same person as in one of the last samples?
            var best: (Double, Int)? = nil
            for (i, tr) in tracks.enumerated() {
                guard let o = tr.samples.last, o.t < t, t - o.t <= 0.4, abs(log(s.size / o.size)) < 0.4 else { continue }
                let dx = (s.x - o.x) * W / H, dy = s.y - o.y, d = (dx * dx + dy * dy).squareRoot() / s.size
                if d < 0.6, d < best?.0 ?? 9 { best = (d, i) }
            }
            if let (_, i) = best {
                s.motion = Self.change(now.mouth, last[i].mouth)
                s.still = Self.change(now.nose, last[i].nose)
                tracks[i].samples.append(s); last[i] = now
            } else {
                tracks.append(MouthTrack(samples: [s])); last.append(now)
            }
        }
    }

    /// Mean difference of two patches at the best of 9 shifts of ±1 pixel (the landmarks tremble by about that much).
    private static func change(_ a: [Float], _ b: [Float]) -> Double {
        var best = Float.infinity
        for dy in -1...1 { for dx in -1...1 {
            var s: Float = 0
            for y in Swift.stride(from: 2, to: 22, by: 2) { for x in Swift.stride(from: 2, to: 30, by: 2) {
                s += abs(a[y * w + x] - b[(y + dy) * w + x + dx])
            } }
            best = min(best, s / 140)
        } }
        return Double(best)
    }
}

enum Talking {
    /// Parts of 1 s or more in which this person talks. Within 1.5 s the mouth moves clearly more than the nose, opens and
    /// closes at least three times, and comes close to shut in between. A laugh or a smile stays open and wide, a turning
    /// head moves the nose as well, and in profile the lips look narrow: none of these is talking.
    static func parts(_ track: MouthTrack) -> [(start: Double, end: Double, frontal: Bool)] {
        let f = track.samples.filter { $0.motion >= 0 }
        // smaller faces: the lips are too few pixels to tell
        guard let end = f.last?.t, f.reduce(0, { $0 + $1.size }) / Double(f.count) >= 0.07 else { return [] }
        var talk = [Bool](repeating: false, count: f.count)
        func at(_ v: [Double], _ p: Double) -> Double { v[min(v.count - 1, Int(Double(v.count) * p))] }
        for a in f.indices {
            guard end >= f[a].t + 1.4 else { break }
            var b = a
            while b < f.count, f[b].t < f[a].t + 1.5 { b += 1 }
            let q = f[a..<b]
            guard q.count >= 17 else { continue }
            let motion = q.reduce(0) { $0 + $1.motion } / Double(q.count), still = q.reduce(0) { $0 + $1.still } / Double(q.count)
            guard motion - still >= 0.08, still <= 0.17 else { continue }
            let raw = q.map(\.open)
            let open = raw.indices.map { i -> Double in let n = raw[max(0, i - 1)...min(raw.count - 1, i + 1)].sorted(); return n[n.count / 2] }
            let sorted = open.sorted(), width = q.map(\.width).sorted()[q.count / 2]
            guard at(sorted, 0.9) - at(sorted, 0.1) >= 2.5, at(sorted, 0.15) <= 4.2, width >= 24, width <= 36, turns(open) >= 3 else { continue }
            // a laugh that begins or a head that starts to turn opens the mouth once; talking opens it again and again
            let lo = at(sorted, 0.1), range = at(sorted, 0.9) - lo
            guard at(q.map(\.still).sorted(), 0.75) <= 0.22, openings(open, above: lo + range * 0.6, below: lo + range * 0.4) >= 2 else { continue }
            let wide = zip(q, open).filter { $0.1 >= lo + range * 0.6 }.map(\.0.width).sorted()
            guard wide[wide.count / 2] <= 36 else { continue }          // open lips this wide are a laugh
            for i in a..<b { talk[i] = true }
        }
        var out: [(start: Double, end: Double, frontal: Bool)] = []
        var i = 0
        while i < f.count {
            guard talk[i] else { i += 1; continue }
            var e = i
            while e + 1 < f.count, talk[e + 1] { e += 1 }
            if f[e].t - f[i].t >= 1 { out.append((f[i].t, f[e].t, f[i...e].filter(\.frontal).count * 2 > e - i)) }
            i = e + 1
        }
        return out
    }

    /// How many separate times the mouth goes from nearly shut to open.
    static func openings(_ v: [Double], above: Double, below: Double) -> Int {
        var n = 0, open = false
        for x in v {
            if !open, x >= above { open = true; n += 1 } else if open, x <= below { open = false }
        }
        return n
    }

    /// How often the mouth changes between opening and closing (by at least 0.8 % of the face height).
    static func turns(_ v: [Double]) -> Int {
        guard var lo = v.first else { return 0 }
        var hi = lo, dir = 0, n = 0
        for x in v {
            if dir >= 0 { hi = max(hi, x); if x < hi - 0.8 { dir = -1; lo = x; n += 1 } }
            if dir <= 0 { lo = min(lo, x); if x > lo + 0.8 { dir = 1; hi = x; n += 1 } }
        }
        return n
    }
}
