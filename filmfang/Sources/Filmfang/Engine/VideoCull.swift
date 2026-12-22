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
    var edited = false               // the editor changed Keep/Drop by hand
    var frames = 0                   // frames checked (every frame of the clip)
    var engine = 0                   // culling rules the result was made with; older results are analysed again
    var keepSeconds: Double { segments.filter(\.good).reduce(0) { $0 + $1.duration } }
    /// Raise when the culling rules change, so results saved in projects are redone with the new rules.
    static let currentEngine = 8
}

extension CullResult {
    private enum CodingKeys: String, CodingKey {
        case sampleRate, times, luma, sharp, shake, motion, detail, audioDB, segments, settingsKey, speechDetected, keptWhole, engine, frames, edited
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
        frames = try c.decodeIfPresent(Int.self, forKey: .frames) ?? 0
        edited = try c.decodeIfPresent(Bool.self, forKey: .edited) ?? false
    }
}

struct CullSettings: Codable, Hashable {
    enum Strictness: String, Codable, CaseIterable { case lenient, normal, strict }
    var strictness: Strictness = .normal
    var shake = true
    var blur = true
    var exposure = true
    var headTail = true
    var minKeep: Double = 1.0
    var key: String { "\(strictness.rawValue)-\(shake)-\(blur)-\(exposure)-\(headTail)-\(minKeep)" }
}

/// Watches every frame of every clip and finds the usable parts: drops shaky, out-of-focus, too dark/bright parts,
/// the gimbal settling at the start, the camera being lowered at the end and swings between shots. Talking does not
/// protect a shaky part; only a clip the editor marked "keep whole" stays as it is.
enum VideoCull {
    /// Set to stop running analyses (the reading runs on its own queue, outside Swift's task cancellation).
    static var cancelAll = false
    struct Sample { var t: Double; var luma: Double; var clipped: Double; var sharp: Double; var dx: Double; var dy: Double; var change: Double = 0; var detail: Double = -1; var changeSpread: Double = 1
        var bestDetail: Double = -1 }      // fine detail of the sharpest sixth of the picture (-1: not measured)

    static func analyze(_ m: Media, settings: CullSettings, keepWhole: Bool? = nil, progress: @escaping (Double) -> Void = { _ in }) async throws -> CullResult {
        let asset = AssetCache.shared.asset(m.path)
        var res = CullResult()
        var samples: [Sample] = []
        if m.hasVideo, let vt = await AssetCache.shared.videoTrack(m.path) {
            samples = try await Background.run(Background.cull, throwing: { try readVideo(asset, vt, media: m, progress: progress) })
        }
        var audio: [(Double, Double)] = []
        if m.hasAudio, let at = await AssetCache.shared.audioTrack(m.path) { audio = await Background.run(Background.cull) { (try? readAudio(asset, at)) ?? [] } }
        res = evaluate(samples: samples, audio: audio, duration: m.duration, settings: settings, keepWhole: keepWhole)
        progress(1)
        return res
    }

    // MARK: reading

