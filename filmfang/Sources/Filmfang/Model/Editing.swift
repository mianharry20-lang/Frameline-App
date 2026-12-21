import Foundation

/// Timeline edits (pure functions on a Sequence, so they are easy to test).
extension Sequence {
    func linked(_ ids: Set<UUID>) -> Set<UUID> {
        let links = Set(clips.filter { ids.contains($0.id) }.compactMap(\.link))
        return ids.union(clips.filter { $0.link != nil && links.contains($0.link!) }.map(\.id))
    }

    /// Cuts a hole [a, b) on a track: clips inside go, clips across the edges are trimmed or split (overwrite edit).
    mutating func clearSpace(_ kind: ClipKind, track: Int, from a: Int, to b: Int, except: Set<UUID> = [], media: [UUID: Media] = [:]) {
        guard b > a else { return }
        var out: [Clip] = []
        for c in clips {
            guard c.kind == kind, c.track == track, !except.contains(c.id), c.start < b, c.end > a else { out.append(c); continue }
            if c.start >= a && c.end <= b { continue }   // fully covered
            if c.start < a {
                var left = c
                left.duration = a - c.start
                out.append(left)
            }
            if c.end > b {
                var right = c
                right.id = c.start < a ? UUID() : c.id
                let cut = b - c.start
                right.start = b
                right.duration = c.end - b
                right.sourceIn = c.sourceIn + rate.seconds(cut) * c.speed
                right.transitionIn = nil
                if c.start < a { right.link = nil }
                out.append(right)
            }
        }
        clips = out
    }

    /// Opens a gap of `frames` at `frame` on every unlocked track (insert edit).
    mutating func rippleInsert(at frame: Int, frames: Int) {
        guard frames > 0 else { return }
        split(at: frame)
        for i in clips.indices where clips[i].start >= frame && !isLocked(clips[i]) { clips[i].start += frames }
        for i in markers.indices where markers[i].frame >= frame { markers[i].frame += frames }
    }

    func isLocked(_ c: Clip) -> Bool {
        c.kind == .video ? (videoTracks.indices.contains(c.track) && videoTracks[c.track].locked) : (audioTracks.indices.contains(c.track) && audioTracks[c.track].locked)
    }

    /// Puts a piece of a file on the timeline (video on `vTrack`, its sound on `aTrack`, linked).
    @discardableResult
    mutating func place(_ m: Media, from srcIn: Double, to srcOut: Double, at frame: Int, vTrack: Int = 0, aTrack: Int = 0, overwrite: Bool) -> [UUID] {
        let dur = max(1, rate.frame(srcOut - srcIn))
        if !overwrite { rippleInsert(at: frame, frames: dur) }
        let link = (m.hasVideo && m.hasAudio) ? UUID() : nil
        var ids: [UUID] = []
        let name = m.name
        if m.hasVideo {
            while videoTracks.count <= vTrack { videoTracks.append(Track(name: "V\(videoTracks.count + 1)")) }
            clearSpace(.video, track: vTrack, from: frame, to: frame + dur)
            let c = Clip(mediaID: m.id, kind: .video, track: vTrack, start: frame, duration: dur, sourceIn: srcIn, link: link, name: name)
            clips.append(c); ids.append(c.id)
        }
        if m.hasAudio {
            while audioTracks.count <= aTrack { audioTracks.append(Track(name: "A\(audioTracks.count + 1)")) }
            clearSpace(.audio, track: aTrack, from: frame, to: frame + dur)
            let c = Clip(mediaID: m.id, kind: .audio, track: aTrack, start: frame, duration: dur, sourceIn: srcIn, link: link, name: name)
            clips.append(c); ids.append(c.id)
        }
        return ids
    }

    /// Razor: cuts clips at `frame` (only `ids` if given). Linked video/audio halves stay linked to each other.
    mutating func split(at frame: Int, only ids: Set<UUID>? = nil) {
        var newLinks: [UUID: UUID] = [:]
        var added: [Clip] = []
        for i in clips.indices {
            let c = clips[i]
            guard c.start < frame, c.end > frame, ids?.contains(c.id) ?? true, !isLocked(c) else { continue }
            var right = c
            right.id = UUID()
            right.start = frame
            right.duration = c.end - frame
            right.sourceIn = c.sourceIn + rate.seconds(frame - c.start) * c.speed
            right.transitionIn = nil
            if let l = c.link { if newLinks[l] == nil { newLinks[l] = UUID() }; right.link = newLinks[l] }
            clips[i].duration = frame - c.start
            added.append(right)
        }
        clips += added
    }

    /// Deletes clips. Ripple closes the gaps they leave (only where no other clip is in the way).
    mutating func delete(_ ids: Set<UUID>, ripple: Bool) {
        let gone = clips.filter { ids.contains($0.id) }
        clips.removeAll { ids.contains($0.id) }
        guard ripple, !gone.isEmpty else { return }
        // merged time ranges that were removed, right to left
        var ranges: [(Int, Int)] = []
        for g in gone.sorted(by: { $0.start < $1.start }) {
            if let l = ranges.last, g.start <= l.1 { ranges[ranges.count - 1].1 = max(l.1, g.end) } else { ranges.append((g.start, g.end)) }
        }
        for (a, b) in ranges.reversed() {
            if clips.contains(where: { $0.start < b && $0.end > a }) { continue }
            let shift = b - a
            for i in clips.indices where clips[i].start >= b && !isLocked(clips[i]) { clips[i].start -= shift }
            for i in markers.indices where markers[i].frame >= b { markers[i].frame -= shift }
        }
    }

