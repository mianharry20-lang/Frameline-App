import Foundation
import CoreImage
import CoreML
import Vision

/// Face identity prints for grouping people (SFace model, Apache-2.0, run with Core ML on the Mac),
/// and the grouping itself. Same rules as the Windows app.
final class FaceID: @unchecked Sendable {
    static let shared = FaceID()
    private let model: MLModel?
    private let lock = NSLock()

    private init() {
        var m: MLModel?
        if let url = Bundle.main.url(forResource: "SFace", withExtension: "mlmodelc") {
            let cfg = MLModelConfiguration(); cfg.computeUnits = .cpuAndGPU
            m = try? MLModel(contentsOf: url, configuration: cfg)
        }
        model = m
    }
    var available: Bool { model != nil }

    /// Runs the model on a fixed test pattern (checks the converted model on this Mac).
    func selfCheck() -> Double {
        guard let model else { return 0 }
        let N = 112
        guard let arr = try? MLMultiArray(shape: [1, 3, NSNumber(value: N), NSNumber(value: N)], dataType: .float32) else { return 0 }
        let ptr = arr.dataPointer.bindMemory(to: Float32.self, capacity: 3 * N * N)
        for c in 0..<3 { for y in 0..<N { for x in 0..<N { ptr[c * N * N + y * N + x] = Float32((x * 7 + y * 13 + c * 29) % 256) } } }
        guard let v = run(arr, model) else { return 0 }
        // the same pattern through the original ONNX model (OpenCV Zoo SFace)
        let expected = FaceGroups.decode("KhsaU8YHqQIf48j7ycRWmkPc1xTarvUx1kkXevYY3RTNAhGn4Tz7ItTbKCDCF7wQAKbt90YEFSjRcgARABPsStY12i/q6tABxhIG5H8OFirnEjTs1zpD7Ryb/SwGTkv+yDIpLQ7nQL/vsAAXTyO0O3fjFBsw1/YNGvioKD72QRw=")
        return FaceGroups.cos(v, expected)
    }

    private func run(_ arr: MLMultiArray, _ model: MLModel) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["data": MLFeatureValue(multiArray: arr)]),
              let res = try? model.prediction(from: input),
              let outName = res.featureNames.first, let e = res.featureValue(for: outName)?.multiArrayValue else { return nil }
        var v = [Float](repeating: 0, count: e.count)
        for i in 0..<e.count { v[i] = e[i].floatValue }
        let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
        return n > 0 ? v.map { $0 / n } : nil
    }

    private static let template: [(Double, Double)] = [(38.2946, 51.6963), (73.5318, 51.5014), (56.0252, 71.7366), (41.5493, 92.3655), (70.7299, 92.2041)]

    /// Faces in a picture with their identity prints (boxes 0…1, top-left origin).
    func faces(in cg: CGImage) -> [FaceRef] {
        guard let model else { return [] }
        let long = Double(max(cg.width, cg.height)), k = min(1, 1024 / long)
        let w = max(1, Int(Double(cg.width) * k)), h = max(1, Int(Double(cg.height) * k))
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok, let small = rgbaImage(rgba, w, h) else { return [] }
        let req = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: small).perform([req])
        var out: [FaceRef] = []
        for f in req.results ?? [] {
            let box = VNImageRectForNormalizedRect(f.boundingBox, w, h)          // bottom-left origin
            guard box.width >= 48, let lm = f.landmarks, let le = lm.leftEye, let re = lm.rightEye, let nose = lm.nose, let lips = lm.outerLips else { continue }
            let size = CGSize(width: w, height: h)
            func centre(_ r: VNFaceLandmarkRegion2D) -> (Double, Double) {
                let p = r.pointsInImage(imageSize: size)
                let x = p.map { Double($0.x) }.reduce(0, +) / Double(max(1, p.count)), y = p.map { Double($0.y) }.reduce(0, +) / Double(max(1, p.count))
                return (x, Double(h) - y)                                         // top-left origin
            }
            let eyes = [centre(le), centre(re)].sorted { $0.0 < $1.0 }
            let lp = lips.pointsInImage(imageSize: size).map { (Double($0.x), Double(h) - Double($0.y)) }.sorted { $0.0 < $1.0 }
            guard let ml = lp.first, let mr = lp.last else { continue }
            let pts = [eyes[0], eyes[1], centre(nose), ml, mr]
            guard let v = identity(rgba, w, h, pts, model) else { continue }
            out.append(FaceRef(x: box.minX / Double(w), y: (Double(h) - box.maxY) / Double(h), w: box.width / Double(w), h: box.height / Double(h), print: FaceGroups.encode(v)))
        }
        return out
    }

    private func rgbaImage(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let prov = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Aligns the face to the 112×112 template (similarity transform, least squares) and runs the model.
    private func identity(_ px: [UInt8], _ w: Int, _ h: Int, _ pts: [(Double, Double)], _ model: MLModel) -> [Float]? {
        let T = FaceID.template
        let mx = T.map(\.0).reduce(0, +) / 5, my = T.map(\.1).reduce(0, +) / 5
        let tx = pts.map(\.0).reduce(0, +) / 5, ty = pts.map(\.1).reduce(0, +) / 5
        var na = 0.0, nb = 0.0, den = 0.0
        for i in 0..<5 {
            let sx = T[i].0 - mx, sy = T[i].1 - my, dx = pts[i].0 - tx, dy = pts[i].1 - ty
            na += sx * dx + sy * dy; nb += sx * dy - sy * dx; den += sx * sx + sy * sy
        }
        let a = na / den, b = nb / den
        let N = 112
        guard let arr = try? MLMultiArray(shape: [1, 3, NSNumber(value: N), NSNumber(value: N)], dataType: .float32) else { return nil }
        let ptr = arr.dataPointer.bindMemory(to: Float32.self, capacity: 3 * N * N)
        for v in 0..<N {
            for u in 0..<N {
                let sx = Double(u) + 0.5 - mx, sy = Double(v) + 0.5 - my
                let x = tx + a * sx - b * sy - 0.5, y = ty + b * sx + a * sy - 0.5
                let x0 = Int(floor(x)), y0 = Int(floor(y)), fx = Float(x - floor(x)), fy = Float(y - floor(y))
                var c: [Float] = [0, 0, 0]
                for k in 0..<4 {
                    let xx = x0 + (k & 1), yy = y0 + (k >> 1)
                    guard xx >= 0, yy >= 0, xx < w, yy < h else { continue }
                    let wt = ((k & 1) == 1 ? fx : 1 - fx) * ((k >> 1) == 1 ? fy : 1 - fy)
                    let i = (yy * w + xx) * 4
                    c[0] += Float(px[i]) * wt; c[1] += Float(px[i + 1]) * wt; c[2] += Float(px[i + 2]) * wt
                }
                let o = v * N + u
                ptr[o] = c[0]; ptr[N * N + o] = c[1]; ptr[2 * N * N + o] = c[2]
            }
        }
        return run(arr, model)
    }
}