    /// Reads EVERY frame of the clip at its own frame rate (50, 60, 100, 120 fps…): nothing is skipped, so a jerk
    /// or a zoom to the next person is seen on the frame where it happens. Per frame: brightness, plain sharpness,
    /// camera shift against the previous frame, how much the picture changed in the last 0.33 s and fine detail.
    private static func readVideo(_ asset: AVAsset, _ track: AVAssetTrack, media m: Media, progress: (Double) -> Void) throws -> [Sample] {
        let reader = try AVAssetReader(asset: asset)
        let aspect = Double(max(1, m.codedHeight)) / Double(max(1, m.codedWidth))
        // focus is judged on real detail: decode with the short side at up to 960 px (a 320 px picture looks sharp even
        // when the lens missed focus). Motion uses a small 160-wide grid of the same picture.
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
        let toDisplay = ColorEngine.inputTransform(m.input, convert: true, exposure: m.exposureOffset)
        var lumaMap = [Float](repeating: 0, count: 256)
        for i in 0..<256 { let v = Double(i) / 255; lumaMap[i] = Float(toDisplay((v, v, v)).1) }
        var frames: [Sample] = []
        frames.reserveCapacity(Int(m.duration * fps) + 16)
        var fdx: [Double] = [], fdy: [Double] = []          // shift against the previous frame
        var prevCols: [Double] = [], prevRows: [Double] = []
        let gw = 160, gh = max(16, Int(160 * aspect))
        let cw = gw / 4, chh = gh / 4
        let lag = max(1, Int((fps * 0.33).rounded()))        // 0.33 s back, in frames of this clip
        let tileEvery = max(1, Int((fps / 15).rounded()))
        var best = -1.0
        var history: [[Float]] = []
        var g = [Float](repeating: 0, count: gw * gh)
        var cols = [Double](repeating: 0, count: gw), rows = [Double](repeating: 0, count: gh)
        var coarse = [Float](repeating: 0, count: cw * chh)
        while let sb = out.copyNextSampleBuffer() {
            if cancelAll { reader.cancelReading(); throw CancellationError() }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { continue }
            let bw = CVPixelBufferGetWidthOfPlane(pb, 0), bh = CVPixelBufferGetHeightOfPlane(pb, 0), stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let p = base.assumingMemoryBound(to: UInt8.self)
            // grey grid (gw × gh), sampled from the decoded picture
            var sum: Float = 0
            var clip = 0
            g.withUnsafeMutableBufferPointer { gp in
                lumaMap.withUnsafeBufferPointer { lm in
                    for y in 0..<gh {
                        let row = min(bh - 1, y * bh / gh) * stride
                        for x in 0..<gw {
                            let d = lm[Int(p[row + min(bw - 1, x * bw / gw)])]
                            gp[y * gw + x] = d
                            sum += d
                            if d > 0.97 { clip += 1 }
                        }
                    }
                }
            }
            let n = Float(gw * gh)
            let mean = sum / n
            // sharpness: mean |Laplacian| on the grid, relative to local contrast
            var lap: Float = 0, varSum: Float = 0
            g.withUnsafeBufferPointer { gp in
                for y in 1..<(gh - 1) {
                    for x in 1..<(gw - 1) {
                        let i = y * gw + x
                        lap += abs(4 * gp[i] - gp[i - 1] - gp[i + 1] - gp[i - gw] - gp[i + gw])
                        let d = gp[i] - mean
                        varSum += d * d
                    }
                }
            }
            let inner = Float((gw - 2) * (gh - 2))
            let sd = (varSum / inner).squareRoot()
            let sharp = Double((lap / inner) / (sd + 0.03))
            // camera shift from row / column brightness profiles, against the previous frame
            for x in 0..<gw { cols[x] = 0 }
            for y in 0..<gh { rows[y] = 0 }
            g.withUnsafeBufferPointer { gp in
                for y in 0..<gh { for x in 0..<gw { let v = Double(gp[y * gw + x]); cols[x] += v; rows[y] += v } }
            }
            for x in 0..<gw { cols[x] /= Double(gh) }
            for y in 0..<gh { rows[y] /= Double(gw) }
            var dx = 0.0, dy = 0.0
            if !prevCols.isEmpty {
                dx = bestShift(prevCols, cols, range: 14) / Double(gw)
                dy = bestShift(prevRows, rows, range: 10) / Double(gh)
            }
            prevCols = cols; prevRows = rows
            fdx.append(dx); fdy.append(dy)
            // coarse picture change over the last 0.33 s (zooms, fast pans, reframing)
            for i in 0..<coarse.count { coarse[i] = 0 }
            g.withUnsafeBufferPointer { gp in
                for y in 0..<(chh * 4) { for x in 0..<(cw * 4) { coarse[(y / 4) * cw + x / 4] += gp[y * gw + x] / 16 } }
            }
            let cm = coarse.reduce(0, +) / Float(coarse.count)
            let csd = (coarse.reduce(Float(0)) { $0 + ($1 - cm) * ($1 - cm) } / Float(coarse.count)).squareRoot()
            var change = -1.0, spread = 1.0
            if history.count >= lag {
                let old = history[history.count - lag]
                var d: Float = 0
                var moved = 0
                let cellLimit = (csd + 0.05) * 0.5
                for i in 0..<coarse.count { let e = abs(coarse[i] - old[i]); d += e; if e > cellLimit { moved += 1 } }
                change = Double(d / Float(coarse.count) / (csd + 0.05))
                spread = Double(moved) / Double(coarse.count)    // zoom / pan: most of the frame; people walking: a part
            }
            history.append(coarse)
            if history.count > lag + 1 { history.removeFirst() }
            let detail = detailRatio(p, width: bw, height: bh, stride: stride)
            // the sharpest sixth of the picture (3 × 2 parts), 15 times a second: tells a missed focus (all of it soft)
            // from somebody walking past close to the lens (the rest stays sharp)
            if frames.count % tileEvery == 0 {
                best = -1
                let tw = bw / 3, th = bh / 2
                for k in 0..<6 { best = max(best, detailRatio(p + (k / 3) * th * stride + (k % 3) * tw, width: tw, height: th, stride: stride, border: 0)) }
            }
            frames.append(Sample(t: t, luma: Double(mean), clipped: Double(clip) / Double(n), sharp: sharp, dx: 0, dy: 0, change: change, detail: detail, changeSpread: spread, bestDetail: best))
            if frames.count % 60 == 0, m.duration > 0 { progress(min(0.95, t / m.duration)) }
        }
        if reader.status == .failed { throw reader.error ?? NSError(domain: "Filmfang", code: 4) }
        // The rules are measured on the camera's move over 1/15 s. Every frame gets that number from the camera path
        // (the sum of the frame-to-frame shifts), so a 120 fps clip is judged on the same scale as a 25 fps one, just
        // 120 times a second.
        let span = max(1, Int((fps / 15).rounded()))
        var px = [Double](repeating: 0, count: frames.count), py = px
        var ax = 0.0, ay = 0.0
        for i in frames.indices { ax += fdx[i]; ay += fdy[i]; px[i] = ax; py[i] = ay }
        let toStep = fps / 15 / Double(span)                 // 25 fps: 2 frames are 0.08 s, scaled back to 1/15 s
        for i in frames.indices {
            let j = max(0, i - span)
            frames[i].dx = (px[i] - px[j]) * toStep; frames[i].dy = (py[i] - py[j]) * toStep
        }
        if let firstKnown = frames.first(where: { $0.change >= 0 })?.change {
            for i in frames.indices where frames[i].change < 0 { frames[i].change = firstKnown }
        } else { for i in frames.indices { frames[i].change = 0 } }
        return frames
    }

