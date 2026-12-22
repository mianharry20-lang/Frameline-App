import Foundation
import SwiftUI
import AVFoundation
import Combine

enum Page: String, CaseIterable, Identifiable {
    case media = "Media", cut = "Cull", edit = "Edit", color = "Color", audio = "Audio", deliver = "Deliver"
    var id: String { rawValue }
    /// Names as in Premiere Pro.
    var title: String {
        switch self {
        case .media: return "Import"
        case .cut: return "Cull"
        case .edit: return "Edit"
        case .color: return "Color"
        case .audio: return "Audio"
        case .deliver: return "Export"
        }
    }
    /// The editor's pages (culling is its own app: Shotfang).
    static let editorPages: [Page] = [.media, .edit, .audio, .color, .deliver]
    var icon: String {
        switch self {
        case .media: return "photo.on.rectangle.angled"
        case .cut: return "scissors"
        case .edit: return "film.stack"
        case .color: return "circle.lefthalf.filled"
        case .audio: return "waveform"
        case .deliver: return "paperplane"
        }
    }
    var hint: String {
        switch self {
        case .media: return "Import and organise footage"
        case .cut: return "AI culling: keep the good parts"
        case .edit: return "Timeline editing"
        case .color: return "Colour (Lumetri style: basic, creative, curves, wheels)"
        case .audio: return "Audio mixer"
        case .deliver: return "Export"
        }
    }
}

enum PreviewQuality: String, CaseIterable, Identifiable {
    case full = "Full", half = "1/2", quarter = "1/4"
    var id: String { rawValue }
    var factor: Double { self == .full ? 1 : (self == .half ? 0.5 : 0.25) }
}

enum EditTool: String { case select, razor }

@MainActor
final class AppState: ObservableObject {
    @Published var project = Project()
    @Published var projectURL: URL? = nil
    @Published var page: Page = .edit
    @Published var selectedMedia: Set<UUID> = []
    @Published var selectedClips: Set<UUID> = []
    @Published var selectedNode: UUID? = nil
    @Published var playhead: Int = 0
    @Published var isPlaying = false
    @Published var tool: EditTool = .select
    @Published var snapping = true
    @Published var zoom: Double = 6          // points per frame (timeline)
    @Published var previewQuality: PreviewQuality = .half
    @Published var status: String = ""
    @Published var showClaude = false
    @Published var warnings: [String] = []
    @Published var busy: String? = nil
    @Published var progress: Double = 0
    @Published var cullSettings = CullSettings()
    @Published var cullRunning: Set<UUID> = []
    @Published var exportJobs: [ExportJob] = []
    @Published var scopeKind: ScopeKind = .waveform
    @Published var scopeImage: CGImage? = nil
    @Published var defaultTransition = Transition(kind: .crossDissolve, frames: 25)

    // Source monitor
    @Published var sourceMediaID: UUID? = nil
    @Published var sourceIn: Double? = nil
    @Published var sourceOut: Double? = nil
    let sourcePlayer = AVPlayer()
    let player = AVPlayer()

    private var undoStack: [(String, Project)] = []
    private var redoStack: [(String, Project)] = []
    private var lastUndoName = "", lastUndoTime = Date.distantPast
    private var saveTask: Task<Void, Never>? = nil
    private var updateTask: Task<Void, Never>? = nil      // exposure and culling redone for a project from an older version
    private var buildTask: Task<Void, Never>? = nil
    private var timeObserver: Any? = nil
    private var buildVersion = 0
    private var shuttle: Float = 0
    private var videoOutput: AVPlayerItemVideoOutput? = nil
    private var scopeTask: Task<Void, Never>? = nil

    struct ExportJob: Identifiable {
        let id = UUID()
        var name: String
        var url: URL
        var progress: Double = 0
        var state: String = "Waiting"
        var done = false
        var failed = false
    }