/// Groups faces into people across the library, keeping the names and corrections the user made.
enum FaceGroups {
    static let same = 0.40

    static func encode(_ v: [Float]) -> String {
        let mx = max(1e-6, v.map(abs).max() ?? 1)
        return Data(v.map { UInt8(bitPattern: Int8(max(-127, min(127, ($0 / mx * 127).rounded())))) }).base64EncodedString()
    }
    static func decode(_ s: String) -> [Float] {
        guard let d = Data(base64Encoded: s) else { return [] }
        let v = d.map { Float(Int8(bitPattern: $0)) }
        let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
        return n > 0 ? v.map { $0 / n } : v
    }
    static func cos(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var s: Float = 0; for i in a.indices { s += a[i] * b[i] }; return Double(s)
    }
    static func mean(_ vs: [[Float]]) -> [Float] {
        guard let f = vs.first(where: { !$0.isEmpty }) else { return [] }
        var s = [Float](repeating: 0, count: f.count)
        for v in vs where v.count == s.count { for i in s.indices { s[i] += v[i] } }
        let n = sqrt(s.reduce(0) { $0 + $1 * $1 })
        return n > 0 ? s.map { $0 / n } : s
    }

    /// Gives every ungrouped face a person (nearest named person, or new people from faces that look alike).
    @MainActor static func group(_ lib: Library) {
        struct Ref { let photo: UUID; let index: Int; let print: [Float] }
        var refs: [Ref] = [], assigned: [String: [[Float]]] = [:]
        for p in lib.photos { for (i, f) in (p.faces ?? []).enumerated() where !f.print.isEmpty {
            let v = decode(f.print)
            if f.person.isEmpty { refs.append(Ref(photo: p.id, index: i, print: v)) }
            else if f.person != "-" { assigned[f.person, default: []].append(v) }
        } }
        guard !refs.isEmpty else { return }
        let centres = assigned.mapValues(mean)
        var result: [UUID: [Int: String]] = [:]
        var clusters: [(members: [Ref], centre: [Float])] = []
        for r in refs {
            if let best = centres.map({ ($0.key, cos(r.print, $0.value)) }).max(by: { $0.1 < $1.1 }), best.1 >= same {
                result[r.photo, default: [:]][r.index] = best.0; continue
            }
            var bi = -1, bc = same
            for (i, c) in clusters.enumerated() { let v = cos(r.print, c.centre); if v >= bc { bc = v; bi = i } }
            if bi < 0 { clusters.append(([r], r.print)) }
            else { clusters[bi].members.append(r); clusters[bi].centre = mean(clusters[bi].members.map(\.print)) }
        }
        var people = lib.people
        var next = people.count + 1
        for c in clusters.sorted(by: { $0.members.count > $1.members.count }) {
            let p = PersonName(name: "Person \(next)"); next += 1
            people.append(p)
            for m in c.members { result[m.photo, default: [:]][m.index] = p.id }
        }
        lib.people = people
        for (pid, map) in result {
            lib.update(pid) { ph in for (i, person) in map where i < (ph.faces?.count ?? 0) { ph.faces?[i].person = person } }
        }
    }

    @MainActor static func photos(of person: String, in lib: Library) -> [Photo] { lib.photos.filter { $0.faces?.contains { $0.person == person } == true } }

    @MainActor static func merge(_ lib: Library, from: String, into: String) {
        guard from != into else { return }
        for p in lib.photos where p.faces?.contains(where: { $0.person == from }) == true {
            lib.update(p.id) { ph in for i in (ph.faces ?? []).indices where ph.faces?[i].person == from { ph.faces?[i].person = into } }
        }
        lib.people.removeAll { $0.id == from }
    }

    @MainActor static func remove(_ lib: Library, photo: UUID, person: String) {
        lib.update(photo) { ph in for i in (ph.faces ?? []).indices where ph.faces?[i].person == person { ph.faces?[i].person = "-" } }
    }
}