    /// How much fine detail the picture holds compared with coarse detail, independent of contrast and content:
    /// the 99th percentile of the Laplacian at half resolution divided by the same at quarter resolution
    /// (centre two thirds of the frame). In focus ≈ 0.65–0.95; a lens or motion blur of 1 px drops it to ≈ 0.5.
    /// Measured on the owner's 16 wedding clips (good: 0.60 or more) and on the same clips blurred on purpose.
    static func detailRatio(_ p: UnsafePointer<UInt8>, width bw: Int, height bh: Int, stride: Int, border: Double = 1.0 / 6) -> Double {
        let x0 = Int(Double(bw) * border + 1e-6), y0 = Int(Double(bh) * border + 1e-6)
        let hw = (bw - 2 * x0) / 4 * 2, hh = (bh - 2 * y0) / 4 * 2      // half-resolution size (even)
        guard hw >= 16, hh >= 16 else { return -1 }
        let qw = hw / 2, qh = hh / 2
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: hw * hh + qw * qh) { buf -> Double in
            let half = buf.baseAddress!, quarter = half + hw * hh
            for y in 0..<hh {
                let r0 = (y0 + 2 * y) * stride + x0, r1 = r0 + stride
                for x in 0..<hw {
                    let a = r0 + 2 * x, b = r1 + 2 * x
                    half[y * hw + x] = (Float(p[a]) + Float(p[a + 1]) + Float(p[b]) + Float(p[b + 1])) * (1 / 1020)
                }
            }
            for y in 0..<qh { for x in 0..<qw {
                let i = 2 * y * hw + 2 * x
                quarter[y * qw + x] = (half[i] + half[i + 1] + half[i + hw] + half[i + hw + 1]) * 0.25
            } }
            func p99(_ g: UnsafeMutablePointer<Float>, _ w: Int, _ h: Int) -> Double {
                withUnsafeTemporaryAllocation(of: Int32.self, capacity: 2000) { hist -> Double in
                    hist.initialize(repeating: 0)
                    var cnt = 0
                    for y in 1..<(h - 1) { for x in 1..<(w - 1) {
                        let i = y * w + x
                        let l = abs(4 * g[i] - g[i - 1] - g[i + 1] - g[i - w] - g[i + w])
                        hist[min(1999, Int(l * 2000))] += 1; cnt += 1
                    } }
                    var need = Int(Double(cnt) * 0.01), b = 1999
                    while b > 0 { need -= Int(hist[b]); if need <= 0 { break }; b -= 1 }
                    return (Double(b) + 0.5) / 2000
                }
            }
            let coarse = p99(quarter, qw, qh)
            guard coarse > 0.012 else { return -1 }        // flat picture (wall, sky, dark): nothing to judge focus on
            return p99(half, hw, hh) / coarse
        }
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
        res.speechDetected = detectSpeech(audio, duration: dur).0      // shown only: talking no longer protects shaky footage

