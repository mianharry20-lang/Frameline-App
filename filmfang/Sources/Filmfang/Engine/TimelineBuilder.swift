import Foundation
import AVFoundation

/// Keeps one AVURLAsset (and its loaded tracks) per file.
final class AssetCache {
    static let shared = AssetCache()
    private var assets: [String: AVURLAsset] = [:]
    private var video: [String: AVAssetTrack] = [:]
    private var audio: [String: AVAssetTrack] = [:]
    private let lock = NSLock()

    func asset(_ path: String) -> AVURLAsset {
        lock.lock(); defer { lock.unlock() }
        if let a = assets[path] { return a }
        let a = AVURLAsset(url: URL(fileURLWithPath: path), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        assets[path] = a
        return a
    }
    func videoTrack(_ path: String) async -> AVAssetTrack? {
        lock.lock(); if let t = video[path] { lock.unlock(); return t }; lock.unlock()
        let t = try? await asset(path).loadTracks(withMediaType: .video).first
        lock.lock(); video[path] = t ?? nil; lock.unlock()
        return t ?? nil
    }
    func audioTrack(_ path: String) async -> AVAssetTrack? {
        lock.lock(); if let t = audio[path] { lock.unlock(); return t }; lock.unlock()
        let t = try? await asset(path).loadTracks(withMediaType: .audio).first
        lock.lock(); audio[path] = t ?? nil; lock.unlock()
        return t ?? nil
    }
    func forget(_ path: String) { lock.lock(); assets[path] = nil; video[path] = nil; audio[path] = nil; lock.unlock() }
}

struct BuiltTimeline {
    let composition: AVMutableComposition
    let videoComposition: AVMutableVideoComposition?
    let audioMix: AVMutableAudioMix?
    let duration: CMTime
    let warnings: [String]
}

/// How far a clip reaches past its own start/end because of transitions (in timeline frames).
struct ClipExtent { var head = 0; var tail = 0 }

enum TimelineBuilder {
    /// Works out the real length of every transition (limited by the spare footage, "handles", on both sides).
    static func extents(_ seq: Sequence, media: [UUID: Media], warnings: inout [String]) -> [UUID: ClipExtent] {
        var ext: [UUID: ClipExtent] = [:]
        let r = seq.rate
        for kind in [ClipKind.video, .audio] {
            let n = kind == .video ? seq.videoTracks.count : seq.audioTracks.count
            for ti in 0..<n {
                let cs = seq.clips(kind, track: ti).filter(\.enabled)
                for k in 1..<max(1, cs.count) where k < cs.count {
                    let prev = cs[k - 1], cur = cs[k]
                    guard let tr = cur.transitionIn, tr.frames > 1, prev.end == cur.start else { continue }
                    guard let pm = media[prev.mediaID], let cm = media[cur.mediaID] else { continue }
                    let tailAvail = max(0, r.frameFloor((pm.duration - prev.sourceOut(r)) / max(prev.speed, 0.01)) - 1)
                    let headAvail = max(0, r.frameFloor(cur.sourceIn / max(cur.speed, 0.01)))
                    let want = min(tr.frames, prev.duration + (ext[prev.id]?.head ?? 0), cur.duration)
                    var a = min(want - want / 2, tailAvail), b = min(want / 2, headAvail)
                    var extra = want - a - b
                    let a2 = min(tailAvail, a + extra); extra -= a2 - a; a = a2
                    b = min(headAvail, b + extra)
                    if a + b < 2 {
                        if kind == .video { warnings.append("“\(cur.name)”: no spare footage for the transition (trim the clips a little).") }
                        continue
                    }
                    ext[prev.id, default: ClipExtent()].tail = a
                    ext[cur.id, default: ClipExtent()].head = b
                }
            }
        }
        return ext
    }

