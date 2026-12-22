import Foundation
import AVFoundation
import CoreMedia

/// Reads what a video file is: size, rate, rotation (portrait), codec, bit depth, camera colour (log or not).
enum MediaProbe {
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mts", "m2ts", "mxf", "avi", "mkv", "hevc", "3gp", "braw", "crm", "r3d", "insv"]
    static let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "aif", "aiff", "caf", "flac"]

    static func isMedia(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return videoExtensions.contains(e) || audioExtensions.contains(e)
    }

    enum ProbeError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? { if case .unreadable(let s) = self { return s }; return nil }
    }

    static func probe(_ url: URL) async throws -> Media {
        var m = Media(path: url.path, name: url.lastPathComponent)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        m.fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        m.created = attrs?[.creationDate] as? Date
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let playable = (try? await asset.load(.isPlayable)) ?? false
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        if videoTracks.isEmpty && audioTracks.isEmpty {
            let ext = url.pathExtension.uppercased()
            throw ProbeError.unreadable(ext == "MXF"
                ? "\(url.lastPathComponent): MXF (FX6/FX9 XAVC Intra) cannot be opened by macOS yet. Record MP4 (XAVC S / XAVC HS) or convert to ProRes."
                : "\(url.lastPathComponent): macOS cannot read this file (\(ext)).")
        }
        let dur = (try? await asset.load(.duration)) ?? .zero
        m.duration = dur.seconds.isFinite ? dur.seconds : 0
        if let date = try? await asset.load(.creationDate), let d = try? await date.load(.dateValue) { m.created = d }

        if let v = videoTracks.first {
            m.hasVideo = true
            let size = (try? await v.load(.naturalSize)) ?? .zero
            m.codedWidth = Int(abs(size.width).rounded()); m.codedHeight = Int(abs(size.height).rounded())
            let t = (try? await v.load(.preferredTransform)) ?? .identity
            m.fileRotation = rotation(of: t)
            let fps = (try? await v.load(.nominalFrameRate)) ?? 0
            m.fps = fps > 0 ? Double(fps) : 25
            if let fd = (try? await v.load(.formatDescriptions))?.first {
                m.codec = fourCC(CMFormatDescriptionGetMediaSubType(fd))
                let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
                if let bpc = ext["BitsPerComponent"] as? Int { m.bitDepth = bpc }
                else if let d = ext[kCMFormatDescriptionExtension_Depth as String] as? Int, d > 24 { m.bitDepth = 10 }
                if ["x420", "x422", "p210", "ap4h", "apch", "apcn", "aprn", "aprh"].contains(m.codec) { m.bitDepth = max(m.bitDepth, 10) }
                let transfer = (ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String ?? "").lowercased()
                if transfer.contains("hlg") { m.detectedInput = .hlg }
                if transfer.contains("log") { m.detectedInput = .appleLog }
            }
        } else {
            m.hasVideo = false
        }
        if let a = audioTracks.first {
            m.hasAudio = true
            if let fd = (try? await a.load(.formatDescriptions))?.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd) {
                m.audioChannels = Int(asbd.pointee.mChannelsPerFrame)
            }
            if m.audioChannels == 0 { m.audioChannels = 2 }
        }
        if m.hasVideo && !playable && m.codec.lowercased().hasPrefix("apr") {
            // ProRes RAW needs Apple's ProRes RAW support in macOS; tell the editor instead of failing silently.
            m.camera = "ProRes RAW (needs macOS support)"
        }
        let meta = sonyMeta(url)
        if let g = meta["gamma"] {
            let p = meta["primaries"] ?? ""
            if g.contains("s-log3") { m.detectedInput = p.contains("cine") || g.contains("cine") ? .slog3Cine : .slog3 }
            else if g.contains("hlg") { m.detectedInput = .hlg }
        }
        if let model = meta["model"] { m.camera = model }
        if let r = meta["rotation"], let deg = Int(r), [90, 180, 270].contains(deg), m.fileRotation == 0 { m.fileRotation = deg }
        if m.hasVideo, m.input.isLog { m.autoEV = await measureExposure(m); m.autoEVVersion = exposureVersion }
        return m
    }

    /// Log and HLG footage is often shot brighter than normal on purpose (cleaner shadows). Converted with the
    /// camera's formula it then looks over-exposed. This looks at 7 frames and returns the exposure (stops) that
    /// brings the middle of the picture to a normal level without blowing the highlights; 0 when it looks fine.
    /// Raise when the exposure rule changes: clips measured with an older rule are measured again.
    static let exposureVersion = 2
    static func measureExposure(_ m: Media) async -> Double? {
        let curve: (Double) -> Double
        switch m.input {
        case .slog3, .slog3Cine: curve = Transfer.slog3
        case .appleLog: curve = Transfer.appleLog
        case .hlg: curve = Transfer.hlg
        case .rec709: return nil
        }
        var lin = [Double](repeating: 0, count: 256)
        for i in 0..<256 { lin[i] = max(0, curve(Double(i) / 255)) }
        let asset = AVURLAsset(url: m.url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        // the camera's own luma codes (like the culling reads them): no colour conversion on the way
        let w = 160, h = max(16, Int(160 * Double(max(1, m.codedHeight)) / Double(max(1, m.codedWidth))) / 2 * 2)
        let d = max(0.1, m.duration)
        return await Background.run {
            var values: [Double] = []
            for k in 0..<7 {
                let t = d * (Double(k) + 0.5) / 7
                guard let reader = try? AVAssetReader(asset: asset) else { continue }
                reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, t - 0.05), preferredTimescale: 600), duration: CMTime(seconds: 0.5, preferredTimescale: 600))
                let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                    kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
                guard reader.canAdd(out) else { continue }
                reader.add(out)
                guard reader.startReading(), let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else { reader.cancelReading(); continue }
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                if let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
                    let bw = CVPixelBufferGetWidthOfPlane(pb, 0), bh = CVPixelBufferGetHeightOfPlane(pb, 0), stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
                    let p = base.assumingMemoryBound(to: UInt8.self)
                    for y in Swift.stride(from: 0, to: bh, by: 2) { for x in Swift.stride(from: 0, to: bw, by: 2) { values.append(lin[Int(p[y * stride + x])]) } }
                }
                CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                reader.cancelReading()
            }
            return exposure(for: values)
        }
    }

    /// The exposure decision from scene-linear brightness values (tested on the owner's 77 S-Log3 wedding clips):
    /// - bring the middle of the picture to normal,
    /// - but never darker than −1.3 stops: white walls, windows and white clothes filling the frame pushed indoor
    ///   shots down to −2.7 and turned faces black,
    /// - and keep the darker quarter of the picture (faces, suits) out of the shadows.
    static func exposure(for v: [Double]) -> Double? {
        guard v.count > 100 else { return nil }
        let values = v.sorted()
        func q(_ f: Double) -> Double { max(1e-4, values[min(values.count - 1, Int(Double(values.count) * f))]) }
        let median = q(0.5), p25 = q(0.25), p99 = q(0.99)
        var ev = log2(0.16 / median)
        if p99 * pow(2, ev) > 4 { ev = log2(4 / p99) }          // the bright dress / lights must not burn out
        ev = max(ev, log2(0.035 / p25))                          // faces and dark suits stay out of the shadows
        ev = min(0.5, max(-1.3, ev))
        let r = (ev * 10).rounded() / 10
        return abs(r) < 0.25 ? 0 : r                             // normally exposed footage is left alone
    }

    static func rotation(of t: CGAffineTransform) -> Int {
        let a = atan2(Double(t.b), Double(t.a)) * 180 / .pi
        let r = Int((a / 90).rounded()) * 90
        return (r % 360 + 360) % 360
    }

    static func fourCC(_ c: FourCharCode) -> String {
        let bytes = [UInt8((c >> 24) & 0xff), UInt8((c >> 16) & 0xff), UInt8((c >> 8) & 0xff), UInt8(c & 0xff)]
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "?"
    }

    static func codecLabel(_ c: String) -> String {
        switch c {
        case "avc1", "avc3": return "H.264"
        case "hvc1", "hev1": return "H.265"
        case "apch": return "ProRes 422 HQ"
        case "apcn": return "ProRes 422"
        case "apcs": return "ProRes LT"
        case "apco": return "ProRes Proxy"
        case "ap4h": return "ProRes 4444"
        case "ap4x": return "ProRes 4444 XQ"
        case "aprn", "aprh": return "ProRes RAW"
        default: return c.uppercased()
        }
    }

    /// Sony cameras write a NonRealTimeMeta XML (inside the MP4 and as a CxxxxM01.XML sidecar)
    /// that says which gamma (S-Log3, HLG, S-Cinetone…) and gamut were used.
    static func sonyMeta(_ url: URL) -> [String: String] {
        var xml = ""
        let base = url.deletingPathExtension().lastPathComponent
        let dir = url.deletingLastPathComponent()
        for side in ["\(base)M01.XML", "\(base)M01.xml", "\(base).XML", "\(base).xml"] {
            if let s = try? String(contentsOf: dir.appendingPathComponent(side), encoding: .utf8) { xml = s; break }
        }
        if xml.isEmpty, let h = try? FileHandle(forReadingFrom: url) {
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            let chunk: UInt64 = 1 << 20
            var parts: [Data] = []
            try? h.seek(toOffset: 0)
            if let d = try? h.read(upToCount: Int(chunk)) { parts.append(d) }
            if size > chunk { try? h.seek(toOffset: size - min(size, chunk)); if let d = try? h.read(upToCount: Int(chunk)) { parts.append(d) } }
            for d in parts {
                guard let r = d.range(of: Data("<NonRealTimeMeta".utf8)) else { continue }
                let tail = d[r.lowerBound...]
                let end = tail.range(of: Data("</NonRealTimeMeta>".utf8))?.upperBound ?? tail.endIndex
                xml = String(decoding: d[r.lowerBound..<end], as: UTF8.self)
                break
            }
        }
        guard !xml.isEmpty else { return [:] }
        var out: [String: String] = [:]
        func attr(_ tag: String, _ key: String = "value") -> String? {
            guard let r = xml.range(of: "<\(tag)") else { return nil }
            let rest = xml[r.upperBound...]
            guard let close = rest.firstIndex(of: ">") else { return nil }
            let el = String(rest[..<close])
            guard let k = el.range(of: "\(key)=\"") else { return nil }
            let v = el[k.upperBound...]
            return v.firstIndex(of: "\"").map { String(v[..<$0]) }
        }
        if let g = attr("Item name=\"CaptureGammaEquation\"") { out["gamma"] = g.lowercased() }
        if let p = attr("Item name=\"CaptureColorPrimaries\"") { out["primaries"] = p.lowercased() }
        if let m = attr("Device", "modelName") { out["model"] = "Sony " + m }
        // orientation, if the camera wrote one
        for key in ["ImageRotation", "Rotation", "rotation"] {
            if let v = attr("Item name=\"\(key)\"") ?? attr(key) {
                let digits = v.filter(\.isNumber)
                if let n = Int(digits) { out["rotation"] = String(n) }
                else if v.lowercased().contains("right") || v.lowercased().contains("cw") { out["rotation"] = "90" }
                else if v.lowercased().contains("left") || v.lowercased().contains("ccw") { out["rotation"] = "270" }
            }
        }
        return out
    }
}
