import Foundation
import AVFoundation
import CoreVideo

struct CullSegment: Codable, Hashable {
    var start: Double
    var end: Double
    var good: Bool
    var reasons: [String] = []
    var score: Double = 0
    var duration: Double { end - start }
}

struct CullResult: Codable, Hashable {
    var sampleRate: Double = 0
    var times: [Float] = []
    var luma: [Float] = []
    var sharp: [Float] = []
    var shake: [Float] = []
    var motion: [Float] = []
    var audioDB: [Float] = []
    var segments: [CullSegment] = []
    var settingsKey: String = ""
    var speechDetected = false       // people talking (nikah, dua, speeches): the clip is kept whole
    var keptWhole = false
    var keepSeconds: Double { segments.filter(\.good).reduce(0) { $0 + $1.duration } }
}

struct CullSettings: Codable, Hashable {
    enum Strictness: String, Codable, CaseIterable { case lenient, normal, strict }
    var strictness: Strictness = .normal
    var shake = true
    var blur = true
    var exposure = true
    var headTail = true
    var protectSpeech = true      // never cut inside clips where people are talking
    var minKeep: Double = 1.0
    var key: String { "\(strictness.rawValue)-\(shake)-\(blur)-\(exposure)-\(headTail)-\(protectSpeech)-\(minKeep)" }
}

/// Watches every clip and finds the usable parts: drops shaky, out-of-focus, too dark/bright parts,
/// the junk at the start/end of a recording and camera moves between shots; clips where people talk are kept whole.
enum VideoCull {
    struct Sample { var t: Double; var luma: Double; var clipped: Double; var sharp: Double; var dx: Double; var dy: Double }

    static func analyze(_ m: Media, settings: CullSettings, keepWhole: Bool? = nil, progress: @escaping (Double) -> Void = { _ in }) async throws -> CullResult {
        let asset = AssetCache.shared.asset(m.path)
        var res = CullResult()
        var samples: [Sample] = []
        if m.hasVideo, let vt = await AssetCache.shared.videoTrack(m.path) {
            samples = try readVideo(asset, vt, media: m, progress: progress)
        }
        var audio: [(Double, Double)] = []
        if m.hasAudio, let at = await AssetCache.shared.audioTrack(m.path) { audio = (try? readAudio(asset, at)) ?? [] }
        res = evaluate(samples: samples, audio: audio, duration: m.duration, settings: settings, keepWhole: keepWhole)
        progress(1)
        return res
    }

    // MARK: reading

