import Foundation
import AVFoundation
import CoreImage
import VideoToolbox

struct ExportPreset: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var detail: String
    var avPreset: String
    var fileType: AVFileType
    var ext: String
    var width: Int?        // nil = sequence size
    var height: Int?

    static let all: [ExportPreset] = [
        ExportPreset(name: "Master (same as sequence, H.264)", detail: "Full size, high quality MP4. For YouTube, clients, archive.", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4"),
        ExportPreset(name: "Master (same as sequence, H.265)", detail: "Smaller files at the same quality (HEVC MP4).", avPreset: AVAssetExportPresetHEVCHighestQuality, fileType: .mp4, ext: "mp4"),
        ExportPreset(name: "ProRes 422 HQ (10-bit master)", detail: "Big files, 10-bit, best for further editing and archive.", avPreset: AVAssetExportPresetAppleProRes422LPCM, fileType: .mov, ext: "mov"),
        ExportPreset(name: "ProRes 4444 (12-bit master)", detail: "Highest quality master, 12-bit.", avPreset: AVAssetExportPresetAppleProRes4444LPCM, fileType: .mov, ext: "mov"),
        ExportPreset(name: "YouTube 4K (3840×2160)", detail: "H.264 MP4.", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4", width: 3840, height: 2160),
        ExportPreset(name: "YouTube 1080p", detail: "H.264 MP4, 1920×1080.", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4", width: 1920, height: 1080),
        ExportPreset(name: "Instagram Reel / TikTok (1080×1920)", detail: "Portrait 9:16, H.264.", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4", width: 1080, height: 1920),
        ExportPreset(name: "Instagram Post (1080×1350)", detail: "Portrait 4:5, H.264.", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4", width: 1080, height: 1350),
        ExportPreset(name: "WhatsApp / client preview (720p)", detail: "Small file for quick sharing.", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4", width: 1280, height: 720),
    ]

    var isProRes: Bool { avPreset.contains("ProRes") }

    /// Whether this device has a ProRes encoder (iPhone 13 Pro and newer Pro models; not the Simulator).
    static let hasProResEncoder: Bool = {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr, let encoders = list as? [[String: Any]] else { return false }
        let prores: Set<UInt32> = [kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes4444]
        return encoders.contains { ($0[kVTVideoEncoderList_CodecType as String] as? NSNumber).map { prores.contains($0.uint32Value) } ?? false }
    }()

    /// The presets this device can write. iPhones without a ProRes encoder (non-Pro models, the Simulator) get no ProRes.
    static var available: [ExportPreset] {
        #if os(macOS)
        return all
        #else
        return hasProResEncoder ? all : all.filter { !$0.isProRes }
        #endif
    }
}

enum Exporter {
    enum Failure: LocalizedError {
        case empty, cannotCreate, failed(String)
        var errorDescription: String? {
            switch self {
            case .empty: return "The timeline is empty."
            case .cannotCreate: return "This Mac cannot export with that preset."
            case .failed(let s): return s
            }
        }
    }

    /// Output size for a preset: keeps the sequence shape; a preset with another shape fills it (crop to fill),
    /// which is what Reels/Posts need.
    static func outputSize(_ seq: Sequence, _ p: ExportPreset) -> CGSize {
        guard let w = p.width, let h = p.height else { return CGSize(width: seq.width, height: seq.height) }
        let seqPortrait = seq.height > seq.width, presetPortrait = h > w
        if p.name.hasPrefix("YouTube") || p.name.hasPrefix("WhatsApp"), seqPortrait != presetPortrait {
            return CGSize(width: h, height: w)   // keep the sequence's orientation for landscape presets
        }
        return CGSize(width: w, height: h)
    }

    static func export(_ seq: Sequence, media: [UUID: Media], preset: ExportPreset, to url: URL, range: ClosedRange<Int>? = nil,
                       progress: @escaping (Double) -> Void) async throws {
        let size = outputSize(seq, preset)
        var s = seq
        // a different shape (e.g. landscape → 9:16): build at that size so the picture fills the frame
        if Int(size.width) != seq.width || Int(size.height) != seq.height {
            let seqAspect = Double(seq.width) / Double(seq.height), outAspect = Double(size.width) / Double(size.height)
            if abs(seqAspect - outAspect) > 0.01 {
                let fill = max(Double(size.width) / Double(seq.width), Double(size.height) / Double(seq.height)) /
                           min(Double(size.width) / Double(seq.width), Double(size.height) / Double(seq.height))
                for i in s.clips.indices where s.clips[i].kind == .video {
                    s.clips[i].motion.scale *= fill
                    LiveStore.shared.set(s.clips[i].id, .init(grade: s.clips[i].grade.withBase(media[s.clips[i].mediaID]?.exposureOffset ?? 0), input: media[s.clips[i].mediaID]?.input ?? .rec709, motion: s.clips[i].motion, rotation: media[s.clips[i].mediaID]?.rotation ?? 0))
                }
            }
            s.width = Int(size.width); s.height = Int(size.height)
        }
        defer {   // put the live look back to the timeline's own values
            for c in seq.clips where c.kind == .video {
                LiveStore.shared.set(c.id, .init(grade: c.grade.withBase(media[c.mediaID]?.exposureOffset ?? 0), input: media[c.mediaID]?.input ?? .rec709, motion: c.motion, rotation: media[c.mediaID]?.rotation ?? 0))
            }
        }
        let built = await TimelineBuilder.build(s, media: media, renderSize: size, highQuality: true)
        guard built.duration.seconds > 0 else { throw Failure.empty }
        let compatible = await AVAssetExportSession.compatibility(ofExportPreset: preset.avPreset, with: built.composition, outputFileType: preset.fileType)
        guard compatible, let session = AVAssetExportSession(asset: built.composition, presetName: preset.avPreset) else { throw Failure.cannotCreate }
        try? FileManager.default.removeItem(at: url)
        session.outputURL = url
        session.outputFileType = preset.fileType
        session.videoComposition = built.videoComposition
        session.audioMix = built.audioMix
        session.shouldOptimizeForNetworkUse = true
        if let r = range { session.timeRange = CMTimeRange(start: seq.rate.time(r.lowerBound), end: seq.rate.time(r.upperBound)) }
        let timer = Task {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        await session.export()
        timer.cancel()
        if session.status != .completed {
            throw Failure.failed(session.error?.localizedDescription ?? "Export stopped (\(session.status.rawValue)).")
        }
        progress(1)
    }
}

/// Renders single frames of a sequence (Color page still, scopes, thumbnails, tests).
enum FrameGrabber {
    static func frame(_ built: BuiltTimeline, at time: CMTime, maxSize: CGSize? = nil) async -> CGImage? {
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        if let m = maxSize { g.maximumSize = m }
        return try? await g.image(at: time).image
    }

    static func thumbnail(_ m: Media, at seconds: Double, height: CGFloat = 90) async -> CGImage? {
        let g = AVAssetImageGenerator(asset: AssetCache.shared.asset(m.path))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: height * 3, height: height * 3)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard var img = try? await g.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image else { return nil }
        // the file's own rotation is applied by the generator; an editor override is applied here
        if let o = m.rotationOverride, o != m.fileRotation {
            let ci = CIImage(cgImage: img)
            let r = ci.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(o - m.fileRotation) * .pi / 180))
            if let c = CIContext().createCGImage(r, from: r.extent) { img = c }
        }
        // log footage: show it converted so thumbnails look normal
        if m.input.isLog, let cube = ColorEngine.cubeData(Grade().withBase(m.exposureOffset), input: m.input, dim: 24) {
            let ci = CIImage(cgImage: img, options: [.colorSpace: NSNull()])
            let f = CIFilter(name: "CIColorCube")!
            f.setValue(24, forKey: "inputCubeDimension"); f.setValue(cube, forKey: "inputCubeData"); f.setValue(ci, forKey: kCIInputImageKey)
            if let o = f.outputImage, let c = FFCompositor.ciContext.createCGImage(o, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) { img = c }
        }
        return img
    }
}

/// Work that blocks a thread while it reads a file (waveforms, culling, exposure) runs on its own small queues,
/// never on Swift's few shared threads: 90 clips on a timeline used to fill those and freeze the player and thumbnails.
enum Background {
    static let light: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; q.name = "filmfang.light"; return q }()
    static let cull: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        q.qualityOfService = .userInitiated; q.name = "filmfang.cull"; return q
    }()
    static func run<T>(_ queue: OperationQueue = light, _ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in queue.addOperation { c.resume(returning: work()) } }
    }
    static func run<T>(_ queue: OperationQueue, throwing work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.addOperation { do { c.resume(returning: try work()) } catch { c.resume(throwing: error) } } }
    }
}