    init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 50), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                let playing = self.player.rate != 0
                if playing != self.isPlaying { self.isPlaying = playing; if !playing { self.updateScopes() } }
                if playing { self.playhead = self.seq.map { $0.rate.frameFloor(t.seconds) } ?? 0 }
            }
        }
    }

    // MARK: sequence access

    var seqIndex: Int? {
        guard let id = project.activeSequence else { return project.sequences.isEmpty ? nil : 0 }
        return project.sequences.firstIndex { $0.id == id } ?? (project.sequences.isEmpty ? nil : 0)
    }
    var seq: Sequence? {
        get { seqIndex.map { project.sequences[$0] } }
    }
    var mediaMap: [UUID: Media] { Dictionary(uniqueKeysWithValues: project.media.map { ($0.id, $0) }) }
    func media(_ id: UUID) -> Media? { project.media.first { $0.id == id } }
    var rate: Rational { seq?.rate ?? .r25 }
    var selectedClip: Clip? {
        guard let s = seq else { return nil }
        let vids = s.clips.filter { selectedClips.contains($0.id) }
        return vids.first { $0.kind == .video } ?? vids.first
    }
    /// The video clip under the playhead on the highest visible track (what the Color page grades).
    var clipAtPlayhead: Clip? {
        guard let s = seq else { return nil }
        for vi in stride(from: s.videoTracks.count - 1, through: 0, by: -1) where !s.videoTracks[vi].hidden {
            if let c = s.clips(.video, track: vi).first(where: { $0.start <= playhead && $0.end > playhead && $0.enabled }) { return c }
        }
        return nil
    }
    var colorClip: Clip? {
        if let c = selectedClip, c.kind == .video { return c }
        return clipAtPlayhead
    }

    // MARK: undo / changes

    /// Every change to the project goes through here: it records undo, saves, and refreshes the picture.
    func edit(_ name: String, coalesce: Bool = false, rebuild: Bool = true, _ change: (inout Project) -> Void) {
        let now = Date()
        if !(coalesce && name == lastUndoName && now.timeIntervalSince(lastUndoTime) < 1.2) {
            undoStack.append((name, project))
            if undoStack.count > 200 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
        lastUndoName = name; lastUndoTime = now
        change(&project)
        afterChange(rebuild: rebuild)
    }
    func editSeq(_ name: String, coalesce: Bool = false, rebuild: Bool = true, _ change: (inout Sequence) -> Void) {
        guard let i = seqIndex else { return }
        edit(name, coalesce: coalesce, rebuild: rebuild) { change(&$0.sequences[i]) }
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoName: String { undoStack.last?.0 ?? "" }
    func undo() {
        guard let u = undoStack.popLast() else { return }
        let (n, p) = u
        redoStack.append((n, project)); project = p; lastUndoName = ""
        status = "Undo \(n)"
        afterChange(rebuild: true)
    }
    func redo() {
        guard let u = redoStack.popLast() else { return }
        let (n, p) = u
        undoStack.append((n, project)); project = p; lastUndoName = ""
        status = "Redo \(n)"
        afterChange(rebuild: true)
    }
    private func afterChange(rebuild: Bool) {
        let ids = Set(seq?.clips.map(\.id) ?? [])
        selectedClips = selectedClips.intersection(ids)
        scheduleSave()
        if rebuild { scheduleBuild() } else { pushLive(); refreshFrame() }
    }

    // MARK: saving

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
    func saveNow() {
        if let i = seqIndex { project.sequences[i].playhead = playhead }
        let url = projectURL ?? ProjectStore.folder.appendingPathComponent(safeName(project.name) + ".filmfang")
        do {
            try ProjectStore.save(project, to: url)
            projectURL = url
            UserDefaults.standard.set(url.path, forKey: "lastProject")
        } catch { status = "Could not save: \(error.localizedDescription)" }
    }
    func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let c = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return c.isEmpty ? "Untitled" : c
    }
    func openLastProject() {
        if let p = UserDefaults.standard.string(forKey: "lastProject"), FileManager.default.fileExists(atPath: p) {
            open(URL(fileURLWithPath: p))
        }
    }
    func open(_ url: URL) {
        do {
            project = try ProjectStore.load(url)
            #if os(iOS)
            // the app's folder moves when iOS updates the app: point copied clips at the current Documents folder
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
            for i in project.media.indices where !project.media[i].isAvailable {
                if let r = project.media[i].path.range(of: "/Documents/") { project.media[i].path = docs + "/" + project.media[i].path[r.upperBound...] }
            }
            #endif
            projectURL = url
            undoStack.removeAll(); redoStack.removeAll()
            playhead = seq?.playhead ?? 0
            UserDefaults.standard.set(url.path, forKey: "lastProject")
            let offline = project.media.filter { !$0.isAvailable }.count
            status = offline > 0 ? "\(offline) file(s) offline: connect the NAS/drive they are on." : "Opened \(project.name)"
            scheduleBuild()
            // AI cull results made with older rules are redone, so a new version never shows the old verdicts
            // (clips whose Keep/Drop the editor changed by hand keep those decisions)
            let stale = project.media.filter { ($0.cull?.engine ?? CullResult.currentEngine) < CullResult.currentEngine && $0.cull?.edited != true }.map(\.id)
            for i in project.media.indices where stale.contains(project.media[i].id) { project.media[i].cull = nil }
            let ready = stale.filter { id in project.media.first { $0.id == id }?.isAvailable == true }
            // exposure first: the culling judges "too dark / too bright" on the corrected picture
            let measure = project.exposureToMeasure.filter(\.isAvailable)
            updateTask?.cancel()
            guard !measure.isEmpty || !ready.isEmpty else { return }
            if !measure.isEmpty { status = "Measuring the exposure of \(measure.count) clip(s) with the new rules…" }
            updateTask = Task {
                if !measure.isEmpty { await measureExposures(measure) }
                guard !Task.isCancelled else { return }
                let todo = ready.filter { media($0)?.cull == nil }          // not the ones culled by hand meanwhile
                if !todo.isEmpty {
                    status = "AI cull has new rules: analysing \(todo.count) clip(s) again…"
                    analyze(todo)
                } else if !measure.isEmpty { status = "Exposure measured again for \(measure.count) clip(s)." }
            }
        } catch { status = "Could not open: \(error.localizedDescription)" }
    }
    /// Measures the automatic exposure (two clips at a time) and saves it, so it is done once per clip.
    private func measureExposures(_ clips: [Media]) async {
        await withTaskGroup(of: (UUID, Double?).self) { group in
            var rest = clips.makeIterator()
            func add() { if let m = rest.next() { group.addTask { (m.id, await MediaProbe.measureExposure(m)) } } }
            add(); add()
            for await (id, ev) in group {
                if Task.isCancelled { break }
                if let ev, let i = project.media.firstIndex(where: { $0.id == id }) {
                    project.media[i].autoEV = ev
                    project.media[i].autoEVRules = Media.currentEVRules
                }
                add()
            }
        }
        guard !Task.isCancelled else { return }
        scheduleSave(); scheduleBuild()
    }
    func newProject(_ name: String) {
        saveNow()
        // never write over another project that has the same name ("Untitled", "Untitled 2", …)
        let base = safeName(name)
        var title = base, n = 2
        while FileManager.default.fileExists(atPath: ProjectStore.folder.appendingPathComponent(title + ".filmfang").path) { title = "\(base) \(n)"; n += 1 }
        project = Project(name: title == base ? name : title)
        projectURL = ProjectStore.folder.appendingPathComponent(title + ".filmfang")
        undoStack.removeAll(); redoStack.removeAll()
        selectedClips = []; selectedMedia = []; playhead = 0
        saveNow(); scheduleBuild()
    }

    // MARK: playback

    func scheduleBuild() {
        buildTask?.cancel()
        buildVersion += 1
        let v = buildVersion
        buildTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, !Task.isCancelled, let s = self.seq else {
                if self?.seq == nil { self?.player.replaceCurrentItem(with: nil) }
                return
            }
            let q = self.previewQuality.factor
            let size = CGSize(width: max(64, (Double(s.width) * q / 2).rounded() * 2), height: max(64, (Double(s.height) * q / 2).rounded() * 2))
            let built = await TimelineBuilder.build(s, media: self.mediaMap, renderSize: size)
            guard v == self.buildVersion else { return }
            self.warnings = built.warnings
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.videoComposition
            item.audioMix = built.audioMix
            let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            item.add(out)
            self.videoOutput = out
            let wasPlaying = self.player.rate != 0
            let rate = self.player.rate
            self.player.replaceCurrentItem(with: item)
            await self.player.seek(to: s.rate.time(self.playhead), toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { self.player.rate = rate }
            self.updateScopes()
        }
    }
    /// Copies clip looks into the live store (what the compositor reads every frame).
    func pushLive() {
        guard let s = seq else { return }
        for c in s.clips where c.kind == .video {
            guard let m = media(c.mediaID) else { continue }
            LiveStore.shared.set(c.id, .init(grade: c.grade.withBase(m.exposureOffset), input: m.input, motion: c.motion, rotation: m.rotation))
        }
    }
    /// Re-draws the current frame after a grade/motion change without rebuilding the timeline.
    func refreshFrame() {
        guard let item = player.currentItem, let vc = item.videoComposition else { return }
        if player.rate == 0 {
            item.videoComposition = vc.mutableCopy() as? AVVideoComposition
            player.seek(to: rate.time(playhead), toleranceBefore: .zero, toleranceAfter: .zero)
            updateScopes()
        }
    }
    func togglePlay() {
        if player.rate != 0 { player.pause(); shuttle = 0; return }
        if let s = seq, playhead >= s.duration - 1 { seek(0) }
        player.play()
    }
    func seek(_ frame: Int) {
        let f = max(0, min(frame, max(0, (seq?.duration ?? 0))))
        playhead = f
        player.seek(to: rate.time(f), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateScopes() }
        }
    }
    func step(_ frames: Int) { player.pause(); seek(playhead + frames) }
    /// J / K / L shuttle like other editors: L faster forward, J faster back, K stop.
    func shuttleKey(_ k: Character) {
        switch k {
        case "k": player.pause(); shuttle = 0
        case "l": shuttle = shuttle <= 0 ? 1 : min(8, shuttle * 2); player.rate = shuttle
        case "j": shuttle = shuttle >= 0 ? -1 : max(-8, shuttle * 2); player.rate = shuttle
        default: break
        }
    }
    func goToEdit(_ dir: Int) {
        guard let s = seq else { return }
        let pts = s.editPoints
        if dir > 0 { if let n = pts.first(where: { $0 > playhead }) { seek(n) } }
        else { if let p = pts.last(where: { $0 < playhead }) { seek(p) } }
    }

    // MARK: scopes

    func updateScopes() {
        guard page == .color else { return }
        scopeTask?.cancel()
        scopeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let self, !Task.isCancelled, let out = self.videoOutput else { return }
            let t = self.player.currentTime()
            guard let pb = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? out.copyPixelBuffer(forItemTime: CMTimeAdd(t, CMTime(value: 1, timescale: 100)), itemTimeForDisplay: nil) else { return }
            let ci = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
            guard let cg = FFCompositor.ciContext.createCGImage(ci, from: ci.extent) else { return }
            let kind = self.scopeKind
            let img = await Task.detached { Scopes.render(kind, from: cg) }.value
            self.scopeImage = img
        }
    }
}