    private static func readVideo(_ asset: AVAsset, _ track: AVAssetTrack, media m: Media, progress: (Double) -> Void) throws -> [Sample] {
        let reader = try AVAssetReader(asset: asset)
        let aspect = Double(max(1, m.codedHeight)) / Double(max(1, m.codedWidth))
        let w = 320, h = max(32, Int((320 * aspect).rounded()) / 2 * 2)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw NSError(domain: "Filmfang", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot read \(m.name)"]) }
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? NSError(domain: "Filmfang", code: 3) }
        let fps = max(1, m.fps)
        let step = max(1, Int((fps / 15).rounded()))       // ~15 samples a second
        let toDisplay = ColorEngine.inputTransform(m.input, convert: true, exposure: 0)
        var lumaMap = [Double](repeating: 0, count: 256)
        for i in 0..<256 { let v = Double(i) / 255; lumaMap[i] = toDisplay((v, v, v)).1 }
        var samples: [Sample] = []
        var prevCols: [Double] = [], prevRows: [Double] = []
        var frame = 0
        let gw = 160, gh = max(16, Int(160 * aspect))
        while let sb = out.copyNextSampleBuffer() {
            defer { frame += 1 }
            if frame % step != 0 { continue }
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { continue }
            let bw = CVPixelBufferGetWidthOfPlane(pb, 0), bh = CVPixelBufferGetHeightOfPlane(pb, 0), stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let p = base.assumingMemoryBound(to: UInt8.self)
            // grey grid (gw × gh), sampled from whatever size the decoder gave us
            var g = [Double](repeating: 0, count: gw * gh)
            var sum = 0.0, clip = 0
            for y in 0..<gh {
                let sy = min(bh - 1, y * bh / gh)
                for x in 0..<gw {
                    let sx = min(bw - 1, x * bw / gw)
                    let v = p[sy * stride + sx]
                    let d = lumaMap[Int(v)]
                    g[y * gw + x] = d
                    sum += d
                    if d > 0.97 { clip += 1 }
                }
            }
            let n = Double(gw * gh)
            // sharpness: mean |Laplacian| on the grid, relative to local contrast
            var lap = 0.0, mean = sum / n, varSum = 0.0
            for y in 1..<(gh - 1) {
                for x in 1..<(gw - 1) {
                    let i = y * gw + x
                    let l = 4 * g[i] - g[i - 1] - g[i + 1] - g[i - gw] - g[i + gw]
                    lap += abs(l)
                    varSum += (g[i] - mean) * (g[i] - mean)
                }
            }
            let inner = Double((gw - 2) * (gh - 2))
            let sd = (varSum / inner).squareRoot()
            let sharp = (lap / inner) / (sd + 0.03)
            // global motion from row/column profiles
            var cols = [Double](repeating: 0, count: gw), rows = [Double](repeating: 0, count: gh)
            for y in 0..<gh { for x in 0..<gw { let v = g[y * gw + x]; cols[x] += v; rows[y] += v } }
            for x in 0..<gw { cols[x] /= Double(gh) }
            for y in 0..<gh { rows[y] /= Double(gw) }
            var dx = 0.0, dy = 0.0
            if !prevCols.isEmpty {
                dx = Double(bestShift(prevCols, cols, range: 14)) / Double(gw)
                dy = Double(bestShift(prevRows, rows, range: 10)) / Double(gh)
            }
            prevCols = cols; prevRows = rows
            samples.append(Sample(t: t, luma: mean, clipped: Double(clip) / n, sharp: sharp, dx: dx, dy: dy))
            if samples.count % 30 == 0, m.duration > 0 { progress(min(0.95, t / m.duration)) }
        }
        if reader.status == .failed { throw reader.error ?? NSError(domain: "Filmfang", code: 4) }
        return samples
    }

    /// Shift (in grid cells) that best lines up two 1-D brightness profiles; sub-cell by parabola fit.
    static func bestShift(_ a: [Double], _ b: [Double], range: Int) -> Double {
        let n = a.count
        var best = 0, bestErr = Double.infinity
        var errs: [Int: Double] = [:]
        for s in -range...range {
            var e = 0.0, c = 0
            for i in max(0, -s)..<min(n, n - s) { let d = a[i + s] - b[i]; e += d * d; c += 1 }
            guard c > n / 2 else { continue }
            e /= Double(c)
            errs[s] = e
            if e < bestErr { bestErr = e; best = s }
        }
        if let l = errs[best - 1], let r = errs[best + 1] {
            let den = l - 2 * bestErr + r
            if den > 1e-12 { return Double(best) + 0.5 * (l - r) / den }
        }
        return Double(best)
    }

