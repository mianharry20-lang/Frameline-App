import Foundation
import CoreGraphics

/// 3×3 projective matrix (row-major).
struct Mat3 {
    var m: [Double]
    static let identity = Mat3(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    init(m: [Double]) { self.m = m }
    init(_ t: CGAffineTransform) {
        m = [Double(t.a), Double(t.c), Double(t.tx), Double(t.b), Double(t.d), Double(t.ty), 0, 0, 1]
    }
    static func * (a: Mat3, b: Mat3) -> Mat3 {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { var s = 0.0; for k in 0..<3 { s += a.m[i * 3 + k] * b.m[k * 3 + j] }; r[i * 3 + j] = s } }
        return Mat3(m: r)
    }
    func apply(_ p: CGPoint) -> CGPoint {
        let x = Double(p.x), y = Double(p.y)
        let w = m[6] * x + m[7] * y + m[8]
        let ww = abs(w) < 1e-12 ? 1e-12 : w
        return CGPoint(x: (m[0] * x + m[1] * y + m[2]) / ww, y: (m[3] * x + m[4] * y + m[5]) / ww)
    }
    var inverse: Mat3 {
        let a = m
        let det = a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6])
        let d = abs(det) < 1e-15 ? 1e-15 : det
        return Mat3(m: [
            (a[4] * a[8] - a[5] * a[7]) / d, (a[2] * a[7] - a[1] * a[8]) / d, (a[1] * a[5] - a[2] * a[4]) / d,
            (a[5] * a[6] - a[3] * a[8]) / d, (a[0] * a[8] - a[2] * a[6]) / d, (a[2] * a[3] - a[0] * a[5]) / d,
            (a[3] * a[7] - a[4] * a[6]) / d, (a[1] * a[6] - a[0] * a[7]) / d, (a[0] * a[4] - a[1] * a[3]) / d,
        ])
    }
    /// Homography mapping 4 source points onto 4 destination points.
    static func homography(from s: [CGPoint], to d: [CGPoint]) -> Mat3 {
        var A = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let x = Double(s[i].x), y = Double(s[i].y), u = Double(d[i].x), v = Double(d[i].y)
            A[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            A[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        // Gaussian elimination with partial pivoting on the 8×8 system
        for c in 0..<8 {
            var p = c
            for r in c..<8 where abs(A[r][c]) > abs(A[p][c]) { p = r }
            A.swapAt(c, p)
            let pv = abs(A[c][c]) < 1e-12 ? 1e-12 : A[c][c]
            for k in c..<9 { A[c][k] /= pv }
            for r in 0..<8 where r != c {
                let f = A[r][c]
                if f != 0 { for k in c..<9 { A[r][k] -= f * A[c][k] } }
            }
        }
        return Mat3(m: [A[0][8], A[1][8], A[2][8], A[3][8], A[4][8], A[5][8], A[6][8], A[7][8], 1])
    }
}

/// All geometric work of a develop setting, for an image of W×H pixels.
/// Core Image coordinates (origin bottom-left) internally; helpers convert to the
/// top-left normalised coordinates the UI and the settings use.
struct Geometry {
    let W: Double, H: Double
    let usePerspective: Bool
    let quad: [CGPoint]            // BL, BR, TR, TL after perspective (CI px)
    let persp: Mat3
    let affine: CGAffineTransform  // straighten / scale / offset / flip, about the centre
    let cropRect: CGRect           // CI px, in the straightened frame
    let forward: Mat3              // source CI px → output CI px (origin at crop corner)

    static func coverScale(_ W: Double, _ H: Double, _ deg: Double) -> Double {
        let a = abs(deg * .pi / 180), c = cos(a), s = sin(a)
        return max((W * c + H * s) / W, (W * s + H * c) / H)
    }

    init(_ s: DevelopSettings, width: Double, height: Double, cropMode: Bool = false) {
        W = width; H = height
        let dv = s.tVertical / 100 * 0.25 * W
        let dh = s.tHorizontal / 100 * 0.25 * H
        usePerspective = dv != 0 || dh != 0
        let src = [CGPoint(x: 0, y: 0), CGPoint(x: W, y: 0), CGPoint(x: W, y: H), CGPoint(x: 0, y: H)]
        quad = [CGPoint(x: 0, y: 0), CGPoint(x: W, y: -dh), CGPoint(x: W + dv, y: H + dh), CGPoint(x: -dv, y: H)]
        persp = usePerspective ? Mat3.homography(from: src, to: quad) : .identity
        let inward = 1 + 2 * max(0, -dv) / W + 2 * max(0, -dh) / H
        let k = Geometry.coverScale(W, H, s.angle) * inward * max(0.5, s.tScale / 100)
        let theta = -s.angle * .pi / 180
        let cx = W / 2, cy = H / 2
        affine = CGAffineTransform(translationX: -cx, y: -cy)
            .concatenating(CGAffineTransform(scaleX: s.flipH ? -k : k, y: k))
            .concatenating(CGAffineTransform(rotationAngle: theta))
            .concatenating(CGAffineTransform(translationX: cx + s.tOffsetX / 100 * W, y: cy + s.tOffsetY / 100 * H))
        let c = cropMode ? CropRect.full : s.crop
        cropRect = CGRect(x: c.x * W, y: (1 - c.y - c.h) * H, width: c.w * W, height: c.h * H)
        forward = Mat3(CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY)) * Mat3(affine) * persp
    }

    var outSize: CGSize { cropRect.size }

    // source top-left normalised → output top-left normalised
    func srcToOut(_ p: CGPoint) -> CGPoint {
        let q = forward.apply(CGPoint(x: p.x * W, y: (1 - p.y) * H))
        return CGPoint(x: q.x / cropRect.width, y: 1 - q.y / cropRect.height)
    }
    func outToSrc(_ p: CGPoint) -> CGPoint {
        let q = forward.inverse.apply(CGPoint(x: p.x * cropRect.width, y: (1 - p.y) * cropRect.height))
        return CGPoint(x: q.x / W, y: 1 - q.y / H)
    }
    /// straightened-frame normalised (crop space) → output normalised
    func frameToOut(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * W - cropRect.minX) / cropRect.width, y: ((p.y * H) - (H - cropRect.maxY)) / cropRect.height)
    }
    func outToFrame(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * cropRect.width + cropRect.minX) / W, y: (p.y * cropRect.height + (H - cropRect.maxY)) / H)
    }
}