    static func build(_ seq: Sequence, media: [UUID: Media], renderSize: CGSize? = nil, highQuality: Bool = false) async -> BuiltTimeline {
        let comp = AVMutableComposition()
        var warnings: [String] = []
        let r = seq.rate
        let ext = extents(seq, media: media, warnings: &warnings)
        let seqSize = CGSize(width: seq.width, height: seq.height)
        func srcTime(_ s: Double) -> CMTime { CMTime(seconds: max(0, s), preferredTimescale: 90000) }

        // ---- video
        var trackIDs: [UUID: CMPersistentTrackID] = [:]   // clip → composition track
        var placed: [(clip: Clip, start: Int, end: Int)] = []
        for (vi, _) in seq.videoTracks.enumerated() {
            let cs = seq.clips(.video, track: vi).filter(\.enabled)
            if cs.isEmpty { continue }
            var ab: [AVMutableCompositionTrack] = []
            for (k, c) in cs.enumerated() {
                guard let m = media[c.mediaID], m.hasVideo else { continue }
                guard let at = await AssetCache.shared.videoTrack(m.path) else { warnings.append("“\(m.name)” is offline (drive not connected?)."); continue }
                let slot = k % 2
                while ab.count <= slot {
                    guard let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { break }
                    ab.append(t)
                }
                guard slot < ab.count else { continue }
                let t = ab[slot]
                let e = ext[c.id] ?? ClipExtent()
                let start = c.start - e.head, frames = c.duration + e.head + e.tail
                let srcStart = c.sourceIn - r.seconds(e.head) * c.speed
                let srcDur = min(r.seconds(frames) * c.speed, max(0.01, m.duration - max(0, srcStart)))
                let at0 = r.time(start)
                let trackEnd = t.timeRange.end
                if CMTimeCompare(at0, trackEnd) > 0 { t.insertEmptyTimeRange(CMTimeRange(start: trackEnd, end: at0)) }
                do {
                    try t.insertTimeRange(CMTimeRange(start: srcTime(srcStart), duration: srcTime(srcDur)), of: at, at: at0)
                    let insertedDur = srcTime(srcDur)
                    if abs(c.speed - 1) > 0.001 || CMTimeCompare(insertedDur, r.time(frames)) != 0 {
                        t.scaleTimeRange(CMTimeRange(start: at0, duration: insertedDur), toDuration: r.time(frames))
                    }
                    trackIDs[c.id] = t.trackID
                    placed.append((c, start, start + frames))
                    LiveStore.shared.set(c.id, LiveStore.Entry(grade: c.grade.withBase(m.exposureOffset), input: m.input, motion: c.motion, rotation: m.rotation))
                } catch {
                    warnings.append("“\(m.name)”: \(error.localizedDescription)")
                }
            }
        }

        // ---- audio
        let anySolo = seq.audioTracks.contains(where: \.solo)
        var params: [AVMutableAudioMixInputParameters] = []
        func lin(_ db: Double) -> Float { Float(pow(10, db / 20)) }
        for (ai, tr) in seq.audioTracks.enumerated() {
            if tr.muted || (anySolo && !tr.solo) { continue }
            let cs = seq.clips(.audio, track: ai).filter(\.enabled)
            if cs.isEmpty { continue }
            var ab: [(AVMutableCompositionTrack, AVMutableAudioMixInputParameters)] = []
            for (k, c) in cs.enumerated() {
                guard let m = media[c.mediaID], m.hasAudio, let at = await AssetCache.shared.audioTrack(m.path) else { continue }
                let slot = k % 2
                while ab.count <= slot {
                    guard let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { break }
                    let p = AVMutableAudioMixInputParameters(track: t)
                    ab.append((t, p)); params.append(p)
                }
                guard slot < ab.count else { continue }
                let (t, p) = ab[slot]
                let e = ext[c.id] ?? ClipExtent()
                let start = c.start - e.head, frames = c.duration + e.head + e.tail
                let srcStart = c.sourceIn - r.seconds(e.head) * c.speed
                let srcDur = min(r.seconds(frames) * c.speed, max(0.01, m.duration - max(0, srcStart)))
                let at0 = r.time(start)
                let trackEnd = t.timeRange.end
                if CMTimeCompare(at0, trackEnd) > 0 { t.insertEmptyTimeRange(CMTimeRange(start: trackEnd, end: at0)) }
                do {
                    try t.insertTimeRange(CMTimeRange(start: srcTime(srcStart), duration: srcTime(srcDur)), of: at, at: at0)
                    if abs(c.speed - 1) > 0.001 { t.scaleTimeRange(CMTimeRange(start: at0, duration: srcTime(srcDur)), toDuration: r.time(frames)) }
                } catch { continue }
                let v = lin(c.gainDB + tr.volumeDB + seq.masterDB)
                let fadeIn = max(e.head * 2, c.fadeInFrames), fadeOut = max(e.tail * 2, c.fadeOutFrames)
                if fadeIn > 0 {
                    p.setVolumeRamp(fromStartVolume: 0, toEndVolume: v, timeRange: CMTimeRange(start: at0, duration: r.time(min(fadeIn, frames))))
                } else { p.setVolume(v, at: at0) }
                if fadeOut > 0 {
                    let fo = min(fadeOut, frames - min(fadeIn, frames))
                    if fo > 0 { p.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: r.time(start + frames - fo), duration: r.time(fo))) }
                }
            }
        }