    private static func readAudio(_ asset: AVAsset, _ track: AVAssetTrack) throws -> [(Double, Double)] {
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 8000])
        guard reader.canAdd(out) else { return [] }
        reader.add(out)
        guard reader.startReading() else { return [] }
        var res: [(Double, Double)] = []
        let win = 1000   // 1/8 s at 8 kHz
        var acc = 0.0, cnt = 0, t = 0.0
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            var len = 0
            var ptr: UnsafeMutablePointer<Int8>? = nil
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { continue }
            let f = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            for i in 0..<(len / 4) {
                let v = Double(f[i]); acc += v * v; cnt += 1
                if cnt == win { res.append((t, 10 * log10(max(acc / Double(cnt), 1e-10)))); t += Double(win) / 8000; acc = 0; cnt = 0 }
            }
        }
        return res
    }

    // MARK: deciding

    /// Is somebody talking? Speech is loud often and its level jumps with every syllable/pause
    /// (steady music or crowd noise does not). Returns the first/last moment of talking.
    static func detectSpeech(_ audio: [(Double, Double)]) -> (Bool, Double, Double) {
        guard audio.count >= 48 else { return (false, 0, 0) }
        let active = audio.filter { $0.1 > -40 }
        let activeFrac = Double(active.count) / Double(audio.count)
        var stds: [Double] = []
        var i = 0
        while i + 8 <= audio.count {
            let blk = audio[i..<(i + 8)].map { max(-70, $0.1) }
            let mean = blk.reduce(0, +) / 8
            if mean > -42 { stds.append((blk.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / 8).squareRoot()) }
            i += 8
        }
        guard !stds.isEmpty else { return (false, 0, 0) }
        let med = stds.sorted()[stds.count / 2]
        let talkTime = Double(active.count) * 0.125
        let speech = activeFrac > 0.35 && med > 4.0 && talkTime > 6
        return (speech, active.first?.0 ?? 0, (active.last?.0 ?? 0) + 0.125)
    }

    static func evaluate(samples: [Sample], audio: [(Double, Double)], duration: Double, settings s: CullSettings, keepWhole: Bool? = nil) -> CullResult {
        var res = CullResult()
        res.settingsKey = s.key
        let dur = max(duration, samples.last.map { $0.t + 0.05 } ?? 0, audio.last.map { $0.0 + 0.125 } ?? 0)
        guard dur > 0 else { return res }
        let k: Double = s.strictness == .strict ? 0.75 : (s.strictness == .lenient ? 1.5 : 1.0)
        res.audioDB = audio.map { Float($0.1) }

        var bad: [(Double, Set<String>)] = []
        if !samples.isEmpty {
            let n = samples.count
            res.sampleRate = Double(n) / max(0.001, (samples.last!.t - samples.first!.t))
            // smoothed camera path vs. actual → jitter (shake); smooth part → pans
            let rate = max(1, res.sampleRate)
            let half = max(1, Int(rate * 0.35))
            func smooth(_ v: [Double]) -> [Double] {
                (0..<n).map { i in let a = max(0, i - half), b = min(n - 1, i + half); return v[a...b].reduce(0, +) / Double(b - a + 1) }
            }
            let dxs = samples.map(\.dx), dys = samples.map(\.dy)
            let sx = smooth(dxs), sy = smooth(dys)
            let jitterRaw: [Double] = (0..<n).map { (i: Int) -> Double in let ex = dxs[i] - sx[i]; let ey = dys[i] - sy[i]; return (ex * ex + ey * ey).squareRoot() }
            let jitter = smooth(jitterRaw)
            let speed: [Double] = (0..<n).map { (i: Int) -> Double in let a = sx[i]; let b = sy[i]; return (a * a + b * b).squareRoot() }
            let sharpSorted = samples.map(\.sharp).sorted()
            let p90 = sharpSorted[min(n - 1, Int(Double(n) * 0.9))]
            let sharpS = smooth(samples.map(\.sharp))
            for i in 0..<n {
                var r = Set<String>()
                let sm = samples[i]
                let dark = sm.luma < 0.07 / k, bright = sm.clipped > 0.45 * k || sm.luma > 0.93
                if s.exposure && dark { r.insert("too dark") }
                if s.exposure && bright { r.insert("too bright") }
                if s.blur && !dark && p90 > 0 && sharpS[i] < p90 * (0.5 / k) { r.insert("out of focus") }
                if s.shake && jitter[i] > 0.011 * k { r.insert("shaky") }
                if speed[i] > 0.045 * k { r.insert("camera moving") }
                bad.append((sm.t, r))
                res.times.append(Float(sm.t)); res.luma.append(Float(sm.luma)); res.sharp.append(Float(p90 > 0 ? sharpS[i] / p90 : 1))
                res.shake.append(Float(jitter[i])); res.motion.append(Float(speed[i]))
            }
            if s.headTail {
                let limit = min(3.0, dur * 0.3)
                var i = 0
                while i < n, bad[i].0 < limit, !bad[i].1.isEmpty { bad[i].1.insert("start of recording"); i += 1 }
                var j = n - 1
                while j >= 0, dur - bad[j].0 < limit, !bad[j].1.isEmpty { bad[j].1.insert("end of recording"); j -= 1 }
            }
        }
        // people talking: keep the whole clip (only junk before the first / after the last word is trimmed)
        let sp = detectSpeech(audio)
        res.speechDetected = sp.0
        if keepWhole ?? (s.protectSpeech && sp.0) {
            res.keptWhole = true
            var a = 0.0, b = dur
            if s.headTail {
                var i = 0
                while i < bad.count, bad[i].1.contains("start of recording") { i += 1 }
                if i > 0 { a = min(i < bad.count ? bad[i].0 : dur, sp.0 ? max(0, sp.1 - 0.3) : dur) }
                var j = bad.count - 1
                while j >= 0, bad[j].1.contains("end of recording") { j -= 1 }
                if j < bad.count - 1 { b = max(j >= 0 ? bad[j].0 + 0.1 : 0, sp.0 ? min(dur, sp.2 + 0.5) : 0) }
                if b - a < 1 { a = 0; b = dur }
            }
            var segs: [CullSegment] = []
            if a > 0.05 { segs.append(CullSegment(start: 0, end: a, good: false, reasons: ["start of recording"])) }
            segs.append(CullSegment(start: a, end: b, good: true, reasons: [sp.0 ? "people talking: kept whole" : "kept whole"], score: 80))
            if b < dur - 0.05 { segs.append(CullSegment(start: b, end: dur, good: false, reasons: ["end of recording"])) }
            res.segments = segs
            return res
        }
        res.segments = segments(bad, duration: dur, minKeep: s.minKeep, minBad: 0.35)
        // score = how sharp and steady the kept part is
        for (i, seg) in res.segments.enumerated() where seg.good && !res.times.isEmpty {
            let idx = res.times.indices.filter { Double(res.times[$0]) >= seg.start && Double(res.times[$0]) < seg.end }
            if idx.isEmpty { continue }
            let sh = idx.map { Double(res.sharp[$0]) }.reduce(0, +) / Double(idx.count)
            let jt = idx.map { Double(res.shake[$0]) }.reduce(0, +) / Double(idx.count)
            res.segments[i].score = max(0, min(100, sh * 70 + (1 - min(1, jt / 0.02)) * 30))
        }
        return res
    }

    /// Joins per-sample verdicts into good/bad parts: tiny bad blips are ignored, too-short good parts dropped.
    static func segments(_ verdicts: [(Double, Set<String>)], duration: Double, minKeep: Double, minBad: Double) -> [CullSegment] {
        guard !verdicts.isEmpty else { return [CullSegment(start: 0, end: duration, good: true)] }
        var segs: [CullSegment] = []
        for (i, v) in verdicts.enumerated() {
            let t0 = i == 0 ? 0 : (verdicts[i - 1].0 + v.0) / 2
            let t1 = i == verdicts.count - 1 ? duration : (v.0 + verdicts[i + 1].0) / 2
            let good = v.1.isEmpty
            if var last = segs.last, last.good == good {
                last.end = t1
                if !good { last.reasons = Array(Set(last.reasons).union(v.1)).sorted() }
                segs[segs.count - 1] = last
            } else {
                segs.append(CullSegment(start: t0, end: t1, good: good, reasons: v.1.sorted()))
            }
        }
        func merge(_ s: [CullSegment]) -> [CullSegment] {
            var out: [CullSegment] = []
            for x in s {
                if var l = out.last, l.good == x.good { l.end = x.end; l.reasons = Array(Set(l.reasons).union(x.reasons)).sorted(); out[out.count - 1] = l } else { out.append(x) }
            }
            return out
        }
        // short bad blips inside good footage → good (except head/tail junk)
        segs = merge(segs.enumerated().map { i, x in
            var y = x
            let edge = i == 0 || i == segs.count - 1
            if !x.good && x.duration < minBad && !edge { y.good = true; y.reasons = [] }
            return y
        })
        // good parts too short to use → bad
        segs = merge(segs.map { x in var y = x; if x.good && x.duration < minKeep { y.good = false; y.reasons = ["too short"] }; return y })
        return segs
    }
}
