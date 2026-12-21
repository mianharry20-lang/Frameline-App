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
    var detail: [Float] = []        // fine-detail ratio per sample (-1: no texture)
    var audioDB: [Float] = []
    var segments: [CullSegment] = []
    var settingsKey: String = ""
    var speechDetected = false       // people talking (nikah, dua, speeches): the clip is kept whole
    var keptWhole = false
    var engine = 0                   // culling rules the result was made with; older results are analysed again
    var keepSeconds: Double { segments.filter(\.good).reduce(0) { $0 + $1.duration } }
    /// Raise when the culling rules change, so results saved in projects are redone with the new rules.
    static let currentEngine = 5
}

extension CullResult {
    private enum CodingKeys: String, CodingKey {
        case sampleRate, times, luma, sharp, shake, motion, detail, audioDB, segments, settingsKey, speechDetected, keptWhole, engine
    }
    /// Tolerant reading: projects saved by older versions lack newer fields and must still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        sampleRate = try c.decodeIfPresent(Double.self, forKey: .sampleRate) ?? 0
        times = try c.decodeIfPresent([Float].self, forKey: .times) ?? []
        luma = try c.decodeIfPresent([Float].self, forKey: .luma) ?? []
        sharp = try c.decodeIfPresent([Float].self, forKey: .sharp) ?? []
        shake = try c.decodeIfPresent([Float].self, forKey: .shake) ?? []
        motion = try c.decodeIfPresent([Float].self, forKey: .motion) ?? []
        detail = try c.decodeIfPresent([Float].self, forKey: .detail) ?? []
        audioDB = try c.decodeIfPresent([Float].self, forKey: .audioDB) ?? []
        segments = try c.decodeIfPresent([CullSegment].self, forKey: .segments) ?? []
        settingsKey = try c.decodeIfPresent(String.self, forKey: .settingsKey) ?? ""
        speechDetected = try c.decodeIfPresent(Bool.self, forKey: .speechDetected) ?? false
        keptWhole = try c.decodeIfPresent(Bool.self, forKey: .keptWhole) ?? false
        engine = try c.decodeIfPresent(Int.self, forKey: .engine) ?? 0
    }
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
    struct Sample { var t: Double; var luma: Double; var clipped: Double; var sharp: Double; var dx: Double; var dy: Double; var change: Double = 0; var detail: Double = -1 }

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
        // focus is judged on real detail: decode with the short side at up to 960 px (a 320 px picture looks sharp even
        // when the lens missed focus). Motion still uses the small 160-wide grid below.
        let cwid = max(16, m.codedWidth), chgt = max(16, m.codedHeight)
        let scale = min(1, 960 / Double(min(cwid, chgt)))
        let w = max(32, Int((Double(cwid) * scale / 2).rounded()) * 2), h = max(32, Int((Double(chgt) * scale / 2).rounded()) * 2)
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
        // coarse 40-wide grids of the last ~0.33 s: how much the picture changed (catches zooms, fast pans, reframing)
        let cw = gw / 4, chh = gh / 4
        let lag = max(1, Int((fps / Double(step) * 0.33).rounded()))
        var history: [[Double]] = []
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
            var coarse = [Double](repeating: 0, count: cw * chh)
            for y in 0..<(chh * 4) { for x in 0..<(cw * 4) { coarse[(y / 4) * cw + x / 4] += g[y * gw + x] / 16 } }
            let cm = coarse.reduce(0, +) / Double(coarse.count)
            let csd = (coarse.map { ($0 - cm) * ($0 - cm) }.reduce(0, +) / Double(coarse.count)).squareRoot()
            var change = -1.0
            if history.count >= lag {
                let old = history[history.count - lag]
                var d = 0.0
                for i in 0..<coarse.count { d += abs(coarse[i] - old[i]) }
                change = d / Double(coarse.count) / (csd + 0.05)
            }
            history.append(coarse)
            if history.count > lag + 1 { history.removeFirst() }
            // fine detail (every second sample, it costs more): -1 when the frame has no texture to judge
            let detail = samples.count % 2 == 0 ? detailRatio(p, width: bw, height: bh, stride: stride) : -1
            samples.append(Sample(t: t, luma: mean, clipped: Double(clip) / n, sharp: sharp, dx: dx, dy: dy, change: change, detail: detail))
            if samples.count % 30 == 0, m.duration > 0 { progress(min(0.95, t / m.duration)) }
        }
        if reader.status == .failed { throw reader.error ?? NSError(domain: "Filmfang", code: 4) }
        if let firstKnown = samples.first(where: { $0.change >= 0 })?.change {
            for i in samples.indices where samples[i].change < 0 { samples[i].change = firstKnown }
        } else { for i in samples.indices { samples[i].change = 0 } }
        return samples
    }

    /// How much fine detail the picture holds compared with coarse detail, independent of contrast and content:
    /// the 99th percentile of the Laplacian at half resolution divided by the same at quarter resolution
    /// (centre two thirds of the frame). In focus ≈ 0.65–0.95; a lens or motion blur of 1 px drops it to ≈ 0.5.
    /// Measured on the owner's 16 wedding clips (good: 0.60 or more) and on the same clips blurred on purpose.
    static func detailRatio(_ p: UnsafePointer<UInt8>, width bw: Int, height bh: Int, stride: Int) -> Double {
        let x0 = bw / 6, y0 = bh / 6
        let hw = (bw - 2 * x0) / 4 * 2, hh = (bh - 2 * y0) / 4 * 2      // half-resolution size (even)
        guard hw >= 16, hh >= 16 else { return -1 }
        var half = [Double](repeating: 0, count: hw * hh)
        for y in 0..<hh {
            let r0 = (y0 + 2 * y) * stride + x0, r1 = r0 + stride
            for x in 0..<hw {
                let a = r0 + 2 * x, b = r1 + 2 * x
                half[y * hw + x] = (Double(p[a]) + Double(p[a + 1]) + Double(p[b]) + Double(p[b + 1])) / 1020
            }
        }
        let qw = hw / 2, qh = hh / 2
        var quarter = [Double](repeating: 0, count: qw * qh)
        for y in 0..<qh { for x in 0..<qw {
            let i = 2 * y * hw + 2 * x
            quarter[y * qw + x] = (half[i] + half[i + 1] + half[i + hw] + half[i + hw + 1]) / 4
        } }
        func p99(_ g: [Double], _ w: Int, _ h: Int) -> Double {
            var hist = [Int](repeating: 0, count: 2000)
            var cnt = 0
            for y in 1..<(h - 1) { for x in 1..<(w - 1) {
                let i = y * w + x
                let l = abs(4 * g[i] - g[i - 1] - g[i + 1] - g[i - w] - g[i + w])
                hist[min(1999, Int(l * 2000))] += 1; cnt += 1
            } }
            var need = Int(Double(cnt) * 0.01), b = 1999
            while b > 0 { need -= hist[b]; if need <= 0 { break }; b -= 1 }
            return (Double(b) + 0.5) / 2000
        }
        let coarse = p99(quarter, qw, qh)
        guard coarse > 0.012 else { return -1 }        // flat picture (wall, sky, dark): nothing to judge focus on
        return p99(half, hw, hh) / coarse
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
        let win = 250    // 1/32 s at 8 kHz
        var acc = 0.0, cnt = 0, t = 0.0
        var hp = Biquad.highPass(250, rate: 8000), lp = Biquad.lowPass(3500, rate: 8000)   // speech band
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            var len = 0
            var ptr: UnsafeMutablePointer<Int8>? = nil
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { continue }
            let f = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            for i in 0..<(len / 4) {
                let v = lp.process(hp.process(Double(f[i]))); acc += v * v; cnt += 1
                if cnt == win { res.append((t, 10 * log10(max(acc / Double(cnt), 1e-10)))); t += Double(win) / 8000; acc = 0; cnt = 0 }
            }
        }
        return res
    }

    // MARK: deciding

    /// Is somebody talking? Works on the speech-band level every 1/32 s. In speech the level drops >10 dB between
    /// syllables and words many times a second; steady music, wind or crowd noise does not. Tuned on real hall
    /// recordings (distant speaker, echo). Returns (talking, first moment, last moment).
    static func detectSpeech(_ audio: [(Double, Double)], duration: Double = 0) -> (Bool, Double, Double) {
        let n = audio.count
        guard n >= 64 else { return (false, 0, 0) }
        let e = audio.map(\.1)
        let floor = e.sorted()[n / 10]
        var windows = 0, speechWindows = 0
        var first: Double? = nil, last = 0.0
        var i = 0
        while i + 32 <= n {
            let w = e[i..<(i + 32)]
            let mx = w.max() ?? -100
            let dips = Double(w.filter { mx - $0 > 10 }.count) / 32
            windows += 1
            if mx > floor + 10 && dips >= 0.15 && dips <= 0.75 {
                speechWindows += 1
                if first == nil { first = audio[i].0 }
                last = audio[i + 31].0 + 1.0 / 32
            }
            i += 16
        }
        let talk = Double(speechWindows) * 0.5
        let frac = Double(speechWindows) / Double(max(1, windows))
        let dur = max(duration, (audio.last?.0 ?? 0) + 1.0 / 32)
        let speech = frac > 0.4 && talk >= 3 && (talk > 6 || talk >= 0.5 * dur)
        return (speech, first ?? 0, last)
    }

    static func evaluate(samples: [Sample], audio: [(Double, Double)], duration: Double, settings s: CullSettings, keepWhole: Bool? = nil) -> CullResult {
        var res = CullResult()
        res.settingsKey = s.key
        res.engine = CullResult.currentEngine
        // the file's own length wins: parts must never reach past the end of the clip (the padded guess is only for unknown lengths)
        let dur = duration > 0 ? duration : max(samples.last.map { $0.t + 0.05 } ?? 0, audio.last.map { $0.0 + 0.125 } ?? 0)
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
            // trembling hands go back and forth from one sample to the next; a hand that starts, stops or turns a move does not
            let tremble = smooth((0..<n).map { (i: Int) -> Double in
                guard i > 0, i < n - 1 else { return 0 }
                let ex = dxs[i] - (dxs[i - 1] + dxs[i + 1]) / 2, ey = dys[i] - (dys[i - 1] + dys[i + 1]) / 2
                return (ex * ex + ey * ey).squareRoot()
            })
            let speed: [Double] = (0..<n).map { (i: Int) -> Double in let a = sx[i]; let b = sy[i]; return (a * a + b * b).squareRoot() }
            let sharpSorted = samples.map(\.sharp).sorted()
            let p90 = sharpSorted[min(n - 1, Int(Double(n) * 0.9))]
            let sharpS = smooth(samples.map(\.sharp))
            let half2 = max(1, Int(rate * 0.15))
            let changeS: [Double] = (0..<n).map { (i: Int) -> Double in
                let a = max(0, i - half2), b = min(n - 1, i + half2)
                return samples[a...b].map(\.change).reduce(0, +) / Double(b - a + 1)
            }
            let moving = (0..<n).map { max(speed[$0] / 0.045, changeS[$0] / 0.35) / k }      // > 1: the camera (or the whole picture) moves
            // fine detail: fill the frames that were not measured, then smooth over ~0.4 s
            var det = samples.map(\.detail)
            var last = -1.0
            for i in 0..<n { if det[i] >= 0 { last = det[i] } else { det[i] = last } }
            last = -1
            for i in stride(from: n - 1, through: 0, by: -1) { if samples[i].detail >= 0 { last = samples[i].detail } else if det[i] < 0 { det[i] = last } }
            let half3 = max(1, Int(rate * 0.2))
            let detS: [Double] = (0..<n).map { i in
                let v = det[max(0, i - half3)...min(n - 1, i + half3)].filter { $0 >= 0 }
                return v.isEmpty ? -1 : v.reduce(0, +) / Double(v.count)
            }
            let known = detS.filter { $0 >= 0 }.sorted()
            let detP75 = known.isEmpty ? -1 : known[min(known.count - 1, Int(Double(known.count) * 0.75))]
            let blurFloor = s.strictness == .strict ? 0.58 : (s.strictness == .lenient ? 0.48 : 0.54)
            // plain sharpness depends on what is in the frame (a close-up holds less edges than the wide view it opens into),
            // so it only decides where the fine detail could not be measured
            let clear = (0..<n).map { (i: Int) -> Double in detS[i] >= 0 ? (detS[i] >= blurFloor * 0.85 ? 1 : 0) : (p90 > 0 ? sharpS[i] / p90 : 1) }
            let glide = smoothMoves(moving, jitter: jitter, sharp: clear, k: k)
            for i in 0..<n {
                var r = Set<String>()
                let sm = samples[i]
                let dark = sm.luma < 0.07 / k, bright = sm.clipped > 0.45 * k || sm.luma > 0.93
                if s.exposure && dark { r.insert("too dark") }
                if s.exposure && bright { r.insert("too bright") }
                if s.blur && !dark && detS[i] < 0 && p90 > 0 && sharpS[i] < p90 * (0.5 / k) { r.insert("out of focus") }
                // absolute: the whole clip can be soft (missed focus, motion blur); relative: focus hunting inside a clip
                // (0.65× of the clip: a deliberate focus pull to soft flowers drops less than a real miss)
                if s.blur && !dark && detS[i] >= 0 && (detS[i] < blurFloor || (detP75 >= 0.6 && detS[i] < detP75 * (0.65 / k))) { r.insert("out of focus") }
                // checked by eye on 77 wedding clips (CULL-DIAG.md): good handheld moves stay under 0.007, bad swings go above 0.0095;
                // a real tremble (back and forth) shows from 0.0045.
                // The last 0.6 s are judged harder: that is the camera being lowered.
                let shakeLimit = s.headTail && dur - sm.t < 0.6 ? 0.0045 : 0.007
                if s.shake && (jitter[i] > shakeLimit * k || (jitter[i] > 0.0045 * k && tremble[i] > 0.007 * k)) { r.insert("shaky") }
                if moving[i] > 1 && !glide[i] { r.insert("camera moving") }
                bad.append((sm.t, r))
                res.times.append(Float(sm.t)); res.luma.append(Float(sm.luma)); res.sharp.append(Float(p90 > 0 ? sharpS[i] / p90 : 1))
                res.shake.append(Float(jitter[i])); res.motion.append(Float(max(speed[i] / 0.045, changeS[i] / 0.35) * 0.045))
                res.detail.append(Float(detS[i]))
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
        let sp = detectSpeech(audio, duration: dur)
        res.speechDetected = sp.0
        if keepWhole ?? (s.protectSpeech && sp.0) {
            res.keptWhole = true
            var a = 0.0, b = dur
            if s.headTail && keepWhole != true {     // the editor said "whole": then really all of it (a silent dua has no words to protect it)
                var i = 0
                while i < bad.count, bad[i].1.contains("start of recording") { i += 1 }
                if i > 0 { a = min(i < bad.count ? bad[i].0 : dur, sp.0 ? max(0, sp.1 - 0.3) : dur) }
                var j = bad.count - 1
                while j >= 0, bad[j].1.contains("end of recording") { j -= 1 }
                if j < bad.count - 1 { b = max(j >= 0 ? bad[j].0 + 0.1 : 0, sp.0 ? min(dur, sp.2 + 0.5) : 0) }
                if b - a < 1 { a = 0; b = dur }
            }
            // Talking is kept whole, but not footage nobody can use: long shaky / blurred / dark stretches (1.5 s or more)
            // are still cut, and a clip that is unusable most of the time is dropped. Camera moves are fine here.
            // (When the editor chose "keep whole", everything stays.)
            let unusable: Set<String> = ["shaky", "out of focus", "too dark", "too bright"]
            var runs: [(Double, Double, Set<String>)] = []
            if keepWhole != true {
                var i = 0
                while i < bad.count {
                    let r = bad[i].1.intersection(unusable)
                    guard !r.isEmpty, bad[i].0 >= a, bad[i].0 < b else { i += 1; continue }
                    var j = i, why = r
                    // a calm moment under half a second does not split a swing into two harmless blips
                    var next = i + 1
                    while next < bad.count, bad[next].0 < b, bad[next].0 - bad[j].0 < 0.5 {
                        let w = bad[next].1.intersection(unusable)
                        if !w.isEmpty { j = next; why.formUnion(w) }
                        next += 1
                    }
                    let s0 = bad[i].0, s1 = j + 1 < bad.count ? bad[j + 1].0 : b
                    // a fast smeared swing (shaky AND soft) is cut from 0.6 s, one fault alone from 1.5 s
                    // (owner's clips checked on screen: 0.8–0.9 s blurred pans inside speeches were kept)
                    let smeared = why.contains("shaky") && why.contains("out of focus")
                    if s1 - s0 >= (smeared ? 0.6 : 1.5) { runs.append((s0, min(b, s1), why)) }
                    i = j + 1
                }
            }
            let cutTime = runs.reduce(0.0) { $0 + $1.1 - $1.0 }
            let mostlyBad = b - a > 0 && cutTime / (b - a) > 0.7
            var segs: [CullSegment] = []
            if a > 0.05 { segs.append(CullSegment(start: 0, end: a, good: false, reasons: ["start of recording"])) }
            if mostlyBad {
                segs.append(CullSegment(start: a, end: b, good: false, reasons: Array(runs.reduce(Set<String>()) { $0.union($1.2) }).sorted() + ["mostly unusable"]))
            } else {
                var at = a
                for r in runs {
                    if r.0 - at > 0.05 { segs.append(CullSegment(start: at, end: r.0, good: true, reasons: [sp.0 ? "people talking" : "kept whole"], score: 80)) }
                    segs.append(CullSegment(start: r.0, end: r.1, good: false, reasons: Array(r.2).sorted()))
                    at = r.1
                }
                if b - at > 0.05 { segs.append(CullSegment(start: at, end: b, good: true, reasons: [runs.isEmpty ? (sp.0 ? "people talking: kept whole" : "kept whole") : (sp.0 ? "people talking" : "kept whole")], score: 80)) }
            }
            if b < dur - 0.05 { segs.append(CullSegment(start: b, end: dur, good: false, reasons: ["end of recording"])) }
            res.keptWhole = runs.isEmpty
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

    /// Deliberate camera moves (gimbal, slider, walking with the couple) are shots, not junk: they do not
    /// tremble and the picture stays clear. A swing to the next subject is very fast, shaky or smeared.
    /// Good handheld and gimbal moves stay under 0.007 (CULL-DIAG.md), the same limit as "shaky".
    static func smoothMoves(_ moving: [Double], jitter: [Double], sharp: [Double], k: Double) -> [Bool] {
        let n = moving.count
        var ok = [Bool](repeating: false, count: n)
        func steady(_ i: Int) -> Bool { moving[i] <= 2.2 && jitter[i] <= 0.007 * k && sharp[i] >= 0.55 / k }
        var i = 0
        while i < n {
            guard moving[i] > 1, steady(i) else { i += 1; continue }
            var j = i
            while j < n, moving[j] > 1, steady(j) { j += 1 }
            // the whole move must be steady: a calm moment inside a swing is still a swing
            let clean = (i == 0 || moving[i - 1] <= 1) && (j == n || moving[j] <= 1)
            if clean { for x in i..<j { ok[x] = true } }
            i = j
        }
        return ok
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

/// Small IIR filter (RBJ cookbook) for the speech band.
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    static func make(_ f: Double, rate: Double, high: Bool) -> Biquad {
        let w = 2 * Double.pi * f / rate, c = cos(w), al = sin(w) / (2 * 0.7071)
        let a0 = 1 + al
        var q = Biquad()
        if high { q.b0 = (1 + c) / 2 / a0; q.b1 = -(1 + c) / a0; q.b2 = (1 + c) / 2 / a0 }
        else { q.b0 = (1 - c) / 2 / a0; q.b1 = (1 - c) / a0; q.b2 = (1 - c) / 2 / a0 }
        q.a1 = -2 * c / a0; q.a2 = (1 - al) / a0
        return q
    }
    static func highPass(_ f: Double, rate: Double) -> Biquad { make(f, rate: rate, high: true) }
    static func lowPass(_ f: Double, rate: Double) -> Biquad { make(f, rate: rate, high: false) }
    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}