        // ---- instructions (contiguous, covering the whole timeline)
        let compEnd = comp.duration
        let total = min(max(seq.duration, placed.map(\.end).max() ?? 0), r.frameFloor(compEnd.seconds) + 1)
        var instructions: [FFInstruction] = []
        if total > 0 {
            var cuts = Set<Int>([0, total])
            for p in placed { cuts.insert(max(0, p.start)); cuts.insert(min(total, p.end)) }
            let bounds = cuts.sorted()
            for i in 0..<(bounds.count - 1) {
                let f0 = bounds[i], f1 = bounds[i + 1]
                if f1 <= f0 { continue }
                var layers: [LayerSpec] = []
                for (vi, tr) in seq.videoTracks.enumerated() where !tr.hidden {
                    let act = placed.filter { $0.clip.track == vi && $0.start <= f0 && $0.end > f0 }.sorted { $0.clip.start < $1.clip.start }
                    guard let first = act.first, let tid = trackIDs[first.clip.id], let fm = media[first.clip.mediaID] else { continue }
                    let a = RenderSource(trackID: tid, clipID: first.clip.id, entry: .init(grade: first.clip.grade.withBase(fm.exposureOffset), input: fm.input, motion: first.clip.motion, rotation: fm.rotation))
                    if act.count >= 2, let tid2 = trackIDs[act[1].clip.id], let m2 = media[act[1].clip.mediaID] {
                        let inc = act[1].clip
                        let b = RenderSource(trackID: tid2, clipID: inc.id, entry: .init(grade: inc.grade.withBase(m2.exposureOffset), input: m2.input, motion: inc.motion, rotation: m2.rotation))
                        let ts = act[1].start, te = first.end
                        layers.append(LayerSpec(a: a, b: b, transition: inc.transitionIn?.kind ?? .crossDissolve, tStart: r.time(ts), tEnd: r.time(te)))
                    } else {
                        layers.append(LayerSpec(a: a))
                    }
                }
                let t0 = r.time(f0), t1 = i == bounds.count - 2 ? compEnd : CMTimeMinimum(r.time(f1), compEnd)
                if CMTimeCompare(t1, t0) <= 0 { continue }
                instructions.append(FFInstruction(range: CMTimeRange(start: t0, end: t1), layers: layers, sequenceSize: seqSize))
            }
        }

        var vc: AVMutableVideoComposition? = nil
        if !instructions.isEmpty && !comp.tracks(withMediaType: .video).isEmpty {
            let v = AVMutableVideoComposition()
            v.customVideoCompositorClass = highQuality ? FFCompositorHQ.self : FFCompositor.self
            v.frameDuration = CMTime(value: CMTimeValue(r.den), timescale: r.num)
            v.renderSize = renderSize ?? seqSize
            v.instructions = instructions
            vc = v
        }
        var mix: AVMutableAudioMix? = nil
        if !params.isEmpty { let m = AVMutableAudioMix(); m.inputParameters = params; mix = m }
        return BuiltTimeline(composition: comp, videoComposition: vc, audioMix: mix, duration: comp.duration, warnings: warnings)
    }
}
