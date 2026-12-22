import Foundation
import AVFoundation
import CoreImage
#if os(macOS)
import AppKit
#endif

/// `Filmfang --selftest report.txt`: makes test videos, then checks the colour engine, probing,
/// culling, editing, transitions, export (8-bit and 16-bit) and portrait handling. Exit code 0 = all passed.
enum SelfTest {
    static var lines: [String] = []
    static var failed = 0
    static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        let l = "\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : ": \(detail)")"
        lines.append(l); print(l)
        if !ok { failed += 1 }
    }

    static func runAndExit(report: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        print("selftest start")
        Task.detached {
            let t0 = Date()
            do { try await run() } catch { check("unexpected error", false, "\(error)") }
            lines.append(String(format: "time %.1f s", Date().timeIntervalSince(t0)))
            lines.append("RESULT \(failed == 0 ? "PASS" : "FAIL") (\(failed) failed)")
            try? lines.joined(separator: "\n").write(toFile: report, atomically: true, encoding: .utf8)
            print(lines.last!)
            exit(failed == 0 ? 0 : 1)
        }
        dispatchMain()
    }

    // MARK: test video maker

    static func hash(_ x: Int, _ y: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263)
        h = (h ^ (h >> 13)) &* 1274126177
        return Double(h & 0xffff) / 65535
    }

    /// Writes an H.264 .mov. `frame(i)` returns (offsetX, offsetY, blurred, brightness, pattern).
    static func makeVideo(_ url: URL, w: Int, h: Int, fps: Int32, frames: Int, transform: CGAffineTransform = .identity,
                          gray: Double? = nil, _ frame: (Int) -> (Double, Double, Bool, Double, Int)) throws {
        try? FileManager.default.removeItem(at: url)
        let wr = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                                                                          AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        wr.add(input)
        guard wr.startWriting() else { throw wr.error ?? NSError(domain: "test", code: 1) }
        wr.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
            guard let buf = pb else { continue }
            CVPixelBufferLockBaseAddress(buf, [])
            let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(buf)
            let (ox, oy, blurred, bright, pat) = frame(i)
            for y in 0..<h {
                for x in 0..<w {
                    var v: Double
                    if let g = gray { v = g } else {
                        let X = Double(x) + ox, Y = Double(y) + oy
                        if blurred {
                            let cx = X / 64, cy = Y / 64, ix = Int(floor(cx)), iy = Int(floor(cy)), fx = cx - floor(cx), fy = cy - floor(cy)
                            let a = hash(ix + pat * 999, iy), b = hash(ix + 1 + pat * 999, iy), c = hash(ix + pat * 999, iy + 1), d = hash(ix + 1 + pat * 999, iy + 1)
                            v = 0.25 + 0.5 * ((a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy)
                        } else {
                            let bx = Int(floor(X / 6)), by = Int(floor(Y / 6))
                            v = 0.15 + 0.7 * hash(bx + pat * 999, by)
                        }
                        v *= bright
                    }
                    let b8 = UInt8(max(0, min(255, v * 255)))
                    let p = base + y * stride + x * 4
                    p[0] = b8; p[1] = b8; p[2] = b8; p[3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buf, [])
            ad.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        wr.finishWriting { sem.signal() }
        sem.wait()
        if wr.status != .completed { throw wr.error ?? NSError(domain: "test", code: 2) }
    }

    static func centerPixel(_ img: CGImage) -> (Double, Double, Double) {
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: -CGFloat(img.width / 2), y: -CGFloat(img.height / 2), width: CGFloat(img.width), height: CGFloat(img.height)))
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }

    // MARK: tests

    static func run() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("filmfang-test", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // --- colour maths
        let grey = Transfer.slog3Encode(0.18)
        check("S-Log3 18% grey code", abs(grey * 876 + 64 - 420) < 0.5, String(format: "%.1f", grey * 876 + 64))
        check("S-Log3 round trip", abs(Transfer.slog3(grey) - 0.18) < 1e-4)
        let w = Gamut.cineTo709.apply((1, 1, 1))
        check("S-Gamut3.Cine→709 keeps white", abs(w.0 - 1) < 0.002 && abs(w.1 - 1) < 0.002 && abs(w.2 - 1) < 0.002, "\(w)")
        let f = ColorEngine.function(Grade(), input: .slog3Cine)
        let g = f((grey, grey, grey))
        check("S-Log3 grey → Rec.709 mid grey", g.0 > 0.38 && g.0 < 0.50 && abs(g.0 - g.2) < 0.01, String(format: "%.3f", g.0))
        let al = ColorEngine.function(Grade(), input: .appleLog)((0.45, 0.45, 0.45))
        check("Apple Log mid value looks normal", al.0 > 0.2 && al.0 < 0.7, String(format: "%.3f", al.0))
        check("Rec.709 + empty grade = no LUT", ColorEngine.cubeData(Grade(), input: .rec709) == nil)
        var n = GradeNode(); n.lift.master = 0.2
        let lifted = ColorEngine.nodeFunction(n)((0, 0, 0))
        check("Lift raises blacks", lifted.0 > 0.05, String(format: "%.3f", lifted.0))
        n = GradeNode(); n.gain.master = -0.3
        check("Gain lowers whites", ColorEngine.nodeFunction(n)((1, 1, 1)).0 < 0.8)
        n = GradeNode(); n.saturation = 0
        let bw = ColorEngine.nodeFunction(n)((0.8, 0.2, 0.1))
        check("Saturation 0 = grey", abs(bw.0 - bw.1) < 1e-6 && abs(bw.1 - bw.2) < 1e-6)
        n = GradeNode(); n.gain = Wheel(x: 0.5, y: 0, master: 0)
        let tinted = ColorEngine.nodeFunction(n)((0.8, 0.8, 0.8))
        check("Gain wheel tints highlights", abs(tinted.0 - tinted.2) > 0.05, "\(tinted)")
        let cube = """
        TITLE "invert"
        LUT_3D_SIZE 2
        1 1 1
        0 1 1
        1 0 1
        0 0 1
        1 1 0
        0 1 0
        1 0 0
        0 0 0
        """
        if let lut = CubeLUT.parse(cube) {
            let o = lut.apply((0.25, 0.5, 0.75))
            check(".cube LUT read + apply", abs(o.0 - 0.75) < 1e-6 && abs(o.1 - 0.5) < 1e-6 && abs(o.2 - 0.25) < 1e-6, "\(o)")
            let lp = dir.appendingPathComponent("invert.cube").path
            try cube.write(toFile: lp, atomically: true, encoding: .utf8)
            var ln = GradeNode(); ln.kind = .lut; ln.lutPath = lp
            check("LUT node", abs(ColorEngine.nodeFunction(ln)((0.2, 0.2, 0.2)).0 - 0.8) < 1e-6)
        } else { check(".cube LUT read", false) }
        let t0 = Date()
        var gr = Grade(); gr.nodes[0].contrast = 1.2; gr.nodes[0].curveMaster = [.init(x: 0, y: 0), .init(x: 0.5, y: 0.6), .init(x: 1, y: 1)]
        let cd = ColorEngine.cubeData(gr, input: .slog3Cine)
        check("48³ LUT build", cd?.count == 48 * 48 * 48 * 16, String(format: "%.0f ms", Date().timeIntervalSince(t0) * 1000))

        // --- speech detection (pure)
        var speech: [(Double, Double)] = []
        for i in 0..<640 { speech.append((Double(i) / 32, i % 8 < 5 ? -22 + Double(i % 3) : -52)) }   // ~4 syllables a second
        check("Speech detected (talking)", VideoCull.detectSpeech(speech).0)
        let music = (0..<640).map { (Double($0) / 32, -20 + sin(Double($0) / 30)) }
        check("Steady music is not speech", !VideoCull.detectSpeech(music).0)
        let r = VideoCull.evaluate(samples: (0..<300).map { VideoCull.Sample(t: Double($0) / 15, luma: 0.4, clipped: 0, sharp: 1, dx: $0 % 30 < 6 ? (Double($0 % 2) - 0.5) * 0.06 : 0, dy: 0) },
                                   audio: speech, duration: 20, settings: CullSettings())
        check("Talking does not protect shaky parts", !r.keptWhole && r.segments.contains { !$0.good && $0.reasons.contains("shaky") }, "\(r.segments.count) parts")

        // --- camera moves: a gimbal glide is a shot, a swing to the next subject is not
        func move(_ dx: @escaping (Int) -> Double, sharp: @escaping (Int) -> Double = { _ in 1 }) -> CullResult {
            VideoCull.evaluate(samples: (0..<120).map { VideoCull.Sample(t: Double($0) / 15, luma: 0.4, clipped: 0, sharp: sharp($0), dx: dx($0), dy: 0) },
                               audio: [], duration: 8, settings: CullSettings())
        }
        let glide = move { _ in 0.06 }
        check("Smooth gimbal move is kept", abs(glide.keepSeconds - 8) < 0.01, "\(glide.keepSeconds) of 8 s")
        let swing = move { $0 >= 45 && $0 < 75 ? 0.07 + (Double($0 % 2) - 0.5) * 0.08 : 0 }
        check("Shaky swing is dropped", !swing.segments.contains { $0.good && $0.start < 4 && $0.end > 4 }, "\(swing.keepSeconds) of 8 s")
        let whip = move({ $0 >= 45 && $0 < 75 ? 0.15 : 0 })
        check("Fast whip is dropped", !whip.segments.contains { $0.good && $0.start < 4 && $0.end > 4 }, "\(whip.keepSeconds) of 8 s")
        // --- focus and wobble (thresholds measured on the owner's clips and on them blurred / shaken on purpose)
        func speechAudio(_ sec: Double) -> [(Double, Double)] {
            var a: [(Double, Double)] = []
            for i in 0..<Int(sec * 32) { let db: Double = i % 8 < 5 ? -22 + Double(i % 3) : -52; a.append((Double(i) / 32, db)) }
            return a
        }
        func clip(detail: Double, wobble: Double = 0, speech: Bool = false) -> CullResult {
            var samples: [VideoCull.Sample] = []
            for i in 0..<120 {
                let f = Double(i)
                let dx: Double = wobble * sin(f * 1.9)
                let dy: Double = wobble * 0.6 * sin(f * 2.7 + 1)
                samples.append(VideoCull.Sample(t: f / 15, luma: 0.4, clipped: 0, sharp: 1, dx: dx, dy: dy, detail: detail))
            }
            let audio: [(Double, Double)] = speech ? speechAudio(8) : []
            return VideoCull.evaluate(samples: samples, audio: audio, duration: 8, settings: CullSettings())
        }
        check("Sharp clip is kept", abs(clip(detail: 0.8).keepSeconds - 8) < 0.01)
        check("Soft clip (missed focus) is dropped", clip(detail: 0.45).keepSeconds < 0.5, "\(clip(detail: 0.45).keepSeconds) s kept")
        let opening = VideoCull.evaluate(samples: (0..<120).map { VideoCull.Sample(t: Double($0) / 15, luma: 0.4, clipped: 0, sharp: $0 < 60 ? 0.3 : 1, dx: 0, dy: 0, detail: 0.88) },
                                         audio: [], duration: 8, settings: CullSettings())
        check("Sharp close-up before a wide view is kept", abs(opening.keepSeconds - 8) < 0.01, "\(opening.keepSeconds) of 8 s")
        check("Clip without texture is not called blurred", abs(clip(detail: -1).keepSeconds - 8) < 0.01)
        check("Handheld wobble is dropped", clip(detail: 0.8, wobble: 0.012).keepSeconds < 0.5, "\(clip(detail: 0.8, wobble: 0.012).keepSeconds) s kept")
        check("Tiny tremble is kept", abs(clip(detail: 0.8, wobble: 0.001).keepSeconds - 8) < 0.01)
        // a 1 s smeared pan (shaky and soft) inside a speech is cut, the rest of the speech stays
        // a soft moment (3–5 s) in a sharp clip: kept when a part of the picture stays sharp (somebody walks past), dropped when all of it is soft
        func softMoment(best: Double) -> CullResult {
            VideoCull.evaluate(samples: (0..<120).map { let on = $0 >= 45 && $0 < 75
                return VideoCull.Sample(t: Double($0) / 15, luma: 0.4, clipped: 0, sharp: 1, dx: 0, dy: 0, detail: on ? 0.48 : 0.8, bestDetail: on ? best : 0.92) },
                               audio: [], duration: 8, settings: CullSettings())
        }
        check("Somebody walking past the lens is kept", softMoment(best: 0.66).keepSeconds > 7.9, "\(softMoment(best: 0.66).keepSeconds) s kept")
        check("Focus lost inside a clip is dropped", softMoment(best: 0.5).keepSeconds < 6.5, "\(softMoment(best: 0.5).keepSeconds) s kept")
        // rules v9 (owner's choice): no visible shake at all, so one nudge of the hand is cut too, but only the nudge
        let bump = [0.004, 0.008, 0.022, 0.038, 0.022, 0.010, 0.005]          // like clip 4794 at 6.2 s, 20 % stronger
        let nudge = move { i in i >= 55 && i < 62 ? bump[i - 55] : 0 }
        let trembling = move { i in i >= 50 && i < 80 ? (i % 2 == 0 ? 0.009 : -0.009) : 0 }
        check("One nudge of the camera is cut, the rest stays", nudge.keepSeconds > 6 && nudge.keepSeconds < 7.7, "\(nudge.keepSeconds) s kept")
        check("Trembling hands are dropped", trembling.keepSeconds < 7, "\(trembling.keepSeconds) s kept")
        var pan: [VideoCull.Sample] = []
        for i in 0..<240 {
            let f = Double(i), inPan = i >= 90 && i < 105
            pan.append(VideoCull.Sample(t: f / 15, luma: 0.4, clipped: 0, sharp: 1, dx: inPan ? 0.012 * sin(f * 1.9) : 0, dy: 0, detail: inPan ? 0.45 : 0.85))
        }
        let speechPan = VideoCull.evaluate(samples: pan, audio: speechAudio(16), duration: 16, settings: CullSettings())
        let panCut = !speechPan.segments.contains { $0.good && $0.start < 6.5 && $0.end > 6.5 }
        check("Smeared 1 s pan inside a speech is cut", panCut && speechPan.keepSeconds > 12, "\(speechPan.segments.map { "\($0.good ? "+" : "-")\(String(format: "%.1f-%.1f", $0.start, $0.end))" })")
        // gimbal still settling after "record" (a small wobble) is cut; the camera being lowered before "stop" is cut
        var ends: [VideoCull.Sample] = []
        for i in 0..<150 {
            let f = Double(i)
            let wob: Double = i < 15 ? 0.009 * sin(f * 1.9) : 0                 // first second: settling (a wobble below "shaky")
            let lower: Double = i >= 128 ? 0.004 * Double(i - 127) : 0           // last 1.5 s: moving away, faster and faster
            ends.append(VideoCull.Sample(t: f / 15, luma: 0.4, clipped: 0, sharp: 1, dx: lower, dy: wob, detail: 0.85))
        }
        let endsR = VideoCull.evaluate(samples: ends, audio: [], duration: 10, settings: CullSettings())
        let goodE = endsR.segments.filter(\.good)
        check("Gimbal settling at the start is cut", (goodE.first?.start ?? 0) >= 0.8, endsR.segments.map { "\($0.good ? "+" : "-")\(String(format: "%.1f-%.1f", $0.start, $0.end))" }.joined(separator: " "))
        check("Camera lowered at the end is cut", (goodE.last?.end ?? 10) <= 9.2, endsR.segments.map { "\($0.good ? "+" : "-")\(String(format: "%.1f-%.1f", $0.start, $0.end))" }.joined(separator: " "))
        // rules v9: scene from the folder name; talking faces are cut in couple shoots, kept on stage
        check("Scene from folder: couple shoot", SceneKind.guess("/Volumes/NAS/Ali Sara/Pre Wedding Shoot/A001.MP4") == .shoot)
        check("Scene from folder: stage", SceneKind.guess("/Volumes/NAS/Ali Sara/Mehndi/Stage/A002.MP4") == .event)
        // one person, 10 s: mouth(i) = (how much the mouth moves, nose moves, lips open %, lips width %)
        func person(_ mouth: (Int) -> (Double, Double, Double, Double)) -> [MouthTrack] {
            [MouthTrack(samples: (0..<150).map { i in
                let m = mouth(i)
                return MouthSample(t: Double(i) / 15, x: 0.5, y: 0.6, size: 0.2, motion: m.0, still: m.1, open: m.2, width: m.3, frontal: true)
            })]
        }
        let rhythm = [1.0, 2, 4, 6, 5, 3, 2, 3, 5, 6, 4, 2]                    // like clip 4792: opens and nearly closes
        let talks = person { i in i >= 30 && i < 90 ? (0.23, 0.10, rhythm[i % 12], 31) : (0.13, 0.08, 1, 30) }
        let laughs = person { i in i >= 30 && i < 90 ? (0.23, 0.10, 7 + rhythm[i % 12] / 3, 41) : (0.13, 0.08, 1, 32) }
        let headTurn = person { i in i >= 30 && i < 90 ? (0.38, 0.25, rhythm[i % 12], 30) : (0.13, 0.08, 1, 30) }
        let sideways = person { i in i >= 30 && i < 90 ? (0.30, 0.13, rhythm[i % 12], 15) : (0.13, 0.08, 1, 15) }
        let still = (0..<150).map { VideoCull.Sample(t: Double($0) / 15, luma: 0.4, clipped: 0, sharp: 1, dx: 0, dy: 0, detail: 0.85) }
        let shootR = VideoCull.evaluate(samples: still, audio: [], duration: 10, settings: CullSettings(), mouths: talks, scene: .shoot)
        let stageR = VideoCull.evaluate(samples: still, audio: [], duration: 10, settings: CullSettings(), mouths: talks, scene: .event)
        check("Couple shoot: talking to the camera is cut", shootR.segments.contains { !$0.good && $0.reasons.contains("talking to camera") && $0.start < 3 && $0.end > 5 }, shootR.segments.map { "\($0.good ? "+" : "-")\(String(format: "%.1f-%.1f", $0.start, $0.end))\($0.reasons)" }.joined(separator: " "))
        for (name, who) in [("a laugh", laughs), ("a turning head", headTurn), ("a face in profile", sideways)] {
            let r = VideoCull.evaluate(samples: still, audio: [], duration: 10, settings: CullSettings(), mouths: who, scene: .shoot)
            check("Couple shoot: \(name) is not talking", abs(r.keepSeconds - 10) < 0.05, "\(r.keepSeconds) s kept")
        }
        var older = CullResult(); older.engine = 10; older.scene = "event"
        var olderShoot = older; olderShoot.scene = "shoot"
        check("New talking rules redo couple shoots only", !older.isOutdated && olderShoot.isOutdated)
        check("Stage: talking is fine", abs(stageR.keepSeconds - 10) < 0.05, "\(stageR.keepSeconds) s")
        // a sudden jerk (camera jumps and stops in 0.2 s) is cut even though the clip is steady otherwise
        let jerky = (0..<150).map { VideoCull.Sample(t: Double($0) / 15, luma: 0.4, clipped: 0, sharp: 1, dx: $0 >= 70 && $0 < 73 ? 0.03 : 0, dy: 0, detail: 0.85) }
        let jerkR = VideoCull.evaluate(samples: jerky, audio: [], duration: 10, settings: CullSettings())
        check("Sudden jerk is cut", !jerkR.segments.contains { $0.good && $0.start < 4.8 && $0.end > 4.8 }, jerkR.segments.map { "\($0.good ? "+" : "-")\(String(format: "%.1f-%.1f", $0.start, $0.end))" }.joined(separator: " "))
        // a camera flash is cut
        let flashy = (0..<150).map { VideoCull.Sample(t: Double($0) / 15, luma: $0 == 75 ? 0.75 : 0.4, clipped: 0, sharp: 1, dx: 0, dy: 0, detail: 0.85) }
        let flashR = VideoCull.evaluate(samples: flashy, audio: [], duration: 10, settings: CullSettings())
        check("Camera flash is cut", flashR.segments.contains { !$0.good && $0.reasons.contains("flash") }, flashR.segments.map { "\($0.good ? "+" : "-")\(String(format: "%.1f-%.1f", $0.start, $0.end))" }.joined(separator: " "))
        let talkBlur = clip(detail: 0.45, speech: true)
        check("Talking but blurred throughout is dropped", talkBlur.keepSeconds < 0.5, "\(talkBlur.keepSeconds) s kept")

        // --- editing maths
        var seq = Sequence(name: "t"); seq.rate = .r25
        var m1 = Media(path: "/x/a.mov", name: "a"); m1.duration = 10; m1.hasAudio = true
        let ids = seq.place(m1, from: 1, to: 5, at: 0, overwrite: true)
        check("Place adds linked video+audio", ids.count == 2 && seq.clips.allSatisfy { $0.link != nil && $0.duration == 100 })
        seq.split(at: 40)
        check("Split keeps pairs linked", seq.clips.count == 4 && Set(seq.clips.compactMap(\.link)).count == 2)
        let right = seq.clips.filter { $0.start == 40 }
        check("Split source time", right.allSatisfy { abs($0.sourceIn - 2.6) < 1e-9 })
        seq.delete(Set(seq.clips.filter { $0.start == 0 }.map(\.id)), ripple: true)
        check("Ripple delete closes gap", seq.clips.allSatisfy { $0.start == 0 && $0.duration == 60 })
        seq.place(m1, from: 6, to: 8, at: 60, overwrite: true)
        seq.trim(seq.clips.first { $0.start == 60 && $0.kind == .video }!.id, head: false, by: 500, media: [m1.id: m1])
        check("Trim stops at end of file", seq.clips.first { $0.start == 60 && $0.kind == .video }!.duration == 100)
        seq.addTransition(Transition(kind: .crossDissolve, frames: 20), at: seq.clips.first { $0.start == 60 && $0.kind == .video }!.id)
        var warn: [String] = []
        let ext = TimelineBuilder.extents(seq, media: [m1.id: m1], warnings: &warn)
        let vin = seq.clips.first { $0.start == 60 && $0.kind == .video }!
        check("Transition uses handles", (ext[vin.id]?.head ?? 0) + (ext[seq.clips.first { $0.start == 0 && $0.kind == .video }!.id]?.tail ?? 0) == 20, "\(ext.values.map { ($0.head, $0.tail) })")
        seq.move(Set([seq.clips.first { $0.start == 0 && $0.kind == .video }!.id]), by: 30)
        check("Move overwrites underneath", seq.clips.filter { $0.kind == .video }.map(\.start).sorted() == [30, 90] && seq.clips.first { $0.kind == .video && $0.start == 90 }!.duration == 70,
              "\(seq.clips.filter { $0.kind == .video }.map { ($0.start, $0.duration) })")

        // --- transitions render
        let ctx = FFCompositor.ciContext
        let e = CGRect(x: 0, y: 0, width: 64, height: 36)
        let A = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: e), B = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: e)
        var badT: [String] = []
        for k in TransitionKind.allCases {
            for t in [0.0, 0.5, 1.0] {
                print("  render \(k.name) @ \(t)")
                let img = TransitionRenderer.render(k, a: A, b: B, t: t, extent: e)
                guard let cg = ctx.createCGImage(img, from: e) else { badT.append("\(k.name)@\(t)"); continue }
                let c = centerPixel(cg)
                if t == 1, [.crossDissolve, .dipToBlack, .wipeLeft, .pushLeft, .irisRound].contains(k), c.2 < 0.8 { badT.append("\(k.name) end \(c)") }
                if t == 0, [.crossDissolve, .wipeRight, .slideLeft].contains(k), c.0 < 0.8 { badT.append("\(k.name) start \(c)") }
            }
        }
        check("All \(TransitionKind.allCases.count) transitions render", badT.isEmpty, badT.joined(separator: "; "))

        // --- test footage
        let shots = dir.appendingPathComponent("shots.mov")
        let fps = 25
        // four steady shots of 3.4 s between the kinds of junk the culling must drop (real recordings have no hard
        // scene cuts, so the steady parts must be long enough to survive the 0.3 s margins around each fault)
        try makeVideo(shots, w: 640, h: 360, fps: Int32(fps), frames: 18 * fps) { i in
            let t = Double(i) / Double(fps)
            let jx = (hash(i, 7) - 0.5) * 40, jy = (hash(i, 9) - 0.5) * 30
            switch t {
            case ..<0.8: return (jx, jy, false, 1, 1)                              // shaky start
            case ..<4.2: return (t * 4, 0, false, 1, 1)                            // shot A
            case ..<5.2: return ((t - 4.2) * 900 + jx, jy, false, 1, 1)           // camera moving + shake
            case ..<8.6: return (t * 3, 0, false, 1, 2)                            // shot B
            case ..<9.4: return (0, 0, true, 1, 2)                                 // out of focus
            case ..<12.8: return (t * 2, 0, false, 1, 3)                           // shot C
            case ..<13.6: return (0, 0, false, 0.06, 3)                            // too dark
            case ..<17.2: return (t * 2, 0, false, 1, 4)                           // shot D
            default: return (jx, jy, false, 1, 4)                                  // shaky end
            }
        }
        var sm = try await MediaProbe.probe(shots)
        check("Probe test clip", abs(sm.duration - 18) < 0.1 && abs(sm.fps - 25) < 0.1 && sm.codec == "avc1" && !sm.isPortrait, "\(sm.duration) s \(sm.fps) fps \(sm.codec)")
        var shortShots = CullSettings(); shortShots.minKeep = 1.0     // a test clip of 18 s: shots after margins are 2–3 s
        let cr = try await VideoCull.analyze(sm, settings: shortShots)
        sm.cull = cr
        let goods = cr.segments.filter(\.good)
        func goodAt(_ t: Double) -> Bool { goods.contains { $0.start <= t && $0.end >= t } }
        let desc = cr.segments.map { String(format: "%@%.1f-%.1f[%@]", $0.good ? "+" : "-", $0.start, $0.end, $0.reasons.joined(separator: "/")) }.joined(separator: " ")
        check("Cull keeps the 4 steady shots", goodAt(2.5) && goodAt(6.9) && goodAt(11.1) && goodAt(15.4), desc)
        check("Cull drops shake/move/blur/dark", !goodAt(0.3) && !goodAt(4.7) && !goodAt(9.0) && !goodAt(13.2) && !goodAt(17.7), desc)
        check("Cull splits one recording into separate shots", goods.count >= 4, "\(goods.count) shots")
        check("Cull checks every frame (25 fps × 18 s)", abs(cr.frames - 450) <= 3, "\(cr.frames) frames")

        // the Cull button: several clips at once, every result must land on its own clip (v0.3 put them all on the first)
        var batch: [Media] = []
        for k in 0..<6 {
            let u = dir.appendingPathComponent("batch\(k).mov")
            try makeVideo(u, w: 320, h: 180, fps: 25, frames: 30 + k * 15) { i in (Double(i), 0, false, 1, k) }
            batch.append(try await MediaProbe.probe(u))
        }
        var landed: [UUID: [Int]] = [:]
        await VideoCull.analyzeAll(batch, settings: shortShots) { id, r, _ in landed[id, default: []].append(r?.frames ?? -1) }
        check("Cull of several clips: every result lands on its own clip", batch.enumerated().allSatisfy { k, m in landed[m.id]?.count == 1 && abs(landed[m.id]![0] - (30 + k * 15)) <= 2 },
              batch.map { "\(landed[$0.id] ?? [])" }.joined(separator: " "))

        let portrait = dir.appendingPathComponent("portrait.mov")
        try makeVideo(portrait, w: 640, h: 360, fps: 25, frames: 50, transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0)) { i in (Double(i), 0, false, 1, 5) }
        let pm = try await MediaProbe.probe(portrait)
        check("Portrait clip detected", pm.isPortrait && pm.rotation == 90 && pm.displayWidth == 360 && pm.displayHeight == 640, "\(pm.rotation)° \(pm.displayWidth)×\(pm.displayHeight)")
        let pseq = Sequence.make(from: pm, name: "p")
        check("Portrait clip makes a portrait timeline", pseq.isPortrait && pseq.width == 360 && pseq.height == 640)

        let slog = dir.appendingPathComponent("slog.mov")
        try makeVideo(slog, w: 320, h: 180, fps: 25, frames: 25, gray: grey) { _ in (0, 0, false, 1, 0) }
        var lm = try await MediaProbe.probe(slog)
        lm.inputOverride = .slog3Cine
        // automatic exposure: S-Log3 shot normally stays, shot 2 stops bright comes back down
        let evNormal = await MediaProbe.measureExposure(lm) ?? 99
        let bright = dir.appendingPathComponent("slog-bright.mov")
        try makeVideo(bright, w: 320, h: 180, fps: 25, frames: 25, gray: Transfer.slog3Encode(0.72)) { _ in (0, 0, false, 1, 0) }
        var bm = try await MediaProbe.probe(bright)
        bm.inputOverride = .slog3Cine
        let evBright = await MediaProbe.measureExposure(bm) ?? 99
        check("Auto exposure leaves normal S-Log3 alone", abs(evNormal) <= 0.3, String(format: "%+.1f", evNormal))
        check("Auto exposure brings 2-stop-bright S-Log3 down (at most 1.3 stops)", evBright <= -1.0 && evBright >= -1.3, String(format: "%+.1f", evBright))
        // a white wall filling most of the frame with people in the darker part: the people must not go black
        var wall = [Double](repeating: 0.9, count: 6000) + [Double](repeating: 0.06, count: 2500)
        wall.shuffle()
        let evWall = MediaProbe.exposure(for: wall) ?? 99
        check("Auto exposure keeps people visible in front of a white wall", evWall >= -1.3 && evWall <= -0.2, String(format: "%+.1f", evWall))

        // projects from older versions: old exposure values are measured again, but never under a grade made by hand
        var oldA = lm, oldB = lm, newC = lm
        oldA.id = UUID(); oldB.id = UUID(); newC.id = UUID()
        oldA.autoEV = -2.6; oldA.autoEVRules = nil
        oldB.autoEV = -2.6; oldB.autoEVRules = nil
        newC.autoEV = -1.3; newC.autoEVRules = Media.currentEVRules
        var oldP = Project(name: "old"); oldP.media = [oldA, oldB, newC]
        var os = Sequence.make(from: oldA, name: "s")
        var plain = Clip(mediaID: oldA.id, kind: .video, track: 0, start: 0, duration: 10, sourceIn: 0), graded = plain
        plain.grade = Grade(); graded.mediaID = oldB.id; graded.grade.exposure = 1.2
        os.clips = [plain, graded]; oldP.sequences = [os]
        check("Old exposure values are measured again (not under a hand-made grade)", oldP.exposureToMeasure.map(\.id) == [oldA.id], "\(oldP.exposureToMeasure.count) of 3")

        // --- build + export
        var ts = Sequence.make(from: sm, name: "Selects")
        var at = 0
        for s in goods { ts.place(sm, from: s.start, to: s.end, at: at, overwrite: true); at += ts.rate.frame(s.end - s.start) }
        if let second = ts.clips.filter({ $0.kind == .video }).sorted(by: { $0.start < $1.start }).dropFirst().first {
            ts.addTransition(Transition(kind: .crossDissolve, frames: 10), at: second.id)
        }
        let mm: [UUID: Media] = [sm.id: sm, pm.id: pm, lm.id: lm]
        let built = await TimelineBuilder.build(ts, media: mm)
        check("Timeline builds", built.videoComposition != nil && built.warnings.isEmpty && abs(built.duration.seconds - ts.rate.seconds(ts.duration)) < 0.1,
              String(format: "%.2f s, %@", built.duration.seconds, built.warnings.joined(separator: ";")))
        if let vc = built.videoComposition {
            let ok = (try? await vc.isValid(for: built.composition, timeRange: CMTimeRange(start: .zero, duration: built.duration), validationDelegate: nil)) ?? false
            check("Video composition valid", ok)
        }
        let out1 = dir.appendingPathComponent("out-h264.mp4")
        do {
            try await Exporter.export(ts, media: mm, preset: ExportPreset.all[0], to: out1) { _ in }
            let a = AVURLAsset(url: out1)
            let d = try await a.load(.duration).seconds
            check("Export H.264", abs(d - ts.rate.seconds(ts.duration)) < 0.2, String(format: "%.2f s", d))
        } catch { check("Export H.264", false, error.localizedDescription) }

        var gs = Sequence.make(from: lm, name: "log")
        gs.place(lm, from: 0, to: 1, at: 0, overwrite: true)
        let outP = dir.appendingPathComponent("out-prores.mov")
        if !ExportPreset.available.contains(where: \.isProRes) {
            check("ProRes export (no ProRes encoder on this device: hidden from Export)", true, "skipped")
        } else { do {
            try await Exporter.export(gs, media: mm, preset: ExportPreset.all.first { $0.name.hasPrefix("ProRes 422") }!, to: outP) { _ in }
            let a = AVURLAsset(url: outP)
            let g = AVAssetImageGenerator(asset: a)
            let img = try await g.image(at: CMTime(value: 10, timescale: 25)).image
            let c = centerPixel(img)
            check("16-bit ProRes export of S-Log3 shows normal grey", c.0 > 0.33 && c.0 < 0.55 && abs(c.0 - c.2) < 0.05, String(format: "%.3f", c.0))
        } catch { check("16-bit ProRes export", false, error.localizedDescription) } }

        var ps = pseq
        ps.place(pm, from: 0, to: pm.duration, at: 0, overwrite: true)
        let outV = dir.appendingPathComponent("out-portrait.mp4")
        do {
            try await Exporter.export(ps, media: mm, preset: ExportPreset.all[0], to: outV) { _ in }
            let a = AVURLAsset(url: outV)
            let tr = try await a.loadTracks(withMediaType: .video).first!
            let size = try await tr.load(.naturalSize)
            let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true
            let img = try await g.image(at: CMTime(value: 10, timescale: 25)).image
            let c = centerPixel(img)
            check("Portrait export stays portrait and filled", img.height > img.width && c.0 > 0.05, "\(size) → \(img.width)×\(img.height)")
        } catch { check("Portrait export", false, error.localizedDescription) }

        // --- frame grab + scopes
        if let cg = await FrameGrabber.frame(built, at: CMTime(value: 30, timescale: 25)) {
            check("Frame grab", cg.width == 640)
            let scopes = ScopeKind.allCases.compactMap { Scopes.render($0, from: cg) }
            check("Scopes render", scopes.count == ScopeKind.allCases.count)
        } else { check("Frame grab", false) }

        // --- project file round trip (+ a demo project for the screenshot run)
        var p = Project(name: "Filmfang Demo")
        p.media = [sm, pm, lm]
        ts.clips = ts.clips.map { c in var c = c; if c.kind == .video && c.start == 0 { c.grade.nodes[0].gain = Wheel(x: 0.1, y: 0.1, master: 0.05) }; return c }
        p.sequences = [ts]; p.activeSequence = ts.id
        let pu = ProjectStore.folder.appendingPathComponent("Filmfang Demo.filmfang")
        try ProjectStore.save(p, to: pu)
        let back = try ProjectStore.load(pu)
        check("Project save/load", back.sequences.first?.clips.count == ts.clips.count && back.media.first?.cull?.segments.count == cr.segments.count)
        #if os(macOS)
        // Shotfang: the usable parts as a Premiere Pro timeline (FCP7 XML) and as a Filmfang project
        sm.cull = cr
        let xml = CullExport.premiereXML([sm], name: "Selects", rate: .r25)
        let goodN = cr.segments.filter(\.good).count
        if let doc = try? XMLDocument(xmlString: xml, options: []) {
            let v = (try? doc.nodes(forXPath: "//video/track/clipitem").count) ?? -1
            let a = (try? doc.nodes(forXPath: "//audio/track/clipitem").count) ?? -1
            let files = (try? doc.nodes(forXPath: "//file[pathurl]").count) ?? -1
            let ins = ((try? doc.nodes(forXPath: "//video/track/clipitem/in")) ?? []).compactMap { Int($0.stringValue ?? "") }
            check("Premiere XML: one clip per usable part", v == goodN && files == 1 && (a == goodN || !sm.hasAudio) && ins.count == goodN, "video \(v) audio \(a) files \(files) of \(goodN) parts")
        } else { check("Premiere XML parses", false, String(xml.prefix(300))) }
        // scenes: A like B, B like C, but A not like C is no scene of three; nothing is lost; similar shots stay above their own scene
        let lens: [Double] = [4, 9, 2, 5, 6, 7, 3, 5], points: [Double] = [70, 80, 60, 40, 75, 74, 73, 72]
        let planned = lens.indices.map { CullExport.Planned(media: sm, a: 1, b: 1 + lens[$0], score: points[$0], time: Double($0)) }
        var far = [[Float]](repeating: [Float](repeating: 9, count: 8), count: 8)
        func near(_ a: Int, _ b: Int, _ d: Float) { far[a][b] = d; far[b][a] = d }
        near(0, 1, 0.3); near(1, 2, 0.4)                                                  // a chain
        for a in 3..<8 { for b in (a + 1)..<8 { near(a, b, 0.2) } }                       // five of the same
        let sc = CullExport.scenes(planned, distance: far, limit: 0.5)
        check("Scenes: no chains, at most 3 shots, best first", sc.map { $0.map { Int($0.time) } } == [[1, 0], [2], [4, 5, 6], [7, 3]], "\(sc.map { $0.map { Int($0.time) } })")
        check("Scenes: every usable shot is on the timeline", sc.flatMap { $0 }.count == planned.count)
        let laid = CullExport.layout(sc, rate: .r25)
        var badLay: [String] = []
        for tr in 0..<3 {
            let q = laid.filter { $0.track == tr }.sorted { $0.start < $1.start }
            for (x, y) in zip(q, q.dropFirst()) where x.start + x.length > y.start || (tr == 0 && x.start + x.length != y.start) { badLay.append("V\(tr + 1) at \(y.start)") }
        }
        for x in laid where x.track > 0 {
            if !laid.contains(where: { $0.track == 0 && $0.start == x.start && $0.length >= x.length }) { badLay.append("over the next scene at \(x.start)") }
        }
        for x in laid where x.source < x.shot.a - 0.001 || x.source + Double(x.length) / 25 > x.shot.b + 0.03 { badLay.append("outside the good part") }
        check("Similar shots stay above their own scene", badLay.isEmpty && laid.count == 8, badLay.joined(separator: "; "))
        if let doc = try? XMLDocument(xmlString: CullExport.premiereXML(sc, name: "s", rate: .r25), options: []) {
            let per = (1...3).map { (try? doc.nodes(forXPath: "//video/track[\($0)]/clipitem").count) ?? -1 }
            let off = (try? doc.nodes(forXPath: "//clipitem[enabled='FALSE' and labels/label2='Mango']").count) ?? -1
            check("Premiere XML: V1 best, V2 and V3 similar and switched off", per == [4, 3, 1] && off == 4, "\(per) off \(off)")
        } else { check("Premiere XML: V1 best, V2 and V3 similar and switched off", false) }
        if let fu = try? CullExport.filmfangProject([sm], name: "Selftest Selects", rate: .r25), let fp = try? ProjectStore.load(fu) {
            check("Filmfang project from the cull", fp.sequences.first?.clips.filter { $0.kind == .video }.count == goodN, "\(fp.sequences.first?.clips.count ?? -1) clips")
            try? FileManager.default.removeItem(at: fu)
        } else { check("Filmfang project from the cull", false) }
        #endif
        // only on a machine without a project of its own (build machine): never replace the editor's last project
        if UserDefaults.standard.string(forKey: "lastProject") == nil { UserDefaults.standard.set(pu.path, forKey: "lastProject") }

        // --- Claude connector: the stdio server lists its tools, and tool answers never leak names or paths
        #if os(macOS)
        switch ClaudeDesktopConfig.selfTest() {
        case .success(let n): check("Claude connector lists tools", n == MCPServer.tools.count, "\(n) tools")
        case .failure(let e): check("Claude connector lists tools", false, e.localizedDescription)
        }
        #endif
        await claudeToolsTest(p)
    }

    @MainActor static func claudeToolsTest(_ p: Project) async {
        let app = AppState()
        app.projectURL = FileManager.default.temporaryDirectory.appendingPathComponent("claude-test.filmfang")
        app.project = p
        var leaks: [String] = []
        var texts: [String] = []
        func run(_ t: String, _ a: [String: Any] = [:]) async -> (String, Bool) {
            let r = await app.claudeTool(t, a)
            let s = r.content.compactMap { $0["text"] as? String }.joined()
            texts.append(s)
            return (s, r.isError)
        }
        let (st, e1) = await run("filmfang_status")
        check("Claude: status", !e1 && st.contains("\"clips\""))
        let (lc, e2) = await run("list_clips")
        check("Claude: list clips uses anonymous ids", !e2 && lc.contains("clip-1") && lc.contains("clip-\(p.media.count)"))
        let (gc, e3) = await run("get_clip", ["id": "clip-1"])
        check("Claude: clip parts", !e3 && gc.contains("\"parts\""), String(gc.prefix(120)))
        let (_, e4) = await run("set_part", ["id": "clip-1", "index": 0, "keep": false])
        check("Claude: change a part", !e4 && app.project.media[0].cull?.segments[0].good == false)
        _ = await run("undo")
        check("Claude: undo", app.project.media[0].cull?.segments[0].good == p.media[0].cull?.segments[0].good)
        let (tl, e5) = await run("list_timeline")
        check("Claude: list timeline", !e5 && tl.contains("shot-1"))
        let (_, e6) = await run("grade_shots", ["ids": ["shot-1"], "settings": ["temp": 12, "saturation": 1.1, "gain": ["x": 0.05, "y": 0.05, "master": 0.02]]])
        let first = app.seq?.clips.filter { $0.kind == .video }.min { $0.start < $1.start }
        check("Claude: grade goes into its own node", !e6 && first?.grade.nodes.contains { $0.name == "Claude" && $0.temp == 12 && $0.saturation == 1.1 } == true)
        let (_, e7) = await run("apply_look", ["name": "warm wedding"])
        check("Claude: apply look", !e7)
        let (_, e8) = await run("add_transitions", ["kind": "cross dissolve", "seconds": 0.5])
        check("Claude: add transitions", !e8)
        let (_, e9) = await run("get_clip", ["id": "clip-99"])
        check("Claude: unknown id is an error", e9)
        for m in p.media {
            for secret in [m.name, m.path, URL(fileURLWithPath: m.path).deletingLastPathComponent().path] where !secret.isEmpty {
                if texts.contains(where: { $0.contains(secret) }) { leaks.append(secret) }
            }
        }
        check("Claude: no file names or paths in any answer (privacy)", leaks.isEmpty, leaks.joined(separator: ", "))
    }
}