        // the editor chose "keep whole" for this clip: all of it stays
        if keepWhole == true {
            res.keptWhole = true
            res.segments = [CullSegment(start: 0, end: dur, good: true, reasons: ["kept whole"], score: 80)]
            return res
        }

        var bad: [(Double, Set<String>)] = []
        if !samples.isEmpty {
            let n = samples.count
            res.frames = n
            // one sample per frame: the rate is the clip's own frame rate (25, 50, 60, 100, 120…)
            let rate = max(1, Double(n) / max(0.001, (samples.last!.t - samples.first!.t)))
            let span = max(1, Int((rate / 15).rounded()))        // frames in 1/15 s, the scale the limits were measured on
            // running mean over ±w samples (prefix sums: cheap even at 120 fps)
            func box(_ v: [Double], _ w: Int) -> [Double] {
                var pre = [Double](repeating: 0, count: n + 1)
                for i in 0..<n { pre[i + 1] = pre[i] + v[i] }
                return (0..<n).map { i in let a = max(0, i - w), b = min(n - 1, i + w); return (pre[b + 1] - pre[a]) / Double(b - a + 1) }
            }
            let half = max(1, Int(rate * 0.35))
            let dxs = samples.map(\.dx), dys = samples.map(\.dy)
            let sx = box(dxs, half), sy = box(dys, half)
            // smoothed camera path vs. actual → jitter (shake); smooth part → pans
            let jitter = box((0..<n).map { i in let ex = dxs[i] - sx[i], ey = dys[i] - sy[i]; return (ex * ex + ey * ey).squareRoot() }, half)
            // trembling hands go back and forth from one 1/15 s step to the next; a hand that starts, stops or turns a move does not
            let tremble = box((0..<n).map { (i: Int) -> Double in
                guard i >= span, i + span < n else { return 0 }
                let ex = dxs[i] - (dxs[i - span] + dxs[i + span]) / 2, ey = dys[i] - (dys[i - span] + dys[i + span]) / 2
                return (ex * ex + ey * ey).squareRoot()
            }, half)
            let speed: [Double] = (0..<n).map { i in (sx[i] * sx[i] + sy[i] * sy[i]).squareRoot() }
            let sharpSorted = samples.map(\.sharp).sorted()
            let p90 = sharpSorted[min(n - 1, Int(Double(n) * 0.9))]
            let sharpS = box(samples.map(\.sharp), half)
            // the picture changing counts as a camera move only when most of the frame changes (zoom, fast pan);
            // guests walking up to a still camera change only part of it (owner's clips: selfies, photographers)
            let changeS = box((0..<n).map { samples[$0].change * min(1, max(0, (samples[$0].changeSpread - 0.3) / 0.4)) }, max(1, Int(rate * 0.15)))
            let moving = (0..<n).map { max(speed[$0] / 0.045, changeS[$0] / 0.35) / k }      // > 1: the camera (or the whole picture) moves
            // fine detail: frames without texture (-1) take their neighbours' value, then smooth over ~0.4 s
            var det = samples.map(\.detail)
            var last = -1.0
            for i in 0..<n { if det[i] >= 0 { last = det[i] } else { det[i] = last } }
            last = -1
            for i in stride(from: n - 1, through: 0, by: -1) { if samples[i].detail >= 0 { last = samples[i].detail } else if det[i] < 0 { det[i] = last } }
            let detS: [Double] = {
                let w = max(1, Int(rate * 0.2))
                var pre = [Double](repeating: 0, count: n + 1), cnt = [Int](repeating: 0, count: n + 1)
                for i in 0..<n { pre[i + 1] = pre[i] + max(0, det[i]); cnt[i + 1] = cnt[i] + (det[i] >= 0 ? 1 : 0) }
                return (0..<n).map { i in let a = max(0, i - w), b = min(n - 1, i + w); let c = cnt[b + 1] - cnt[a]; return c == 0 ? -1 : (pre[b + 1] - pre[a]) / Double(c) }
            }()
            let known = detS.filter { $0 >= 0 }.sorted()
            let detP75 = known.isEmpty ? -1 : known[min(known.count - 1, Int(Double(known.count) * 0.75))]
            let blurFloor = s.strictness == .strict ? 0.58 : (s.strictness == .lenient ? 0.48 : 0.54)
            // plain sharpness depends on what is in the frame (a close-up holds less edges than the wide view it opens into),
            // so it only decides where the fine detail could not be measured
            let clear = (0..<n).map { (i: Int) -> Double in detS[i] >= 0 ? (detS[i] >= blurFloor * 0.85 ? 1 : 0) : (p90 > 0 ? sharpS[i] / p90 : 1) }
            let glide = smoothMoves(moving, jitter: jitter, sharp: clear, k: k)
            // absolute: the whole clip can be soft (missed focus, motion blur); relative: focus hunting inside a clip
            // (0.65× of the clip: a deliberate focus pull to soft flowers drops less than a real miss)
            var soft = (0..<n).map { (i: Int) -> Bool in detS[i] >= 0 && (detS[i] < blurFloor || (detP75 >= 0.6 && detS[i] < detP75 * (0.65 / k))) }
            clearPassersBy(&soft, best: box(samples.map(\.bestDetail), max(1, Int(rate * 0.2))),
                           calm: (0..<n).map { jitter[$0] < 0.0045 * k && moving[$0] <= 1 }, k: k)
            var settling = [Bool](repeating: false, count: n), lowering = settling, speeding = settling
            for i in 0..<n {
                var r = Set<String>()
                let sm = samples[i]
                let dark = sm.luma < 0.07 / k, bright = sm.clipped > 0.45 * k || sm.luma > 0.93
                if s.exposure && dark { r.insert("too dark") }
                if s.exposure && bright { r.insert("too bright") }
                if s.blur && !dark && detS[i] < 0 && p90 > 0 && sharpS[i] < p90 * (0.5 / k) { r.insert("out of focus") }
                if s.blur && !dark && soft[i] { r.insert("out of focus") }
                // checked by eye on 77 wedding clips (CULL-DIAG.md): good handheld moves stay under 0.007, bad swings go above 0.0095;
                // a real tremble (back and forth) shows from 0.0045. Between the two, one single nudge of a steady hand
                // (4794: the groom signing) is no shake: it needs some back and forth as well
                if s.shake && (jitter[i] > 0.0095 * k || (jitter[i] > 0.007 * k && tremble[i] > 0.0045 * k) || (jitter[i] > 0.0045 * k && tremble[i] > 0.007 * k)) { r.insert("shaky") }
                if moving[i] > 1 && !glide[i] { r.insert("camera moving") }
                // the start and the end are judged harder: the gimbal settling after "record", the camera being lowered
                // before "stop". A smooth deliberate move stays; a wobble or a move that speeds up does not.
                settling[i] = jitter[i] > 0.0045 * k || (moving[i] > 1 && !glide[i])
                lowering[i] = settling[i]
                let back = max(1, Int(rate * 0.5))
                speeding[i] = i >= back && speed[i] > speed[i - back] * 1.4 + 0.004
                bad.append((sm.t, r))
            }
            // lowering: the move that runs into the end of the clip and speeds up somewhere (an even glide to the end is a
            // shot, not the camera going down)
            var r0 = n
            while r0 > 0, moving[r0 - 1] > 0.6 { r0 -= 1 }
            if r0 < n, (r0..<n).contains(where: { speeding[$0] }) { for i in r0..<n { lowering[i] = true } }
            if s.headTail {
                // walk in from each end while the camera is still settling / already lowering; 0.2 s of calm ends the walk
                let limit = min(3.0, dur * 0.3)
                let calmNeeded = max(1, Int(rate * 0.2))
                func walk(_ order: [Int], _ strict: [Bool], _ reason: String) {
                    var calm = 0, lastBad = -1
                    for i in order {
                        let t = bad[i].0
                        if (reason == "start of recording" ? t : dur - t) >= limit { break }
                        if strict[i] || !bad[i].1.isEmpty { lastBad = i; calm = 0 } else { calm += 1; if calm >= calmNeeded { break } }
                    }
                    guard lastBad >= 0 else { return }
                    for i in order { bad[i].1.insert(reason); if i == lastBad { break } }
                }
                walk(Array(0..<n), settling, "start of recording")
                walk(Array((0..<n).reversed()), lowering, "end of recording")
            }
            // store the measurements at up to 30 per second (enough for the graphs, keeps project files small)
            let keepEvery = max(1, Int((rate / 30).rounded()))
            for i in stride(from: 0, to: n, by: keepEvery) {
                res.times.append(Float(samples[i].t)); res.luma.append(Float(samples[i].luma)); res.sharp.append(Float(p90 > 0 ? sharpS[i] / p90 : 1))
                res.shake.append(Float(jitter[i])); res.motion.append(Float(max(speed[i] / 0.045, changeS[i] / 0.35) * 0.045))
                res.detail.append(Float(detS[i]))
            }
            res.sampleRate = rate / Double(keepEvery)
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

    /// Takes back "out of focus" where the camera is calm and a part of the picture stays sharp during the whole soft
    /// moment: somebody walks past close to the lens. When the lens loses focus the sharpest part drops too.
    /// Judged on the middle value of each soft stretch, compared with the clip's own sharpest parts
    /// (owner's clips: people walking past 0.70, focus lost to the background 0.56).
    static func clearPassersBy(_ soft: inout [Bool], best: [Double], calm: [Bool], k: Double) {
        let known = best.filter { $0 > 0 }.sorted()
        guard !known.isEmpty else { return }
        let usual = known[min(known.count - 1, Int(Double(known.count) * 0.75))]
        var i = 0
        while i < soft.count {
            guard soft[i] else { i += 1; continue }
            var j = i
            while j < soft.count, soft[j] { j += 1 }
            let mid = best[i..<j].sorted()[(j - i) / 2]
            if calm[i..<j].allSatisfy({ $0 }), mid >= 0.56 / k, mid >= usual * 0.64 / k { for x in i..<j { soft[x] = false } }
            i = j
        }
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