    /// Removes an empty gap on all tracks at `frame` (right-click "Ripple delete gap").
    mutating func closeGap(at frame: Int) {
        guard clips.allSatisfy({ !($0.start <= frame && $0.end > frame) }) else { return }
        let prevEnd = clips.filter { $0.end <= frame }.map(\.end).max() ?? 0
        guard let next = clips.filter({ $0.start > frame }).map(\.start).min() else { return }
        let shift = next - prevEnd
        for i in clips.indices where clips[i].start >= next { clips[i].start -= shift }
    }

    /// Moves clips (and their linked partners) in time; clips of `trackKind` also move `trackDelta` tracks
    /// (+ = up for video, down for audio). Overwrites what is underneath, like other editors.
    mutating func move(_ ids: Set<UUID>, by delta: Int, tracks trackDelta: Int = 0, trackKind: ClipKind? = nil) {
        let all = linked(ids)
        let moving = clips.filter { all.contains($0.id) }
        guard !moving.isEmpty else { return }
        let minStart = moving.map(\.start).min() ?? 0
        let d = max(-minStart, delta)
        var moved: [Clip] = []
        for var c in moving {
            c.start += d
            if trackDelta != 0, c.kind == trackKind {
                let maxT = (c.kind == .video ? videoTracks.count : audioTracks.count) - 1
                c.track = min(maxT, max(0, c.track + trackDelta))
            }
            if d != 0 || trackDelta != 0 { c.transitionIn = nil }
            moved.append(c)
        }
        clips.removeAll { all.contains($0.id) }
        for c in moved { clearSpace(c.kind, track: c.track, from: c.start, to: c.end) }
        clips += moved
    }

    /// Trims a clip edge by `delta` frames (+ = later). Stops at the file's ends and at neighbouring clips.
    mutating func trim(_ id: UUID, head: Bool, by delta: Int, media: [UUID: Media]) {
        guard let c = clips.first(where: { $0.id == id }) else { return }
        let group = linked([id])
        var d = delta
        for gid in group {
            guard let g = clips.first(where: { $0.id == gid }), let m = media[g.mediaID] else { continue }
            let neighbours = clips.filter { $0.kind == g.kind && $0.track == g.track && $0.id != g.id }
            if head {
                let minD = -rate.frameFloor(g.sourceIn / g.speed)                 // can't go before the file start
                let prevEnd = neighbours.filter { $0.end <= g.start }.map(\.end).max() ?? 0
                d = max(d, minD, prevEnd - g.start)
                d = min(d, g.duration - 1)
            } else {
                let avail = rate.frameFloor((m.duration - g.sourceOut(rate)) / g.speed)
                let nextStart = neighbours.filter { $0.start >= g.end }.map(\.start).min() ?? Int.max / 4
                d = min(d, avail, nextStart - g.end)
                d = max(d, -(g.duration - 1))
            }
        }
        _ = c
        for i in clips.indices where group.contains(clips[i].id) {
            if head {
                clips[i].start += d
                clips[i].duration -= d
                clips[i].sourceIn += rate.seconds(d) * clips[i].speed
                if d != 0 { clips[i].transitionIn = nil }
            } else {
                clips[i].duration += d
            }
        }
    }

    /// Adds a transition on the cut at the start of `clipID` (and a sound cross-fade on its linked audio).
    mutating func addTransition(_ t: Transition, at clipID: UUID) {
        guard let c = clips.first(where: { $0.id == clipID }) else { return }
        for gid in linked([clipID]) {
            guard let i = clips.firstIndex(where: { $0.id == gid }) else { continue }
            let g = clips[i]
            let hasPrev = clips.contains { $0.kind == g.kind && $0.track == g.track && $0.end == g.start && $0.id != g.id }
            if hasPrev || gid == c.id { clips[i].transitionIn = t }
        }
    }

    /// The clip that starts at (or nearest to) a cut on a track, for applying transitions by position.
    func clipStarting(near frame: Int, kind: ClipKind, track: Int, within: Int) -> Clip? {
        clips.filter { $0.kind == kind && $0.track == track && abs($0.start - frame) <= within && $0.start > 0 }
            .min { abs($0.start - frame) < abs($1.start - frame) }
    }

    /// Snap a frame to the nearest clip edge / marker / playhead within `threshold` frames.
    func snap(_ frame: Int, threshold: Int, extra: [Int] = [], excluding: Set<UUID> = []) -> Int {
        var pts = clips.filter { !excluding.contains($0.id) }.flatMap { [$0.start, $0.end] }
        pts += markers.map(\.frame) + extra + [0]
        guard let best = pts.min(by: { abs($0 - frame) < abs($1 - frame) }), abs(best - frame) <= threshold else { return frame }
        return best
    }

    /// Video size for a new sequence made from a clip: the clip's own shape (portrait stays portrait).
    static func make(from m: Media, name: String) -> Sequence {
        var s = Sequence(name: name)
        if m.hasVideo, m.displayWidth > 0 {
            s.width = m.displayWidth; s.height = m.displayHeight
        }
        s.rate = m.hasVideo ? m.rate : .r25
        return s
    }
}