#if os(macOS)
/// `--snapshots dir`: saves a PNG of every page (used by the build machine to check the UI).
enum Snapshots {
    /// Pictures of every page for the build machine, with the owner's test clips on a timeline so panels show content.
    @MainActor static func run(_ app: AppState, dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            if let w = NSApp.windows.first { w.setFrame(NSRect(x: 0, y: 0, width: 1600, height: 960), display: true) }
            let clips = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("testclips")
            if app.project.media.isEmpty, FileManager.default.fileExists(atPath: clips.path) { app.importURLs([clips]) }
            for _ in 0..<60 where app.project.media.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
            let ms = Array(app.project.media.filter(\.hasVideo).prefix(5))
            // (virtual build machines without a GPU crash rendering video: there the pages are shown without a timeline)
            if !FF.safeUI, let first = ms.first, (app.seq?.clips.isEmpty ?? true) {
                app.newSequence(from: first, name: "Demo")
                app.editSeq("Demo") { s in
                    var at = 0
                    for m in ms { let d = min(4, m.duration); _ = s.place(m, from: 0, to: d, at: at, overwrite: true); at += s.rate.frame(d) }
                }
                app.selectedClips = Set(app.seq?.clips.filter { $0.kind == .video }.prefix(1).map(\.id) ?? [])
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for p in Page.editorPages {
                app.page = p
                if p == .color || p == .edit, let c = app.seq?.clips.first(where: { $0.kind == .video }) { app.seek(c.start + 30) }
                if p == .color { app.updateScopes() }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                capture(name: p.title, dir: dir)
            }
            NSApp.terminate(nil)
        }
    }
    @MainActor static func capture(name: String, dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let w = NSApp.windows.first, let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
#endif
