import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif
import AVFoundation

extension AppState {
    // MARK: import (linked, never copied)

    #if os(macOS)
    func importPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.message = "Choose videos or folders. Nothing is copied: Filmfang edits the files where they are (NAS, SSD, card)."
        p.prompt = "Import"
        guard p.runModal() == .OK else { return }
        importURLs(p.urls)
    }
    #endif

    func importURLs(_ urls: [URL], bin: String? = nil) {
        var files: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let f = en?.nextObject() as? URL { if MediaProbe.isMedia(f) { files.append(f) } }
            } else if MediaProbe.isMedia(u) { files.append(u) }
        }
        let known = Set(project.media.map(\.path))
        files = files.filter { !known.contains($0.path) }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard !files.isEmpty else { status = "Nothing new to import."; return }
        busy = "Reading \(files.count) file(s)…"; progress = 0
        Task {
            var added: [Media] = []
            var errors: [String] = []
            for (i, f) in files.enumerated() {
                do {
                    var m = try await MediaProbe.probe(f)
                    m.bin = bin ?? (project.bins.first ?? "Footage")
                    added.append(m)
                } catch { errors.append(error.localizedDescription) }
                progress = Double(i + 1) / Double(files.count)
                busy = "Reading \(i + 1) of \(files.count) file(s)…"
            }
            busy = nil
            guard !added.isEmpty else { status = errors.first ?? "Could not read those files."; return }
            edit("Import") { p in p.media += added }
            selectedMedia = Set(added.map(\.id))
            if seq == nil, let first = added.first(where: \.hasVideo) ?? added.first { newSequence(from: first) }
            let logs = added.filter { $0.input.isLog }.count, portraits = added.filter(\.isPortrait).count
            #if os(macOS)
            var msg = "Added \(added.count) file(s) (linked, not copied)."
            #else
            var msg = "Added \(added.count) clip(s)."
            #endif
            if logs > 0 { msg += " \(logs) log clip(s) are shown as normal Rec.709 automatically." }
            if portraits > 0 { msg += " \(portraits) portrait clip(s)." }
            if !errors.isEmpty { msg += " \(errors.count) could not be read: \(errors[0])" }
            status = msg
        }
    }

    func newSequence(from m: Media? = nil, name: String? = nil) {
        let base = m ?? (selectedMedia.first.flatMap { media($0) })
        var s = base.map { Sequence.make(from: $0, name: name ?? "Sequence \(project.sequences.count + 1)") } ?? Sequence(name: name ?? "Sequence \(project.sequences.count + 1)")
        if base == nil { s.width = 3840; s.height = 2160 }
        edit("New sequence") { p in p.sequences.append(s); p.activeSequence = s.id }
        playhead = 0
        status = "New sequence \(s.width)×\(s.height) \(s.rate.label) fps\(s.isPortrait ? " (portrait)" : "")."
    }

    func setSequenceFormat(width: Int, height: Int, rate: Rational) {
        editSeq("Sequence settings") { s in s.width = width; s.height = height; s.rate = rate }
    }

    func setInput(_ input: ColorInput?, for ids: Set<UUID>) {
        edit("Input colour") { p in for i in p.media.indices where ids.contains(p.media[i].id) { p.media[i].inputOverride = input } }
    }
    func setRotation(_ deg: Int?, for ids: Set<UUID>) {
        edit("Rotation") { p in for i in p.media.indices where ids.contains(p.media[i].id) { p.media[i].rotationOverride = deg } }
    }
    #if os(macOS)
    func relink(_ id: UUID) {
        guard let m = media(id) else { return }
        let p = NSOpenPanel()
        p.message = "Where is “\(m.name)” now?"
        p.allowedContentTypes = []
        guard p.runModal() == .OK, let u = p.url else { return }
        AssetCache.shared.forget(m.path)
        edit("Relink") { pr in if let i = pr.media.firstIndex(where: { $0.id == id }) { pr.media[i].path = u.path } }
    }
    #endif
    func removeMedia(_ ids: Set<UUID>) {
        edit("Remove from project") { p in
            p.media.removeAll { ids.contains($0.id) }
            for i in p.sequences.indices { p.sequences[i].clips.removeAll { ids.contains($0.mediaID) } }
        }
        selectedMedia.subtract(ids)
    }

    // MARK: source monitor

    func loadSource(_ id: UUID) {
        guard let m = media(id) else { return }
        sourceMediaID = id; sourceIn = nil; sourceOut = nil
        let item = AVPlayerItem(asset: AssetCache.shared.asset(m.path))
        if m.input.isLog || m.rotationOverride != nil {
            // show log footage converted (and rotated as chosen) in the source monitor too
            var s = Sequence.make(from: m, name: "src")
            s.clips = [Clip(mediaID: m.id, kind: .video, track: 0, start: 0, duration: max(1, s.rate.frame(m.duration)), sourceIn: 0)]
            Task {
                let b = await TimelineBuilder.build(s, media: [m.id: m], renderSize: CGSize(width: max(64, s.width / 2 / 2 * 2), height: max(64, s.height / 2 / 2 * 2)))
                let it = AVPlayerItem(asset: AssetCache.shared.asset(m.path))
                if b.videoComposition != nil {
                    let ci = AVPlayerItem(asset: b.composition); ci.videoComposition = b.videoComposition
                    sourcePlayer.replaceCurrentItem(with: ci)
                } else { sourcePlayer.replaceCurrentItem(with: it) }
            }
        } else {
            sourcePlayer.replaceCurrentItem(with: item)
        }
    }
    var sourceTime: Double { sourcePlayer.currentTime().seconds.isFinite ? sourcePlayer.currentTime().seconds : 0 }
    func markSourceIn() { sourceIn = sourceTime; if let o = sourceOut, o <= sourceTime { sourceOut = nil } }
    func markSourceOut() { sourceOut = sourceTime; if let i = sourceIn, i >= sourceTime { sourceIn = nil } }

    /// Insert (",") or Overwrite (".") the source clip's In–Out at the playhead.
    func editFromSource(overwrite: Bool) {
        guard let id = sourceMediaID ?? selectedMedia.first, let m = media(id) else { status = "Open a clip in the Source monitor first."; return }
        if seq == nil { newSequence(from: m) }
        let a = sourceIn ?? 0, b = sourceOut ?? m.duration
        guard b - a > 0.04 else { return }
        var ids: [UUID] = []
        editSeq(overwrite ? "Overwrite" : "Insert") { s in ids = s.place(m, from: a, to: b, at: playhead, overwrite: overwrite) }
        selectedClips = Set(ids)
        seek(playhead + rate.frame(b - a))
    }
    func appendToTimeline(_ ids: [UUID]) {
        for id in ids {
            guard let m = media(id) else { continue }
            if seq == nil { newSequence(from: m) }
            let end = seq?.duration ?? 0
            editSeq("Add to timeline") { s in s.place(m, from: 0, to: m.duration, at: end, overwrite: true) }
        }
    }
    func dropMedia(_ id: UUID, at frame: Int, vTrack: Int, insert: Bool) {
        guard let m = media(id) else { return }
        if seq == nil { newSequence(from: m) }
        let a = (sourceMediaID == id ? sourceIn : nil) ?? 0
        let b = (sourceMediaID == id ? sourceOut : nil) ?? m.duration
        var ids: [UUID] = []
        editSeq(insert ? "Insert" : "Overwrite") { s in ids = s.place(m, from: a, to: b, at: max(0, frame), vTrack: vTrack, aTrack: min(vTrack, s.audioTracks.count - 1), overwrite: !insert) }
        selectedClips = Set(ids)
    }

    // MARK: timeline editing

    func razorAtPlayhead() {
        let sel = selectedClips.isEmpty ? nil : seq?.linked(selectedClips)
        editSeq("Add edit") { s in s.split(at: playhead, only: sel) }
    }
    func razor(clip id: UUID, at frame: Int) {
        guard let s = seq else { return }
        editSeq("Razor") { $0.split(at: frame, only: s.linked([id])) }
    }
    func deleteSelected(ripple: Bool) {
        guard let s = seq, !selectedClips.isEmpty else { return }
        let ids = s.linked(selectedClips)
        editSeq(ripple ? "Ripple delete" : "Delete") { $0.delete(ids, ripple: ripple) }
        selectedClips = []
    }
    func moveSelected(by d: Int, tracks: Int = 0, kind: ClipKind? = nil) {
        guard !selectedClips.isEmpty else { return }
        let ids = selectedClips
        editSeq("Move") { $0.move(ids, by: d, tracks: tracks, trackKind: kind) }
    }
    func trim(_ id: UUID, head: Bool, by d: Int) {
        let mm = mediaMap
        editSeq("Trim", coalesce: true) { $0.trim(id, head: head, by: d, media: mm) }
    }
    func toggleEnabled() {
        let ids = seq?.linked(selectedClips) ?? []
        editSeq("Enable/disable") { s in for i in s.clips.indices where ids.contains(s.clips[i].id) { s.clips[i].enabled.toggle() } }
    }
    func unlinkSelected() {
        let ids = selectedClips
        editSeq("Unlink") { s in for i in s.clips.indices where ids.contains(s.clips[i].id) { s.clips[i].link = nil } }
    }
    func setSpeed(_ sp: Double) {
        guard let s = seq else { return }
        let ids = s.linked(selectedClips)
        let mm = mediaMap
        editSeq("Speed") { s in
            for i in s.clips.indices where ids.contains(s.clips[i].id) {
                let c = s.clips[i]
                let srcLen = s.rate.seconds(c.duration) * c.speed
                let maxLen = (mm[c.mediaID]?.duration ?? srcLen) - c.sourceIn
                s.clips[i].speed = sp
                s.clips[i].duration = max(1, s.rate.frame(min(srcLen, maxLen) / sp))
            }
        }
    }
    /// Applies a transition on the cut nearest the playhead (or at the selected clip's start).
    func applyTransition(_ kind: TransitionKind? = nil, frames: Int? = nil) {
        guard let s = seq else { return }
        let t = Transition(kind: kind ?? defaultTransition.kind, frames: frames ?? defaultTransition.frames)
        var target: Clip? = selectedClip.flatMap { c in s.clips.contains { $0.kind == c.kind && $0.track == c.track && $0.end == c.start } ? c : nil }
        if target == nil {
            for vi in 0..<s.videoTracks.count { if let c = s.clipStarting(near: playhead, kind: .video, track: vi, within: Int(s.rate.fps)) { target = c; break } }
        }
        guard let c = target else { status = "Put the playhead on a cut between two clips."; return }
        editSeq("Transition") { $0.addTransition(t, at: c.id) }
        status = "\(t.kind.name) added (\(String(format: "%.1f", s.rate.seconds(t.frames))) s)."
    }
    func addTransition(_ kind: TransitionKind, near frame: Int, track: Int) {
        guard let s = seq, let c = s.clipStarting(near: frame, kind: .video, track: track, within: max(4, Int(40 / zoom))) else { status = "Drop the transition on a cut between two clips."; return }
        editSeq("Transition") { $0.addTransition(Transition(kind: kind, frames: defaultTransition.frames), at: c.id) }
    }
    func removeTransition(_ id: UUID) {
        guard let s = seq else { return }
        let ids = s.linked([id])
        editSeq("Remove transition") { s in for i in s.clips.indices where ids.contains(s.clips[i].id) { s.clips[i].transitionIn = nil } }
    }
    func addMarker() { editSeq("Marker") { s in s.markers.append(Marker(frame: playhead)) } }
    func setTimelineIn() { editSeq("Mark in", rebuild: false) { $0.inPoint = playhead } }
    func setTimelineOut() { editSeq("Mark out", rebuild: false) { $0.outPoint = playhead } }

    func updateClip(_ id: UUID, name: String = "Clip settings", rebuild: Bool = false, _ f: (inout Clip) -> Void) {
        editSeq(name, coalesce: true, rebuild: rebuild) { s in if let i = s.index(of: id) { f(&s.clips[i]) } }
    }

    // MARK: colour

    func updateGrade(_ f: (inout Grade) -> Void) {
        guard let c = colorClip else { return }
        updateClip(c.id, name: "Grade") { f(&$0.grade) }
    }
    func updateNode(_ f: (inout GradeNode) -> Void) {
        guard let c = colorClip else { return }
        let nid = selectedNode ?? c.grade.nodes.first?.id
        updateGrade { g in
            if let i = g.nodes.firstIndex(where: { $0.id == nid }) ?? (g.nodes.isEmpty ? nil : 0) { f(&g.nodes[i]) }
        }
    }
    func addNode(lut: Bool = false) {
        var n = GradeNode(name: String(format: "%02d", (colorClip?.grade.nodes.count ?? 0) + 1))
        if lut { n.kind = .lut; n.name = "LUT" }
        updateGrade { $0.nodes.append(n) }
        selectedNode = n.id
    }
    func deleteNode(_ id: UUID) {
        updateGrade { g in g.nodes.removeAll { $0.id == id }; if g.nodes.isEmpty { g.nodes = [GradeNode(name: "01")] } }
        selectedNode = colorClip?.grade.nodes.first?.id
    }
    #if os(macOS)
    func loadLUT() {
        let p = NSOpenPanel()
        p.message = "Choose a .cube LUT (camera LUT, creative look…)"
        p.allowsOtherFileTypes = true
        guard p.runModal() == .OK, let u = p.url else { return }
        addLUT(from: u)
    }
    #endif
    /// Adds a .cube LUT as a node on the clip being graded (a private copy is kept with the projects).
    func addLUT(from u: URL) {
        guard CubeLUT.load(u.path) != nil else { status = "That file is not a .cube LUT Filmfang can read."; return }
        // keep a private copy so the grade still works if the original is moved
        let dir = ProjectStore.folder.appendingPathComponent("LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent(u.lastPathComponent)
        if !FileManager.default.fileExists(atPath: dst.path) { try? FileManager.default.copyItem(at: u, to: dst) }
        let path = FileManager.default.fileExists(atPath: dst.path) ? dst.path : u.path
        ColorEngine.forgetCube(path)
        // one LUT slot (like Premiere's Input LUT): a new LUT replaces the old one
        if colorClip?.grade.nodes.contains(where: { $0.kind == .lut }) == true {
            updateLUT { $0.lutPath = path; $0.name = u.deletingPathExtension().lastPathComponent }
        } else {
            var n = GradeNode(name: u.deletingPathExtension().lastPathComponent)
            n.kind = .lut; n.lutPath = path
            updateGrade { $0.nodes.append(n) }
            selectedNode = n.id
        }
        status = "LUT “\(u.lastPathComponent)” added."
    }
    func copyGrade() { if let g = colorClip?.grade { edit("Copy grade", rebuild: false) { $0.savedGrade = g }; status = "Grade copied." } }
    func pasteGrade(toAll: Bool = false, sameCamera: Bool = false) {
        guard let g = project.savedGrade, let s = seq else { return }
        let base = colorClip
        let cam = base.flatMap { media($0.mediaID)?.camera }
        let ids: Set<UUID> = toAll || sameCamera
            ? Set(s.clips.filter { $0.kind == .video && (!sameCamera || media($0.mediaID)?.camera == cam) }.map(\.id))
            : (selectedClips.isEmpty ? Set([base?.id].compactMap { $0 }) : selectedClips)
        editSeq("Paste grade", rebuild: false) { s in for i in s.clips.indices where ids.contains(s.clips[i].id) && s.clips[i].kind == .video { s.clips[i].grade = g } }
        status = "Grade pasted on \(ids.count) clip(s)."
    }
    func resetGrade() { updateGrade { $0 = Grade() }; selectedNode = colorClip?.grade.nodes.first?.id }
    /// Automatic exposure for log / HLG footage (on by default) for the clip being coloured.
    func setAutoExposure(_ on: Bool) {
        guard let c = colorClip else { return }
        edit(on ? "Auto exposure on" : "Auto exposure off") { p in if let i = p.media.firstIndex(where: { $0.id == c.mediaID }) { p.media[i].useAutoEV = on } }
    }
    /// Puts a built-in look on the clip. Like Premiere's Creative look there is one look slot: choosing another
    /// look replaces the old one instead of stacking.
    func applyLook(_ index: Int) { setLook(index) }

    // MARK: Lumetri-style colour (one Basic correction, one Look, one LUT)
    // The grade is still a chain of nodes inside (Claude's own node and older projects keep working);
    // the Color page just shows it the simple way.

    static let lookNames = Set(Looks.all.map(\.0))
    static func isLook(_ n: GradeNode) -> Bool { n.kind == .correct && lookNames.contains(n.name) }
    /// The node the Basic / Curves / Wheels sections edit: the first plain correction (not a look, not Claude's).
    static func mainIndex(_ g: Grade) -> Int? {
        g.nodes.firstIndex { $0.kind == .correct && $0.name != "Claude" && !isLook($0) }
    }
    var mainNode: GradeNode { colorClip.flatMap { c in Self.mainIndex(c.grade).map { c.grade.nodes[$0] } } ?? GradeNode() }
    var lookNode: GradeNode? { colorClip?.grade.nodes.first(where: Self.isLook) }
    var lutNode: GradeNode? { colorClip?.grade.nodes.first { $0.kind == .lut } }
    /// Other corrections on the clip (Claude's grade, extra nodes from older projects).
    var extraNodes: [GradeNode] {
        guard let g = colorClip?.grade else { return [] }
        let main = Self.mainIndex(g).map { g.nodes[$0].id }
        return g.nodes.filter { $0.kind == .correct && $0.id != main && !Self.isLook($0) }
    }

    func updateMain(_ f: (inout GradeNode) -> Void) {
        updateGrade { g in
            if let i = Self.mainIndex(g) { f(&g.nodes[i]) }
            else { var n = GradeNode(name: "Basic"); f(&n); g.nodes.insert(n, at: 0) }
        }
    }
    func setLook(_ index: Int?) {
        updateGrade { g in
            let at = g.nodes.firstIndex(where: Self.isLook)
            g.nodes.removeAll(where: Self.isLook)
            guard let index, Looks.all.indices.contains(index) else { return }
            var n = GradeNode(name: Looks.all[index].0)
            Looks.all[index].1(&n)
            // after the Basic correction, before a LUT
            let lut = g.nodes.firstIndex { $0.kind == .lut }
            g.nodes.insert(n, at: min(at ?? lut ?? g.nodes.count, g.nodes.count))
        }
        status = index.map { "Look “\(Looks.all[$0].0)” applied." } ?? "Look removed."
    }
    func updateLUT(_ f: (inout GradeNode) -> Void) {
        updateGrade { g in if let i = g.nodes.firstIndex(where: { $0.kind == .lut }) { f(&g.nodes[i]) } }
    }
    func removeLUT() { updateGrade { $0.nodes.removeAll { $0.kind == .lut } } }
    func removeNode(_ id: UUID) {
        updateGrade { g in g.nodes.removeAll { $0.id == id }; if g.nodes.isEmpty { g.nodes = [GradeNode(name: "Basic")] } }
    }
    /// LUTs saved with the projects (each .cube used once is kept there).
    var savedLUTs: [URL] {
        let dir = ProjectStore.folder.appendingPathComponent("LUTs")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "cube" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: culling

    func analyze(_ ids: [UUID]) {
        let todo = ids.compactMap { media($0) }.filter { !cullRunning.contains($0.id) }
        guard !todo.isEmpty else { return }
        cullRunning.formUnion(todo.map(\.id))
        let settings = cullSettings
        Task {
            // several clips at once (the Mac decodes a few videos in parallel); every frame of each is checked
            let width = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
            var next = 0, done = 0
            await withTaskGroup(of: (Int, CullResult?, String?).self) { group in
                func add() {
                    guard next < todo.count else { return }
                    let i = next, m = todo[i]; next += 1
                    group.addTask {
                        do { return (i, try await VideoCull.analyze(m, settings: settings, keepWhole: m.keepWhole), nil) }
                        catch { return (i, nil, "\(m.name): \(error.localizedDescription)") }
                    }
                }
                for _ in 0..<width { add() }
                while let res = await group.next() {
                    let (i, r, err) = res
                    let m = todo[i]
                    if let r { edit("Analyse", rebuild: false) { p in if let k = p.media.firstIndex(where: { $0.id == m.id }) { p.media[k].cull = r } } }
                    if let err { status = err }
                    cullRunning.remove(m.id)
                    done += 1
                    if err == nil, todo.count > 1 { status = "Checking every frame… \(done) of \(todo.count) clips" }
                    add()
                }
            }

            let all = todo.compactMap { media($0.id)?.cull }
            let keep = all.reduce(0) { $0 + $1.keepSeconds }, total = todo.reduce(0) { $0 + $1.duration }
            status = String(format: "Analysed %d clip(s): keeping %.0f s of %.0f s (%.0f%%).", todo.count, keep, total, total > 0 ? keep / total * 100 : 0)
        }
    }
    /// Puts only the good parts of the chosen clips on a timeline, one after another.
    func sendGoodParts(_ ids: [UUID], newSequence makeNew: Bool) {
        let clips = ids.compactMap { media($0) }.filter { $0.cull != nil }
        guard let first = clips.first else { status = "Analyse the clips first."; return }
        if makeNew || seq == nil { newSequence(from: first, name: "Selects \(project.sequences.count + 1)") }
        var n = 0
        editSeq("Add good parts") { s in
            var at = s.duration
            for m in clips {
                for seg in m.cull!.segments where seg.good {
                    s.place(m, from: seg.start, to: min(seg.end, m.duration), at: at, overwrite: true)
                    at += max(1, s.rate.frame(min(seg.end, m.duration) - seg.start)); n += 1
                }
            }
        }
        page = .edit
        status = "Added \(n) good part(s) to “\(seq?.name ?? "")”."
    }
    /// "Keep whole" switch for a clip (nikah, dua, speeches): nil = automatic.
    func setKeepWhole(_ id: UUID, _ v: Bool?) {
        edit("Keep whole", rebuild: false) { p in if let i = p.media.firstIndex(where: { $0.id == id }) { p.media[i].keepWhole = v } }
        analyze([id])
    }
    func resetCull(_ id: UUID) { edit("Clear analysis", rebuild: false) { p in if let i = p.media.firstIndex(where: { $0.id == id }) { p.media[i].cull = nil } } }
    func toggleSegment(_ mediaID: UUID, _ index: Int) {
        edit("Keep/drop part", rebuild: false) { p in
            guard let i = p.media.firstIndex(where: { $0.id == mediaID }), p.media[i].cull?.segments.indices.contains(index) == true else { return }
            p.media[i].cull!.segments[index].good.toggle()
            p.media[i].cull!.edited = true        // the editor's decision: never redone automatically
        }
    }

    // MARK: export

    func export(_ preset: ExportPreset, to url: URL, inOutOnly: Bool) {
        guard let s = seq else { return }
        let job = ExportJob(name: url.lastPathComponent, url: url)
        exportJobs.append(job)
        let range: ClosedRange<Int>? = inOutOnly ? { if let a = s.inPoint, let b = s.outPoint, b > a { return a...b }; return nil }() : nil
        let mm = mediaMap
        Task { @MainActor in
            @MainActor func update(_ f: (inout ExportJob) -> Void) { if let i = exportJobs.firstIndex(where: { $0.id == job.id }) { f(&exportJobs[i]) } }
            update { $0.state = "Rendering" }
            do {
                try await Exporter.export(s, media: mm, preset: preset, to: url, range: range) { p in
                    Task { @MainActor in update { $0.progress = p } }
                }
                update { $0.state = "Done"; $0.done = true; $0.progress = 1 }
                status = "Exported \(url.lastPathComponent)."
            } catch {
                update { $0.state = error.localizedDescription; $0.failed = true }
            }
            pushLive()
        }
    }
}
