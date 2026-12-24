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
    var p05: Double = 0, p50: Double = 0, p95: Double = 0   // brightness percentiles 0…1 (scene key: night, low-key, high-key)
    var motion: Double = 1           // direction bias of the detail (camera shake / motion blur makes it high)
    var edgeFaces = 0                // faces cut off by the frame edge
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
    var emotion: Double = 0          // 0…1: smiles, laughter, two faces close together (a kiss, foreheads, a hug)
    var shot = ""                    // framing: "close" (close-up), "medium", "full" (whole people / wide), "detail" (no face)
    var keptFor = ""                 // why a second photo of a similar group is kept: "framing" or "emotion"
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
        p05 = c.v(.p05, 0); p50 = c.v(.p50, 0); p95 = c.v(.p95, 0); motion = c.v(.motion, 1); edgeFaces = c.v(.edgeFaces, 0)
        emotion = c.v(.emotion, 0); shot = c.v(.shot, ""); keptFor = c.v(.keptFor, "")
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
        var hist = [Int](repeating: 0, count: 256)
        for v in gray { sum += Int(v); hist[Int(v)] += 1; if v >= 250 { hi += 1 } else if v <= 4 { lo += 1 } }
        let n = Double(w * h)
        info.brightness = Double(sum) / n / 255
        info.clipped = Double(hi) / n
        info.crushed = Double(lo) / n
        func pct(_ q: Double) -> Double {
            var acc = 0; let target = Int(q * n)
            for i in 0..<256 { acc += hist[i]; if acc >= target { return Double(i) / 255 } }
            return 1
        }
        info.p05 = pct(0.05); info.p50 = pct(0.5); info.p95 = pct(0.95)
        info.sharpness = focus(gray, w, h, CGRect(x: 0, y: 0, width: w, height: h), topShare: 0.1)
        info.motion = motionBias(gray, w, h)

        // faces, eyes, quality, feature print, aesthetics
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        let landmarks = VNDetectFaceLandmarksRequest()
        let quality = VNDetectFaceCaptureQualityRequest()
        let printReq = VNGenerateImageFeaturePrintRequest()
        var requests: [VNRequest] = [landmarks, quality, printReq]
        var aesthetics: VNRequest?
        if #available(macOS 15.0, iOS 18.0, *) {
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
            let m = 0.01
            if b.minX < m || b.minY < m || b.maxX > 1 - m || b.maxY > 1 - m { info.edgeFaces += 1 }
            if let lm = f.landmarks, let l = lm.leftEye, let rr = lm.rightEye {
                let open = [l, rr].map { eyeOpenness($0, face: b, w: w, h: h) }
                // both eyes need to look shut: one squinting eye in a smile should not count
                if open.allSatisfy({ $0 < 0.17 }) { info.eyesClosed += 1 }
            }
        }
        info.subjectSharpness = faceSharp.max() ?? 0
        // emotion: smiles and laughter read from the lips, closeness from two faces near each other
        var feel = 0.0
        for f in faces {
            guard let lm = f.landmarks else { continue }
            let e = expression(lm)
            feel = max(feel, max(e.smile, e.laugh))
            // a laughing face squints: that is not a blink
            if e.laugh > 0.5, info.eyesClosed > 0 { info.eyesClosed -= 1 }
        }
        let big = faces.sorted { $0.boundingBox.height > $1.boundingBox.height }
        if big.count >= 2 {
            let a = big[0].boundingBox, b = big[1].boundingBox
            if min(a.width, b.width) / max(a.width, b.width) > 0.55 {
                let dx = (a.midX - b.midX) * CGFloat(w), dy = (a.midY - b.midY) * CGFloat(h)
                let gap = Double((dx * dx + dy * dy).squareRoot() / (((a.width + b.width) / 2) * CGFloat(w)))
                feel = max(feel, min(1, max(0, (1.7 - gap) / 0.8)) * 0.85)     // faces touching: a kiss, foreheads, a hug
            }
        }
        info.emotion = (feel * 100).rounded() / 100
        info.shot = shotType(faceHeight: Double(big.first?.boundingBox.height ?? 0), faces: big.count)
        let q = (quality.results ?? []).compactMap { $0.faceCaptureQuality }.map(Double.init)
        info.faceQuality = q.isEmpty ? 0 : q.reduce(0, +) / Double(q.count)
        if #available(macOS 15.0, iOS 18.0, *), let a = aesthetics as? VNCalculateImageAestheticsScoresRequest, let o = a.results?.first {
            info.aesthetic = Double(o.overallScore)
        }
        return Raw(info: info, print: printReq.results?.first, date: date)
    }

    /// Framing from the biggest face: a close-up fills the frame with a face, a full shot shows whole people.
    nonisolated static func shotType(faceHeight: Double, faces: Int) -> String {
        guard faces > 0 else { return "detail" }
        return faceHeight > 0.26 ? "close" : (faceHeight > 0.11 ? "medium" : "full")
    }

    /// Smile and laughter from the lip outline (points relative to the face box): a smile widens the mouth and lifts
    /// its corners, laughter also opens it.
    nonisolated static func expression(_ lm: VNFaceLandmarks2D) -> (smile: Double, laugh: Double) {
        guard let outer = lm.outerLips, outer.pointCount >= 6 else { return (0, 0) }
        let p = outer.normalizedPoints
        let xs = p.map { Double($0.x) }, ys = p.map { Double($0.y) }
        let width = (xs.max() ?? 0) - (xs.min() ?? 0)
        let left = p.min { $0.x < $1.x }!, right = p.max { $0.x < $1.x }!
        let mid = ys.reduce(0, +) / Double(ys.count)
        let lift = (Double(left.y + right.y) / 2) - mid          // corners above the middle of the mouth
        var open = 0.0
        if let inner = lm.innerLips, inner.pointCount >= 4 {
            let iy = inner.normalizedPoints.map { Double($0.y) }
            open = (iy.max() ?? 0) - (iy.min() ?? 0)
        }
        let smile = min(1, max(0, (width - 0.36) / 0.14)) * 0.6 + min(1, max(0, lift / 0.04)) * 0.4
        let laugh = min(1, max(0, (open - 0.06) / 0.08)) * min(1, max(0, (width - 0.38) / 0.1))
        return (smile, laugh)
    }

    /// Which more photos of a similar group are worth keeping besides `best`: the best photo of every other framing
    /// (a full shot and a close-up of the same moment are different pictures), and a clearly more emotional one.
    nonisolated static func extraKeepers(_ infos: [CullInfo], pool: [Int], best: Int, rank: (Int) -> Double) -> [(Int, String)] {
        var kept: [(Int, String)] = []
        var framings: Set<String> = [infos[best].shot]
        for i in pool.sorted(by: { rank($0) > rank($1) }) where i != best {
            let f = infos[i]
            if !f.shot.isEmpty, !framings.contains(f.shot), f.score >= 45 { framings.insert(f.shot); kept.append((i, "framing")) }
        }
        let keptIdx = [best] + kept.map { $0.0 }
        let topFeel = keptIdx.map { infos[$0].emotion }.max() ?? 0
        if let e = pool.filter({ !keptIdx.contains($0) }).max(by: { infos[$0].emotion < infos[$1].emotion }),
           infos[e].emotion >= 0.55, infos[e].emotion >= topFeel + 0.25, infos[e].score >= 45 {
            kept.append((e, "emotion"))
        }
        return kept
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

    /// Camera shake and motion blur smear detail in one direction. Over the most detailed tiles,
    /// compares the edge energy in four directions: ~1 = even (sharp or just soft), 2.5+ = smeared one way.
    nonisolated static func motionBias(_ g: [UInt8], _ w: Int, _ h: Int) -> Double {
        let tile = 32
        guard w > tile * 2, h > tile * 2 else { return 1 }
        var tiles: [(e: Double, d: [Double])] = []
        var ty = 1
        while ty + tile < h - 1 {
            var tx = 1
            while tx + tile < w - 1 {
                var d = [0.0, 0.0, 0.0, 0.0]
                for y in stride(from: ty, to: ty + tile, by: 2) {
                    let row = y * w
                    for x in stride(from: tx, to: tx + tile, by: 2) {
                        let c = Double(g[row + x])
                        let a = Double(g[row + x + 1]) - c, b = Double(g[row + x + w]) - c
                        let p = Double(g[row + x + w + 1]) - c, q = Double(g[row + x + w - 1]) - c
                        d[0] += a * a; d[1] += b * b; d[2] += p * p * 0.5; d[3] += q * q * 0.5
                    }
                }
                tiles.append((d.reduce(0, +), d))
                tx += tile
            }
            ty += tile
        }
        guard tiles.count > 8 else { return 1 }
        tiles.sort { $0.e > $1.e }
        var sum = [0.0, 0.0, 0.0, 0.0]
        for t in tiles.prefix(max(6, tiles.count / 5)) { for i in 0..<4 { sum[i] += t.d[i] } }
        let lo = max(1e-6, sum.min()!), hi = sum.max()!
        return hi / lo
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

        // Everyone's eyes shut in a one- or two-person shot is usually a pose (a kiss, foreheads together, the
        // bride looking down), not a blink: it is only a blink when a similar frame of the same moment has them open.
        func pose(_ f: CullInfo) -> Bool { f.faces > 0 && f.faces <= 2 && f.eyesClosed == f.faces }
        for i in infos.indices {
            var f = infos[i]
            // Without a face to look at, a soft background (a couple in profile, hands, rings) must not be measured against
            // the busiest pictures of the shoot (lace, gates, leaves): from `plenty` on, a photo is simply sharp.
            let plenty = 1200.0
            let global = min(1, f.sharpness / (f.faces > 0 ? ref : min(ref, plenty)))
            let subject = f.faces > 0 ? min(1, f.subjectSharpness / (ref * 0.6)) : global
            let sharp = f.faces > 0 ? 0.35 * global + 0.65 * subject : global
            // Exposure is judged for the kind of scene: night and low-key shots are meant to be dark
            // (they still have bright parts), high-key shots are meant to be bright.
            let hasKey = f.p95 > 0
            let lowKey = hasKey && f.p50 < 0.25 && f.p95 > 0.5
            let highKey = hasKey && f.p50 > 0.7 && f.p05 > 0.35
            let target = lowKey ? max(f.brightness, 0.2) : highKey ? min(f.brightness, 0.72) : 0.47
            let expoErr = abs(f.brightness - target) / 0.4
            let expo = max(0, 1 - expoErr * expoErr - f.clipped * (highKey ? 1.5 : 3) - max(0, f.crushed - (lowKey ? 0.2 : 0.05)) * 2)
            // camera shake: detail smeared in one direction
            let shaken = f.motion > [3.2, 2.7, 2.3][max(0, min(2, strictness))] && global < 0.75
            let eyes = pose(f) ? 0.85 : f.faces > 0 ? 1 - Double(f.eyesClosed) / Double(f.faces) : 1
            let face = f.faces > 0 ? f.faceQuality : 0.55
            let aes = f.aesthetic.map { ($0 + 1) / 2 }
            var s = 0.38 * sharp + 0.16 * expo + 0.18 * eyes + 0.12 * face
            s += aes.map { 0.16 * $0 } ?? 0.16 * (0.5 * sharp + 0.5 * expo)
            if shaken { s -= 0.12 }
            s += 0.08 * f.emotion                                              // feelings make a picture
            if f.faces > 0 && f.edgeFaces * 2 >= f.faces { s -= 0.05 }          // main faces cut off by the frame
            if f.eyesClosed > 0 && f.faces >= 3 { s -= 0.06 }                  // someone blinked in a group photo
            f.score = max(0, (s * 100).rounded())
            f.issues = []
            if sharp < blurLimit || f.sharpness < absoluteBlur || (shaken && global < 0.5) { f.issues.append("blur") }
            if shaken { f.issues.append("shake") }
            if f.eyesClosed > 0 && f.eyesClosed * 2 >= f.faces && !pose(f) { f.issues.append("eyes") }
            let dark = hasKey ? (f.p95 < 0.3 && f.clipped < 0.01) : (f.brightness < 0.14 && f.clipped < 0.01)
            if dark { f.issues.append("dark") }
            if (f.brightness > 0.86 && !(highKey && f.clipped < 0.1)) || f.clipped > 0.22 { f.issues.append("bright") }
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
        // a "pose" frame next to a frame of the same moment with eyes open was a blink after all
        for idx in members.values {
            let openTwin = idx.contains { infos[$0].faces > 0 && infos[$0].eyesClosed < infos[$0].faces && !infos[$0].issues.contains("blur") }
            guard openTwin else { continue }
            for i in idx where pose(infos[i]) && !infos[i].issues.contains("eyes") {
                infos[i].issues.append("eyes"); infos[i].score = min(infos[i].score, 40)
            }
        }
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
            // Within a burst the frames look alike, so pick by what differs: the sharpest subject counts extra.
            let subj = pool.map { infos[$0].faces > 0 ? infos[$0].subjectSharpness : infos[$0].sharpness }
            let top = max(1e-6, subj.max() ?? 1)
            func rank(_ i: Int) -> Double {
                let f = infos[i]
                let sh = (f.faces > 0 ? f.subjectSharpness : f.sharpness) / top
                let open = f.faces > 0 ? 1 - Double(f.eyesClosed) / Double(f.faces) : 1
                return f.score + 18 * sh + 10 * open - (f.issues.contains("shake") ? 10 : 0)
            }
            let best = pool.max { rank($0) < rank($1) }!
            // also keep a different framing (full shot / close-up) and a clearly more emotional moment
            let extra = clean.isEmpty ? [] : extraKeepers(infos, pool: pool, best: best, rank: rank)
            let extraIdx = Dictionary(extra.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
            for i in idx {
                infos[i].group = label; infos[i].groupSize = idx.count
                let picked = i == best || extraIdx[i] != nil
                infos[i].best = picked
                infos[i].keptFor = extraIdx[i] ?? ""
                infos[i].keeper = picked && clean.contains(i)
                if !picked { infos[i].issues.append("dupe") }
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