/// Peak levels of a file's audio for drawing waveforms (100 per second).
enum Waveform {
    private static var cache: [String: [Float]] = [:]
    private static let lock = NSLock()

    static func peaks(_ m: Media) async -> [Float] {
        lock.lock(); if let c = cache[m.path] { lock.unlock(); return c }; lock.unlock()
        guard m.hasAudio, let track = await AssetCache.shared.audioTrack(m.path) else { return [] }
        let asset = AssetCache.shared.asset(m.path)
        let peaks = await Background.run { read(asset, track) }
        lock.lock(); cache[m.path] = peaks; lock.unlock()
        return peaks
    }

    private static func read(_ asset: AVAsset, _ track: AVAssetTrack) -> [Float] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 8000])
        guard reader.canAdd(out) else { return [] }
        reader.add(out)
        guard reader.startReading() else { return [] }
        var peaks: [Float] = []
        var cur: Int16 = 0, n = 0
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            var len = 0
            var ptr: UnsafeMutablePointer<Int8>? = nil
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { continue }
            let s = UnsafeRawPointer(ptr).assumingMemoryBound(to: Int16.self)
            for i in 0..<(len / 2) {
                let v = s[i] == Int16.min ? Int16.max : abs(s[i])
                if v > cur { cur = v }
                n += 1
                if n == 80 { peaks.append(Float(cur) / 32767); cur = 0; n = 0 }
            }
        }
        return peaks
    }
}
