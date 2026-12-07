import Foundation
import Vision
import ImageIO
import CoreGraphics

/// What the on-device culler found out about one photo. Stored in the catalog with the photo.
struct CullInfo: Codable, Hashable {
    var sharpness: Double = 0        // raw focus measure of the sharpest region (Laplacian variance)
    var subjectSharpness: Double = 0 // same, measured on the faces (0 when there are none)
    var brightness: Double = 0       // mean luminance 0…1
    var clipped: Double = 0          // share of blown-out pixels
    var crushed: Double = 0          // share of pure-black pixels
    var faces = 0
    var eyesClosed = 0
    var faceQuality: Double = 0      // Vision face capture quality 0…1 (average)
    var aesthetic: Double? = nil     // Vision aesthetics −1…1 (macOS 15 and later)
    var score: Double = 0            // 0…100, higher is better
    var group = 0                    // similar-shot group (0 = no similar shots)
    var groupSize = 1
    var best = false                 // the best shot of its group
    var keeper = false               // a photo the culler would keep
    var issues: [String] = []        // blur, eyes, dark, bright, dupe
}

extension CullInfo {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        sharpness = c.v(.sharpness, 0); subjectSharpness = c.v(.subjectSharpness, 0); brightness = c.v(.brightness, 0)
        clipped = c.v(.clipped, 0); crushed = c.v(.crushed, 0); faces = c.v(.faces, 0); eyesClosed = c.v(.eyesClosed, 0)
        faceQuality = c.v(.faceQuality, 0); aesthetic = c.v(.aesthetic, nil as Double?); score = c.v(.score, 0)
        group = c.v(.group, 0); groupSize = c.v(.groupSize, 1); best = c.v(.best, false); keeper = c.v(.keeper, false)
        issues = c.v(.issues, [])
    }
}

struct CullOptions: Equatable {
    var pickBest = true
    var pickGoodSingles = true
    var rejectBlur = true
    var rejectEyes = true
    var rejectDupes = true
    var rejectExposure = false
    var starsFromScore = false
    var keepManual = true
    var strictness = 1               // 0 relaxed, 1 normal, 2 strict
}

/// On-device AI culling: focus, closed eyes, exposure, face quality, aesthetics and similar-shot grouping.
/// Everything runs on this Mac with Apple's Vision framework, so it is free, private and has no limits.
enum Culler {
    struct Raw {
        var info: CullInfo
        var print: VNFeaturePrintObservation?
        var date: Date
    }

    /// Loads a ≈1024 px oriented preview (embedded JPEG for RAW files when it is big enough).
    nonisolated static func preview(_ url: URL, long: Int = 1024) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        func make(_ always: Bool) -> CGImage? {
            let o: [CFString: Any] = [always ? kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                                      kCGImageSourceThumbnailMaxPixelSize: long,
                                      kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary)
        }
        if let cg = make(false), max(cg.width, cg.height) >= long * 3 / 4 { return cg }
        return make(true)
    }

    nonisolated static func analyze(url: URL, date: Date) -> Raw? {
        guard let cg = preview(url) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 16, h > 16 else { return nil }
        var gray = [UInt8](repeating: 0, count: w * h)
        let ok = gray.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var info = CullInfo()

        // exposure
        var sum = 0, hi = 0, lo = 0
        for v in gray { sum += Int(v); if v >= 250 { hi += 1 } else if v <= 4 { lo += 1 } }
        let n = Double(w * h)
        info.brightness = Double(sum) / n / 255
        info.clipped = Double(hi) / n
        info.crushed = Double(lo) / n
        info.sharpness = focus(gray, w, h, CGRect(x: 0, y: 0, width: w, height: h), topShare: 0.1)

        // faces, eyes, quality, feature print, aesthetics
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        let landmarks = VNDetectFaceLandmarksRequest()
        let quality = VNDetectFaceCaptureQualityRequest()
        let printReq = VNGenerateImageFeaturePrintRequest()
        var requests: [VNRequest] = [landmarks, quality, printReq]
        var aesthetics: VNRequest?
        if #available(macOS 15.0, *) {
            let a = VNCalculateImageAestheticsScoresRequest()
            aesthetics = a; requests.append(a)
        }
        try? handler.perform(requests)

        let faces = (landmarks.results ?? []).filter { $0.boundingBox.width * CGFloat(w) >= 48 }
        info.faces = faces.count
        var faceSharp: [Double] = []
        for f in faces {
            let b = f.boundingBox
            let r = CGRect(x: b.minX * CGFloat(w), y: (1 - b.maxY) * CGFloat(h), width: b.width * CGFloat(w), height: b.height * CGFloat(h))
            faceSharp.append(focus(gray, w, h, r, topShare: 0.3))
            if let lm = f.landmarks, let l = lm.leftEye, let rr = lm.rightEye {
                let open = [l, rr].map { eyeOpenness($0, face: b, w: w, h: h) }
                // both eyes need to look shut: one squinting eye in a smile should not count
                if open.allSatisfy({ $0 < 0.17 }) { info.eyesClosed += 1 }
            }
        }
        info.subjectSharpness = faceSharp.max() ?? 0
        let q = (quality.results ?? []).compactMap { $0.faceCaptureQuality }.map(Double.init)
        info.faceQuality = q.isEmpty ? 0 : q.reduce(0, +) / Double(q.count)
        if #available(macOS 15.0, *), let a = aesthetics as? VNCalculateImageAestheticsScoresRequest, let o = a.results?.first {
            info.aesthetic = Double(o.overallScore)
        }
        return Raw(info: info, print: printReq.results?.first, date: date)
    }

    /// Height-to-width ratio of an eye outline, in image pixels.
    nonisolated static func eyeOpenness(_ eye: VNFaceLandmarkRegion2D, face b: CGRect, w: Int, h: Int) -> Double {
        let pts = eye.normalizedPoints
        guard pts.count >= 4 else { return 1 }
        let xs = pts.map { Double($0.x) * Double(b.width) * Double(w) }
        let ys = pts.map { Double($0.y) * Double(b.height) * Double(h) }
        let dx = (xs.max()! - xs.min()!), dy = (ys.max()! - ys.min()!)
        return dx > 0.5 ? dy / dx : 1
    }

    /// Focus measure: Laplacian variance per 32 px tile, averaged over the sharpest tiles.
    /// Looking at the sharpest region (not the whole frame) keeps shallow depth-of-field portraits from looking blurry.
    nonisolated static func focus(_ g: [UInt8], _ w: Int, _ h: Int, _ rect: CGRect, topShare: Double) -> Double {
        let x0 = max(1, Int(rect.minX)), x1 = min(w - 1, Int(rect.maxX))
        let y0 = max(1, Int(rect.minY)), y1 = min(h - 1, Int(rect.maxY))
        guard x1 - x0 > 8, y1 - y0 > 8 else { return 0 }
        let tile = max(8, min(32, min(x1 - x0, y1 - y0) / 4))
        var vars: [Double] = []
        var ty = y0
        while ty < y1 {
            var tx = x0
            let ey = min(y1, ty + tile)
            while tx < x1 {
                let ex = min(x1, tx + tile)
                var s = 0.0, s2 = 0.0, c = 0.0
                for y in ty..<ey {
                    let row = y * w
                    for x in tx..<ex {
                        let l = 4 * Double(g[row + x]) - Double(g[row + x - 1]) - Double(g[row + x + 1]) - Double(g[row + x - w]) - Double(g[row + x + w])
                        s += l; s2 += l * l; c += 1
                    }
                }
                if c > 16 { vars.append(s2 / c - (s / c) * (s / c)) }
                tx += tile
            }
            ty += tile
        }
        guard !vars.isEmpty else { return 0 }
        vars.sort(by: >)
        let k = max(1, Int(Double(vars.count) * topShare))
        return vars.prefix(k).reduce(0, +) / Double(k)
    }

    nonisolated static func distance(_ a: VNFeaturePrintObservation?, _ b: VNFeaturePrintObservation?) -> Double {
        guard let a, let b else { return .infinity }
        var d: Float = 0
        do { try a.computeDistance(&d, to: b) } catch { return .infinity }
        return Double(d)
    }

    /// Scores, groups and labels a batch of analysed photos. `raws` keeps the input order.
    nonisolated static func finish(_ raws: [Raw], strictness: Int) -> [CullInfo] {
        var infos = raws.map(\.info)
        guard !infos.isEmpty else { return [] }
        // focus is judged against this shoot: the 80th percentile of the batch is "properly sharp"
        let sharpSorted = infos.map(\.sharpness).sorted()
        let ref = max(sharpSorted[min(sharpSorted.count - 1, Int(Double(sharpSorted.count) * 0.8))], 120)
        let blurLimit = [0.18, 0.28, 0.4][max(0, min(2, strictness))]
        let absoluteBlur = [12.0, 20.0, 35.0][max(0, min(2, strictness))]

        for i in infos.indices {
            var f = infos[i]
            let global = min(1, f.sharpness / ref)
            let subject = f.faces > 0 ? min(1, f.subjectSharpness / (ref * 0.6)) : global
            let sharp = f.faces > 0 ? 0.35 * global + 0.65 * subject : global
            let expoErr = abs(f.brightness - 0.47) / 0.4
            let expo = max(0, 1 - expoErr * expoErr - f.clipped * 3 - max(0, f.crushed - 0.05) * 2)
            let eyes = f.faces > 0 ? 1 - Double(f.eyesClosed) / Double(f.faces) : 1
            let face = f.faces > 0 ? f.faceQuality : 0.55
            let aes = f.aesthetic.map { ($0 + 1) / 2 }
            var s = 0.38 * sharp + 0.16 * expo + 0.18 * eyes + 0.12 * face
            s += aes.map { 0.16 * $0 } ?? 0.16 * (0.5 * sharp + 0.5 * expo)
            f.score = (s * 100).rounded()
            f.issues = []
            if sharp < blurLimit || f.sharpness < absoluteBlur { f.issues.append("blur") }
            if f.eyesClosed > 0 && f.eyesClosed * 2 >= f.faces { f.issues.append("eyes") }
            if f.brightness < 0.14 && f.clipped < 0.01 { f.issues.append("dark") }
            if f.brightness > 0.86 || f.clipped > 0.22 { f.issues.append("bright") }
            if f.issues.contains("blur") { f.score = min(f.score, 35) }
            if f.issues.contains("eyes") { f.score = min(f.score, 40) }
            infos[i] = f
        }

        // similar shots: neighbours in capture order that look alike
        let threshold = [0.25, 0.3, 0.38][max(0, min(2, strictness))]   // feature-print distance; strict groups more, so rejects more
        let order = raws.indices.sorted { raws[$0].date < raws[$1].date }
        var groupOf = [Int](repeating: 0, count: raws.count)
        var next = 0
        for (k, i) in order.enumerated() {
            // compare with the last few shots: bursts are often interleaved with other frames
            var bestMatch: (dist: Double, group: Int)? = nil
            for back in stride(from: k - 1, through: max(0, k - 6), by: -1) {
                let p = order[back]
                let dt = raws[i].date.timeIntervalSince(raws[p].date)
                if dt > 90 { break }
                let d = distance(raws[p].print, raws[i].print)
                let limit = dt <= 3 ? threshold * 1.25 : threshold
                if d < limit && d < (bestMatch?.dist ?? .infinity) { bestMatch = (d, groupOf[p]) }
            }
            if let m = bestMatch { groupOf[i] = m.group } else { next += 1; groupOf[i] = next }
        }
        let members = Dictionary(grouping: raws.indices, by: { groupOf[$0] })
        var label = 0
        for g in members.keys.sorted() {
            let idx = members[g]!
            if idx.count == 1 {
                let i = idx[0]
                infos[i].group = 0; infos[i].groupSize = 1
                infos[i].best = false
                infos[i].keeper = infos[i].issues.isEmpty
                continue
            }
            label += 1
            let clean = idx.filter { !infos[$0].issues.contains("blur") && !infos[$0].issues.contains("eyes") }
            let pool = clean.isEmpty ? idx : clean
            let best = pool.max { infos[$0].score < infos[$1].score }!
            for i in idx {
                infos[i].group = label; infos[i].groupSize = idx.count
                infos[i].best = i == best
                infos[i].keeper = i == best && (clean.contains(i))
                if i != best { infos[i].issues.append("dupe") }
            }
        }
        return infos
    }

    /// Flag/rating change the options ask for. nil = leave as is.
    nonisolated static func decision(_ f: CullInfo, _ o: CullOptions) -> (flag: Int?, stars: Int?) {
        var flag: Int? = nil
        let bad = (o.rejectBlur && f.issues.contains("blur")) || (o.rejectEyes && f.issues.contains("eyes"))
            || (o.rejectExposure && (f.issues.contains("dark") || f.issues.contains("bright")))
        if bad { flag = -1 }
        else if f.group > 0 && !f.best && o.rejectDupes { flag = -1 }
        else if f.group > 0 && f.best && o.pickBest { flag = 1 }
        else if f.group == 0 && f.keeper && o.pickGoodSingles { flag = 1 }
        let stars: Int? = o.starsFromScore ? (f.score >= 85 ? 5 : f.score >= 72 ? 4 : f.score >= 58 ? 3 : f.score >= 42 ? 2 : 1) : nil
        return (flag, stars)
    }
}

/// Shared cancel switch for a running cull.
final class CullJob: @unchecked Sendable {
    private let lock = NSLock()
    private var stop = false
    private(set) var done = 0
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stop }
    func cancel() { lock.lock(); stop = true; lock.unlock() }
    func tick() -> Int { lock.lock(); done += 1; let d = done; lock.unlock(); return d }
}

final class CullResults: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int: Culler.Raw] = [:]
    func set(_ i: Int, _ r: Culler.Raw) { lock.lock(); items[i] = r; lock.unlock() }
    var all: [Int: Culler.Raw] { lock.lock(); defer { lock.unlock() }; return items }
}
