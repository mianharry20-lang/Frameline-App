import SwiftUI
import CoreImage
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers
import Combine

enum Module: String { case library, cull, develop }
enum Tool: String { case none, crop, spot, mask, wb }

struct LibraryFilter: Equatable {
    var text = ""
    var minRating = 0
    var flag = 0            // 0 all, 1 picks, 2 unflagged, 3 hide rejected, 4 rejected
    var label = ""
    var source = "all"      // all, picks, edited, last, raw, vc, or collection UUID
    var keyword = ""
}

struct LibraryCounts {
    var all = 0, picks = 0, edited = 0, raw = 0, vc = 0
    var culled = 0, keepers = 0, grouped = 0, blur = 0, eyes = 0, exposure = 0
    var rejects = 0, shake = 0
    var keywords: [String: Int] = [:]
}

enum SortOrder: String, CaseIterable { case captured = "Capture time", imported = "Import order", name = "File name", rating = "Rating", edited = "Edit time" }

@MainActor
final class AppState: ObservableObject {
    // library
    @Published var library: Library?
    @Published var needsLibraryChoice = false
    /// Libraries opened before, newest first (paths). The Home screen and the Libraries panel list them.
    @Published var recentLibraries: [String] = UserDefaults.standard.stringArray(forKey: "recentLibraries") ?? []
    @Published var licenseState: License.State = .missing
    /// The free trial while Editwise is not activated (nil once it is).
    @Published var trial: Trial.Status?
    /// The activation sheet, opened from the trial bar ("Enter keys").
    @Published var showActivation = false
    /// Editwise may be used: activated, or inside the 7-day trial.
    var unlocked: Bool { licenseState == .valid || trial?.phase == .active }
    private var trialTimer: Timer?
    @Published var appearance: AppearanceMode = .current {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "appearance")
            #if os(macOS)
            NSApp.appearance = appearance.nsAppearance
            #endif
        }
    }
    @Published var module: Module = Edition.isCull ? .cull : .library
    @Published var filter = LibraryFilter()
    @Published var sort: SortOrder = .captured
    @Published var selection: Set<UUID> = []
    @Published var activeID: UUID?
    @Published var gridSize: Double = 190
    // develop
    @Published var settings = DevelopSettings() { didSet { if settings != oldValue { scheduleRender() } } }
    @Published var history: [HistoryStep] = []
    @Published var historyIndex = 0
    @Published var tool: Tool = .none { didSet { toolChanged(oldValue) } }
    @Published var zoom: Double? = nil            // nil = fit, 1 = 100 %
    @Published var pan = CGPoint(x: 0.5, y: 0.5)  // centre of the view, output-normalised
    @Published var before = false { didSet { scheduleRender() } }
    @Published var split = false { didSet { scheduleRender() } }
    @Published var clipping = false
    @Published var showMaskOverlay = false { didSet { scheduleRender() } }
    @Published var selectedMask: UUID? { didSet { scheduleRender() } }
    @Published var selectedSpot: UUID?
    @Published var maskCreate: MaskKind?
    @Published var peoplePicker: [PersonInfo]?     // people found, while the People mask picker is open
    @Published var brushSize: Double = 0.04
    @Published var brushFlow: Double = 0.8
    @Published var brushErase = false
    @Published var spotSize: Double = 0.02
    @Published var spotHeal = true
    @Published var displayImage: CIImage?
    /// True while a smaller preview stands in for the full-size picture (zoomed in, full size still rendering):
    /// the canvas then scales it smoothly instead of showing pixel blocks.
    @Published var displayIsPreview = false
    @Published var beforeImage: CIImage?
    @Published var histogram = Engine.Histogram()
    @Published var previewSettings: DevelopSettings? = nil { didSet { scheduleRender() } }
    @Published var loading = false
    @Published var busyMessage: String?
    @Published var toast: String?
    @Published var showExport = false
    @Published var showRetouch = false
    @Published var showCameraSync = false
    @Published var showProofing = false
    @Published var showImportPicks = false
    @Published var album: Album.Design? { didSet { if album == nil { refreshAlbums() } } }
    @Published var albums: [Album.Design] = []
    @Published var showHelp = false
    @Published var showSlideshow = false
    @Published var groupDialog: GroupDialog?
    @Published var hoverPixel: String = ""
    @Published var showCull = false
    @Published var showClaudeConnect = false
    #if os(macOS)
    @Published var claudeConnected = ClaudeDesktopConfig.isConnected()
    #else
    @Published var claudeConnected = false
    #endif
    @Published var showShortcuts = false
    /// Studio branding: the first-start question, and the welcome screen at every start
    @Published var showBranding = false
    @Published var splashQuote: String? = nil
    @Published var brandVersion = 0
    @Published var recordingShortcut: String?               // action id waiting for a key press
    #if os(macOS)
    @Published var recordedShortcut: (id: String, shortcut: Shortcut)?
    #endif
    struct VisibleKey: Equatable { var lib: ObjectIdentifier; var revision: Int; var filter: LibraryFilter; var sort: SortOrder }
    private var visibleCache: (key: VisibleKey, list: [Photo])?
    private var countsCache: (key: ObjectIdentifier, revision: Int, counts: LibraryCounts)?
    @Published var surveyIDs: [UUID]?           // Survey view: photos shown side by side (nil = normal grid)
    @Published var surveyGroup: Int?            // set when reviewing an AI Cull group
    @Published var cullProgress: CullProgress?
    var cullJob: CullJob?

    enum GroupDialog: Identifiable { case copy, sync, newPreset; var id: Int { hashValue } }

    @Published var balancing = 0              // photos still being balanced
    var clipboard: [String: Any]?
    var previousSettings: DevelopSettings?
    var cropBackup: DevelopSettings?
    private(set) var proxy: CIImage?            // ≈2560 px working image
    private var full: CIImage?                  // full resolution (loaded for zoom)
    private var renderQueued = false
    private var fullBakeGen = 0                 // newest full-resolution render (older ones are dropped)
    private var histoTask: Task<Void, Never>?
    private var libSink: AnyCancellable?
    private var keyMonitor: Any?
    private let engine = Engine.shared

    init() {
        gridSize = UserDefaults.standard.double(forKey: "gridSize").nonZero ?? 190
        if let raw = UserDefaults.standard.string(forKey: "sort"), let s = SortOrder(rawValue: raw) { sort = s }
        // nothing opens (library, Claude bridge, tests) until Editwise is activated on this Mac
        licenseState = LicenseStore.current().0
        #if os(iOS)
        // The iPhone build is installed by the owner from Xcode (not sold): no trial lock. A version for sale
        // would get its own licence through the App Store.
        licenseState = .valid
        #endif
        if licenseState != .valid {
            // not activated: the free trial runs the full app for 7 days, then the window locks
            let t = Trial.current()
            trial = t
            guard t.phase == .active else { return }
            watchTrial()
        }
        start()
    }

    /// While the trial runs, checks every 20 minutes whether it has ended (the app may stay open for days).
    private func watchTrial() {
        trialTimer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.licenseState == .valid { self.trialTimer?.invalidate(); return }
                let t = Trial.current()
                if t.phase == .ended { self.library?.saveNow(); self.trialTimer?.invalidate() }
                self.trial = t
            }
        }
    }

    /// Called once the license is checked (at launch, or right after activating).
    func activated() {
        licenseState = LicenseStore.current().0
        if licenseState == .valid { trial = nil; showActivation = false; trialTimer?.invalidate(); start() }
    }

    private var started = false
    private func start() {
        guard !started else { return }
        started = true
        #if os(macOS)
        if Branding.splashOn && !Branding.automated { splashQuote = Branding.nextQuote() }
        else { Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 800_000_000); self?.askBrandingIfNeeded() } }
        #endif
        #if os(macOS)
        UpdateCheck.autoCheck(state: self)  // at most once a day, silent unless a new version is out
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { OldCopies.check() }   // the Downloads copy makes it show twice
        #endif
        engine.warmUp()                     // compile the GPU effects in the background, so the first edit is quick
        #if os(iOS)
        openLibrary(LibraryLocations.phone)     // the app's folder moves when iOS updates the app: never a stored path
        #else
        // the last library opens again; after Close Library (or the first time) the Home screen shows instead
        if let path = UserDefaults.standard.string(forKey: "libraryPath") {
            openLibrary(URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.library?.saveNow(); ClaudeBridge.shared.stop() }
        }
        // local bridge for the Claude desktop app connector (127.0.0.1 only, secret in a private file).
        // Only runs while Editwise is connected to Claude: otherwise nothing listens at all.
        ClaudeBridge.shared.state = self
        ClaudeDesktopConfig.migrateFromOldName()   // a Claude connection made with Bildfang keeps working in Editwise
        if !["-SBHPathSelfTest", "-SBHCullTest", "-SBHKeyTest", "-SBHPerfTest", "-SBHFullTest"].contains(where: CommandLine.arguments.contains)
            && ClaudePairing.stored() != nil && licenseState == .valid && !Edition.isCull {
            ClaudeBridge.shared.start(state: self)
        }
        #endif
        if let i = CommandLine.arguments.firstIndex(of: "-SBHOpenPhoto"), i + 1 < CommandLine.arguments.count {
            let name = CommandLine.arguments[i + 1]
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self, let p = self.photos.first(where: { $0.name == name }) else { return }
                self.setActive(p.id); self.setModule(.develop)
            }
        }
        if CommandLine.arguments.contains("-SBHDevelop") {
            Task { @MainActor [weak self] in self?.setModule(.develop) }
        }
        if CommandLine.arguments.contains("-SBHSurvey") {          // build-machine screenshot of the Survey view
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self else { return }
                let ids = self.visible.prefix(4).map(\.id)
                self.selection = Set(ids)
                self.startSurvey(Array(ids))
            }
        }
        #if os(macOS)
        if let i = CommandLine.arguments.firstIndex(of: "-SBHPerfTest"), i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 500_000_000); self?.runPerfSelfTest(path) }
        }
        if CommandLine.arguments.contains("-SBHKeyTest") {
            Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 1_500_000_000); self?.runKeySelfTest() }
        }
        if CommandLine.arguments.contains("-SBHFullTest") {
            Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 1_500_000_000); self?.runFullSelfTest() }
        }
        if CommandLine.arguments.contains("-SBHShortcuts") {
            Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 1_500_000_000); self?.showShortcuts = true }
        }
        #endif
        if CommandLine.arguments.contains("-SBHCullTest") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.runCullSelfTest()
            }
        }
        if CommandLine.arguments.contains("-SBHPathSelfTest") {
            Task { @MainActor [weak self] in self?.runPathSelfTest() }
        }
        #if os(macOS)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.handleKey(e) ? nil : e
        }
        #endif
    }

    // MARK: library
    func openLibrary(_ url: URL) {
        if let cur = library, cur.root.standardizedFileURL == url.standardizedFileURL { return }
        library?.saveNow()                                   // switching: the open library is saved first
        do {
            let lib = try Library(root: url)
            library = lib
            libSink = lib.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            UserDefaults.standard.set(url.path, forKey: "libraryPath")
            rememberLibrary(url.path)
            needsLibraryChoice = false
            if splashQuote == nil { Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 600_000_000); self?.askBrandingIfNeeded() } }
            let last = UserDefaults.standard.string(forKey: "activeID").flatMap(UUID.init(uuidString:))
            setActive(lib.photo(last)?.id ?? visible.first?.id)
        } catch {
            needsLibraryChoice = true
            flash("Cannot open library: \(error.localizedDescription)")
        }
    }

    /// Close Library: everything on screen goes away (the library itself stays on disk and can be opened again).
    func closeLibrary() {
        guard let lib = library, busyMessage == nil, cullProgress == nil else {
            if library != nil { flash("Wait until the current job has finished, then close the library.") }
            return
        }
        lib.saveNow()
        // The Close button and the menu that asked live inside the library screen: let them finish before that
        // screen goes away (removing a view while its own menu or button is still handling the click crashes).
        DispatchQueue.main.async { [weak self] in
            guard let self, self.library === lib else { return }
            if self.module == .develop { self.module = Edition.isCull ? .cull : .library }
            self.surveyIDs = nil
            self.setActive(nil)
            self.selection = []
            self.visibleCache = nil
            self.libSink = nil
            self.library = nil
            UserDefaults.standard.removeObject(forKey: "libraryPath")
            UserDefaults.standard.removeObject(forKey: "activeID")
            self.flash("Library “\(lib.root.lastPathComponent)” closed. Open it again from the Libraries list.")
        }
    }

    func rememberLibrary(_ path0: String) {
        let path = URL(fileURLWithPath: path0).standardizedFileURL.path
        recentLibraries.removeAll { URL(fileURLWithPath: $0).standardizedFileURL.path == path }
        recentLibraries.insert(path, at: 0)
        if recentLibraries.count > 20 { recentLibraries.removeLast(recentLibraries.count - 20) }
        UserDefaults.standard.set(recentLibraries, forKey: "recentLibraries")
    }
    func forgetLibrary(_ path: String) {
        recentLibraries.removeAll { $0 == path }
        UserDefaults.standard.set(recentLibraries, forKey: "recentLibraries")
    }

    #if os(macOS)
    /// New Library: a new, empty library folder (name and place chosen by the user).
    func newLibraryPanel() {
        let p = NSSavePanel()
        p.title = "New Library"
        p.message = "Name the new library (e.g. the client or the event). Photos you import go into it."
        p.nameFieldStringValue = "New Library"
        p.prompt = "Create"
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let u = p.url else { return }
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        openLibrary(u)
    }
    /// Open Library: any library folder made before.
    func openLibraryPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Open"
        p.message = "Choose a library folder"
        if p.runModal() == .OK, let u = p.url { openLibrary(u) }
    }
    #endif

    #if os(macOS)
    /// One click to Lightroom Classic: the selected photos, or all picks when nothing is selected.
    /// Import to Lightroom: the selected photos (or all picks) are first moved into a "Selected" folder where they
    /// are, so the keepers sit apart from the rest, then go into Lightroom Classic (or Lightroom) in one click.
    func sendToLightroom(classic: Bool = true) {
        guard let lib = library else { return }
        let chosen = selection.isEmpty ? lib.photos.filter { $0.flag == 1 } : lib.photos.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { flash("Select photos or flag picks first (P)."); return }
        guard busyMessage == nil else { return }
        let move = UserDefaults.standard.object(forKey: "lr.moveSelected") as? Bool ?? true
        let files = chosen.map { lib.url(for: $0) }
        let ids = chosen.map(\.id)
        if move { busyMessage = "Moving \(files.count) photo\(files.count == 1 ? "" : "s") into “Selected”…" }
        Task.detached(priority: .userInitiated) {
            let result: (moved: [String: String], failed: Int) = move ? LightroomLink.moveIntoSelected(files) : ([:], 0)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.busyMessage = nil
                guard let lib = self.library else { return }
                self.finishSendToLightroom(lib, ids.compactMap { lib.photo($0) }, moved: move ? result : nil, classic: classic)
            }
        }
    }

    private func finishSendToLightroom(_ lib: Library, _ chosen0: [Photo], moved result: (moved: [String: String], failed: Int)?, classic: Bool) {
        var chosen = chosen0
        if let result {
            let moved = result.moved, failed = result.failed
            for p in chosen {
                guard let to = moved[lib.url(for: p).path] else { continue }
                lib.update(p.id) { ph in
                    if ph.linked != nil { ph.linked = to }
                    else if let rel = to.range(of: lib.originals.path + "/").map({ String(to[$0.upperBound...]) }) { ph.file = rel }
                }
            }
            lib.saveNow()
            chosen = chosen.compactMap { lib.photo($0.id) }
            if failed > 0 { flash("\(failed) photos could not be moved into “Selected” (read-only drive?): they are sent from where they are.") }
        }
        if !classic {
            do { flash(try LightroomLink.sendToLightroomCloud(chosen.map { lib.url(for: $0) })) } catch { flash(error.localizedDescription) }
            return
        }
        let items = chosen.map { LightroomLink.Item(path: lib.url(for: $0).path, flag: $0.flag, stars: $0.rating) }
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
        do { flash(try LightroomLink.send(items, collection: "\(lib.root.lastPathComponent) – \(appDisplayName) picks \(date)")) }
        catch { flash(error.localizedDescription) }
    }
    #endif

    var photos: [Photo] { library?.photos ?? [] }

    /// The photos the grid shows. Filtering and sorting run once per change (not on every redraw), which keeps
    /// libraries with tens of thousands of photos smooth.
    var visible: [Photo] {
        guard let lib = library else { return [] }
        let key = VisibleKey(lib: ObjectIdentifier(lib), revision: lib.revision, filter: filter, sort: sort)
        if let c = visibleCache, c.key == key { return c.list }
        let list = computeVisible(lib)
        visibleCache = (key, list)
        return list
    }

    private func computeVisible(_ lib: Library) -> [Photo] {
        let f = filter, t = f.text.lowercased()
        let lastSet = f.source == "last" ? Set(lib.lastImport) : []
        let collectionSet: Set<UUID>? = UUID(uuidString: f.source).flatMap { cid in lib.collections.first { $0.id == cid }.map { Set($0.photoIDs) } }
        var list = lib.photos.filter { p in
            switch f.source {
            case "picks": if p.flag != 1 { return false }
            case "edited": if !p.edited { return false }
            case "last": if !lastSet.contains(p.id) { return false }
            case "raw": if !p.isRaw { return false }
            case "vc": if p.virtualCopy == nil { return false }
            case "cull-best": if p.cull?.keeper != true { return false }
            case "cull-blur": if p.cull?.issues.contains("blur") != true { return false }
            case "cull-eyes": if p.cull?.issues.contains("eyes") != true { return false }
            case "cull-exposure": if !(p.cull?.issues.contains("dark") == true || p.cull?.issues.contains("bright") == true) { return false }
            case "cull-groups": if (p.cull?.group ?? 0) == 0 { return false }
            case "cull-shake": if p.cull?.issues.contains("shake") != true { return false }
            case "cull-none": if p.cull != nil { return false }
            case "rejects": if p.flag != -1 { return false }
            case "all": break
            case let k where k.hasPrefix("person:"):
                let pid = String(k.dropFirst(7))
                if p.faces?.contains(where: { $0.person == pid }) != true { return false }
            default:
                if let set = collectionSet, !set.contains(p.id) { return false }
            }
            switch f.flag {
            case 1: if p.flag != 1 { return false }
            case 2: if p.flag != 0 { return false }
            case 3: if p.flag == -1 { return false }
            case 4: if p.flag != -1 { return false }
            default: break
            }
            if p.rating < f.minRating { return false }
            if !f.label.isEmpty && p.label != f.label { return false }
            if !f.keyword.isEmpty && !p.keywords.contains(f.keyword) { return false }
            if !t.isEmpty {
                let hay = ([p.name, p.caption, p.exif.camera, p.exif.lens] + p.keywords).joined(separator: " ").lowercased()
                if !hay.contains(t) { return false }
            }
            return true
        }
        switch sort {
        case .captured: list.sort { ($0.captured, $0.name) < ($1.captured, $1.name) }
        case .imported: list.sort { $0.imported < $1.imported }
        case .name: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .rating: list.sort { $0.rating != $1.rating ? $0.rating > $1.rating : $0.captured < $1.captured }
        case .edited: list.sort { $0.modified > $1.modified }
        }
        if f.source == "cull-groups" {
            // review similar shots side by side: group by group, best first
            list.sort { a, b in
                let ga = a.cull?.group ?? 0, gb = b.cull?.group ?? 0
                if ga != gb { return ga < gb }
                return (a.cull?.score ?? 0) > (b.cull?.score ?? 0)
            }
        }
        return list
    }

    var active: Photo? { library?.photo(activeID) }

    /// Sidebar numbers, counted in one pass and only when the library changes.
    var counts: LibraryCounts {
        guard let lib = library else { return LibraryCounts() }
        if let c = countsCache, c.key == ObjectIdentifier(lib), c.revision == lib.revision { return c.counts }
        var n = LibraryCounts()
        var kw: [String: Int] = [:]
        for p in lib.photos {
            n.all += 1
            if p.flag == 1 { n.picks += 1 }
            if p.flag == -1 { n.rejects += 1 }
            if p.edited { n.edited += 1 }
            if p.isRaw { n.raw += 1 }
            if p.virtualCopy != nil { n.vc += 1 }
            for k in p.keywords { kw[k, default: 0] += 1 }
            if let c = p.cull {
                n.culled += 1
                if c.keeper { n.keepers += 1 }
                if c.group > 0 { n.grouped += 1 }
                if c.issues.contains("blur") { n.blur += 1 }
                if c.issues.contains("eyes") { n.eyes += 1 }
                if c.issues.contains("shake") { n.shake += 1 }
                if c.issues.contains("dark") || c.issues.contains("bright") { n.exposure += 1 }
            }
        }
        n.keywords = kw
        countsCache = (ObjectIdentifier(lib), lib.revision, n)
        return n
    }

    func setActive(_ id: UUID?, keepSelection: Bool = false) {
        guard id != activeID || proxy == nil else { return }
        if let cur = active, cur.edited { previousSettings = cur.settings }
        if tool == .crop { tool = .none }
        activeID = id
        if !keepSelection { selection = id.map { [$0] } ?? [] }
        if let id { UserDefaults.standard.set(id.uuidString, forKey: "activeID") }
        zoom = nil; before = false; split = false; selectedMask = nil; selectedSpot = nil; maskCreate = nil; peoplePicker = nil
        proxy = nil; full = nil; displayImage = nil; beforeImage = nil; asShotKelvin = nil
        fullBakeGen += 1; bakeNext = nil
        guard let lib = library, let p = active else { settings = DevelopSettings(); history = []; return }
        settings = p.settings
        history = lib.history(for: p.id)
        if history.isEmpty { history = [HistoryStep(label: "Import", settings: p.settings)] }
        historyIndex = history.count - 1
        if module == .develop { loadSource() }
    }

    func loadSource() {
        guard let lib = library, let p = active, proxy == nil else { return }
        let url = lib.url(for: p), s = settings, id = p.id
        loading = true
        Task.detached(priority: .userInitiated) {
            let img = Engine.shared.source(url: url, isRaw: p.isRaw, maxPixels: DeviceProfile.shared.proxyPixels, settings: s)
            let kelvin = p.isRaw ? Engine.shared.asShotKelvin(url: url) : nil
            await MainActor.run {
                guard self.activeID == id else { return }
                self.loading = false
                self.asShotKelvin = kelvin
                if img == nil {
                    self.flash(p.linked != nil
                        ? "Could not open \(p.name) – is its folder (NAS or disk) connected? \(URL(fileURLWithPath: p.linked!).deletingLastPathComponent().path)"
                        : "Could not open \(p.name) – is the file still in the library folder?")
                }
                self.proxy = img
                self.render()
            }
        }
    }
    private func loadFull() {
        guard let lib = library, let p = active, full == nil else { return }
        let url = lib.url(for: p), s = settings, id = p.id
        loading = true
        Task.detached(priority: .userInitiated) {
            let img = Engine.shared.source(url: url, isRaw: p.isRaw, maxPixels: nil, settings: s)
            await MainActor.run {
                guard self.activeID == id else { return }
                self.loading = false; self.full = img; self.render()
            }
        }
    }

    func step(_ d: Int) {
        if module == .library, let ids = surveyIDs, !ids.isEmpty {
            let i = ids.firstIndex { $0 == activeID } ?? 0
            setActive(ids[(i + d + ids.count) % ids.count], keepSelection: true)
            return
        }
        let v = visible
        guard !v.isEmpty else { return }
        let i = v.firstIndex { $0.id == activeID } ?? 0
        setActive(v[max(0, min(v.count - 1, i + d))].id)
    }

    func setModule(_ m: Module) {
        if m == .develop && active == nil { if let f = visible.first { setActive(f.id) } else { flash("Import a photo first"); return } }
        if module == .develop && m != .develop { tool = .none }
        if m == .cull && module != .cull && surveyIDs != nil { endSurvey() }
        module = m
        if m == .develop { loadSource(); render() }
    }

    // MARK: rendering
    var fullScaleOfProxy: Double {
        guard let p = active, let px = proxy else { return 1 }
        return Double(max(px.extent.width, px.extent.height)) / Double(max(p.width, p.height, 1))
    }
    var workingImage: CIImage? { needsFull ? (full ?? proxy) : proxy }
    /// Full-size pixels are needed when zoomed in, or when a tight crop leaves the quick preview too small
    /// to fill the screen sharply (it would otherwise be enlarged into blocks).
    var needsFull: Bool {
        if (zoom ?? 0) >= 0.5 { return true }
        guard let px = proxy, let a = active, max(a.width, a.height) > Int(max(px.extent.width, px.extent.height)) + 8 else { return false }
        let g = Geometry(settings, width: Double(px.extent.width), height: Double(px.extent.height), cropMode: tool == .crop)
        return max(g.outSize.width, g.outSize.height) < 1800
    }
    var outputSize: CGSize {
        guard let src = workingImage else { return CGSize(width: 3, height: 2) }
        return Geometry(settings, width: Double(src.extent.width), height: Double(src.extent.height), cropMode: tool == .crop).outSize
    }
    var geometry: Geometry? {
        guard let src = proxy else { return nil }
        return Geometry(settings, width: Double(src.extent.width), height: Double(src.extent.height), cropMode: tool == .crop)
    }

    func scheduleRender() {
        guard !renderQueued else { return }
        renderQueued = true
        Task { @MainActor [weak self] in self?.renderQueued = false; self?.render() }
    }
    func render() {
        guard module == .develop, let lib = library, let p = active else { return }
        if needsFull && full == nil { loadFull() }
        guard let src = workingImage else { if proxy == nil { loadSource() }; return }
        var o = Engine.Options()
        o.cropMode = tool == .crop
        o.maskDir = lib.masksDir
        o.fullScale = Double(max(src.extent.width, src.extent.height)) / Double(max(p.width, p.height, 1))
        o.showMask = (tool == .mask && showMaskOverlay) ? selectedMask : nil
        o.hdr = AppState.screenHasHDR
        let s = previewSettings ?? settings
        let out = engine.output(src, s, o)
        lastRendered = out
        fullBakeGen += 1
        let gen = fullBakeGen, hdr = o.hdr
        let isFull = full != nil && src === full
        // The screen only ever draws a finished picture. Every edit is rendered here, off the main thread, on a
        // low-priority GPU context, newest request first; a heavy edit (AI masks, full-size RAW) can then
        // never hold up the Mac's own screen drawing, which is what froze and restarted the Mac before.
        #if os(macOS)
        let scr = Double(NSScreen.main?.backingScaleFactor ?? 2)
        #else
        let scr = 3.0
        #endif
        let screenLong = max(1200, Double(max(canvasSize.width, canvasSize.height)) * scr)
        var jobs: [BakeJob] = []
        var bo = o; bo.before = true; bo.showMask = nil
        let wantBefore = before || split
        if isFull, let px = proxy {
            var po = o; po.fullScale = fullScaleOfProxy
            var pb = bo; pb.fullScale = fullScaleOfProxy
            let quickBefore = wantBefore ? engine.output(px, s, pb) : nil
            jobs.append(BakeJob(main: engine.output(px, s, po), before: quickBefore, maxLong: screenLong, preview: true))
            // full size only once the slider is let go
            // (on a MacBook Air / when the Mac is hot or short of memory, at most a size it can take)
            if previewSettings == nil {
                let cap = DeviceProfile.shared.fullRenderLong
                let big = Double(max(out.extent.width, out.extent.height))
                jobs.append(BakeJob(main: out, before: quickBefore, maxLong: cap, preview: cap.map { big > $0 * 1.05 } ?? false))
            }
        } else {
            jobs.append(BakeJob(main: out, before: wantBefore ? engine.output(src, s, bo) : nil, maxLong: screenLong,
                                preview: needsFull && !isFull))
        }
        if !wantBefore { beforeImage = nil }
        bake(jobs, gen: gen, hdr: hdr)
        scheduleHistogram(out)
    }
    /// The newest edit as a live Core Image recipe (for the self-test; the screen never draws this directly).
    var lastRendered: CIImage?
    var bakeIdle: Bool { !baking && bakeNext == nil }
    struct BakeJob { var main: CIImage; var before: CIImage?; var maxLong: Double?; var preview: Bool }
    private var baking = false
    private var bakeNext: (jobs: [BakeJob], gen: Int, hdr: Bool)?
    /// Renders the screen pictures one request at a time; a newer request replaces any that are still waiting.
    private func bake(_ jobs: [BakeJob], gen: Int, hdr: Bool) {
        if baking { bakeNext = (jobs, gen, hdr); return }
        guard !jobs.isEmpty else { return }
        baking = true
        if displayImage == nil || jobs.count > 1 { loading = true }
        Task.detached(priority: .userInitiated) { [weak self] in
            for job in jobs {
                let m = AppState.bakeOne(job.main, maxLong: job.maxLong, hdr: hdr)
                let b = job.before.flatMap { AppState.bakeOne($0, maxLong: job.maxLong, hdr: hdr) }
                let stop: Bool = await MainActor.run { [weak self] in
                    guard let self else { return true }
                    if self.fullBakeGen != gen { return true }     // a newer edit came in: drop the rest
                    if let m { self.displayImage = m; self.displayIsPreview = job.preview }
                    self.beforeImage = b
                    return false
                }
                if stop { break }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.baking = false
                if let n = self.bakeNext { self.bakeNext = nil; self.bake(n.jobs, gen: n.gen, hdr: n.hdr) }
                else if self.full != nil || !self.needsFull { self.loading = false }   // else the full-size file is still loading
            }
        }
    }
    nonisolated static func bakeOne(_ img: CIImage, maxLong: Double?, hdr: Bool) -> CIImage? {
        autoreleasepool {
            let e = Engine.shared
            var src = img
            let ext0 = img.extent
            guard ext0.width > 0, ext0.height > 0, ext0.width.isFinite, ext0.height.isFinite else { return nil }
            if let m = maxLong, Double(max(ext0.width, ext0.height)) > m {
                let k = m / Double(max(ext0.width, ext0.height))
                src = img.samplingLinear().transformed(by: CGAffineTransform(scaleX: k, y: k))
            }
            let ext = src.extent.integral
            guard let cg = e.background.createCGImage(src, from: ext, format: hdr ? .RGBAh : .RGBA8,
                                                      colorSpace: hdr ? e.linearSRGB : e.p3) else { return nil }
            return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: ext.minX, y: ext.minY))
        }
    }

    private func scheduleHistogram(_ img: CIImage) {
        histoTask?.cancel()
        histoTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 70_000_000)
            if Task.isCancelled { return }
            let h = await Task.detached(priority: .utility) { Engine.shared.histogram(img) }.value
            if Task.isCancelled { return }
            self?.histogram = h
        }
    }

    // MARK: edits & history
    func commit(_ label: String) {
        guard let lib = library, let id = activeID else { return }
        if history.isEmpty { history = [HistoryStep(label: "Import", settings: DevelopSettings())] }
        if historyIndex < history.count - 1 { history.removeSubrange((historyIndex + 1)...) }
        if history.last?.settings == settings && label != "Snapshot" { return }
        history.append(HistoryStep(label: label, settings: settings))
        historyIndex = history.count - 1
        let s = settings
        lib.update(id) { $0.settings = s }
        lib.saveHistory(history, for: id)
    }
    func gotoHistory(_ i: Int) {
        guard i >= 0, i < history.count, let lib = library, let id = activeID else { return }
        historyIndex = i
        settings = history[i].settings
        let s = settings
        lib.update(id) { $0.settings = s }
    }
    func undo() { if historyIndex > 0 { gotoHistory(historyIndex - 1); flash("Undo: \(history[historyIndex + 1].label)") } }
    func redo() { if historyIndex < history.count - 1 { gotoHistory(historyIndex + 1); flash("Redo: \(history[historyIndex].label)") } }

    /// Applies a change to several photos (library selection) or the active photo.
    func apply(to ids: [UUID], label: String, _ change: (inout DevelopSettings) -> Void) {
        guard let lib = library else { return }
        for id in ids {
            if id == activeID {
                var s = settings; change(&s); settings = s; commit(label)
            } else {
                lib.update(id) { change(&$0.settings) }
                var h = lib.history(for: id)
                if let p = lib.photo(id) { h.append(HistoryStep(label: label, settings: p.settings)); lib.saveHistory(h, for: id) }
            }
        }
    }
    var targets: [UUID] {
        if module == .library && surveyIDs != nil { return activeID.map { [$0] } ?? [] }   // Survey: keys act on the photo in focus
        return module == .develop ? (activeID.map { [$0] } ?? []) : (selection.isEmpty ? (activeID.map { [$0] } ?? []) : Array(selection)) }

    func applyPreset(_ dict: [String: Any], name: String, look: Bool, ids: [UUID]? = nil, adapt: Bool? = nil) {
        let list = ids ?? targets
        if let k = (dict["kelvin"] as? NSNumber)?.doubleValue, k > 1500, let lib = library {
            // a white balance in kelvin (from a Lightroom screenshot) is turned into each photo's own Temp
            for id in list {
                var d = dict
                d.removeValue(forKey: "kelvin")
                var asShot = 5500.0
                if id == activeID, let a = asShotKelvin { asShot = a }
                else if let p = lib.photo(id), p.isRaw, let a = Engine.shared.asShotKelvin(url: lib.url(for: p)) { asShot = a }
                d["temp"] = WBPreset.temp(forKelvin: k, asShot: asShot)
                apply(to: [id], label: "Preset: \(name)") { s in s = look ? SettingsDict.applyLook(d, to: s) : SettingsDict.apply(d, to: s) }
            }
        } else {
            apply(to: list, label: "Preset: \(name)") { s in s = look ? SettingsDict.applyLook(dict, to: s) : SettingsDict.apply(dict, to: s) }
        }
        // fit the look to each photo: its own highlights, shadows and faces
        if (adapt ?? adaptPresets) && !isTesting { balanceTone(list, quiet: list.count > 1) }
    }

    var isTesting: Bool { CommandLine.arguments.contains("-SBHFullTest") }

    /// Presets are fitted to each photo (Balance Tone runs after the preset). On by default.
    var adaptPresets: Bool {
        get { UserDefaults.standard.object(forKey: "adaptPresets") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "adaptPresets"); objectWillChange.send() }
    }

    /// Measure each photo's rendered result and clean up highlights / shadows / whites / blacks / faces.
    func balanceTone(_ ids: [UUID]? = nil, quiet: Bool = false) {
        guard let lib = library else { return }
        let list = ids ?? targets
        guard !list.isEmpty else { return }
        balancing += list.count
        for id in list {
            guard let p = lib.photo(id) else { balancing -= 1; continue }
            let url = lib.url(for: p)
            let isActive = id == activeID
            let startSettings = isActive ? settings : p.settings
            let src = isActive ? proxy : nil
            let isRaw = p.isRaw
            Task.detached(priority: .userInitiated) {
                let source = src ?? Engine.shared.source(url: url, isRaw: isRaw, maxPixels: 900, settings: startSettings)
                let rep = source.map { Engine.shared.balanceTone($0, startSettings) }
                await MainActor.run {
                    self.balancing -= 1
                    guard let rep, rep.settings != startSettings else {
                        if !quiet && list.count == 1 { self.flash("Tone already clean – nothing to change") }
                        return
                    }
                    // only if nobody changed the photo in the meantime
                    let current = id == self.activeID ? self.settings : self.library?.photo(id)?.settings
                    guard current == startSettings else { return }
                    self.apply(to: [id], label: "Balance Tone") { $0 = rep.settings }
                    if !quiet && list.count == 1 { self.flash("Balance Tone: " + rep.notes.joined(separator: " · ")) }
                    if self.balancing == 0 && list.count > 1 { self.flash("Balanced \(list.count) photos – each to its own light") }
                }
            }
        }
    }
    func resetSettings(_ ids: [UUID]? = nil) {
        apply(to: ids ?? targets, label: "Reset") { s in let keepLens = s.lensProfile; s = DevelopSettings(); s.lensProfile = keepLens }
    }
    func applyPrevious() {
        guard let prev = previousSettings else { flash("Edit another photo first – Previous copies its settings"); return }
        let dict = SettingsDict.pick(prev, groups: SettingGroups.defaultSelection)
        apply(to: targets, label: "Previous settings") { s in s = SettingsDict.apply(dict, to: s) }
    }
    func copySettings(_ groups: Set<String>) {
        clipboard = SettingsDict.pick(settings, groups: groups)
        flash("Copied \(groups.count) setting groups")
    }
    func pasteSettings() {
        guard let c = clipboard else { flash("Nothing copied yet (⌘⇧C)"); return }
        let ids = targets
        apply(to: ids, label: "Paste Settings") { s in s = SettingsDict.apply(c, to: s) }
        flash("Pasted onto \(ids.count) photo\(ids.count == 1 ? "" : "s")")
    }
    func syncSettings(_ groups: Set<String>) {
        guard let src = active else { return }
        let dict = SettingsDict.pick(settings, groups: groups)
        let others = selection.filter { $0 != src.id }
        apply(to: Array(others), label: "Sync Settings") { s in s = SettingsDict.apply(dict, to: s) }
        flash("Synced \(others.count) photos")
    }
    func savePreset(name: String, folder: String, groups: Set<String>) {
        guard let lib = library else { return }
        let dict = SettingsDict.pick(settings, groups: groups)
        guard let data = try? JSONSerialization.data(withJSONObject: dict), let json = String(data: data, encoding: .utf8) else { return }
        lib.presets.append(UserPreset(name: name, folder: folder, json: json))
        lib.saveNow()
        flash("Preset “\(name)” saved")
    }

    #if os(macOS)
    /// Learn Auto Tone from Lightroom Classic: photos in a folder on which Lightroom's Auto was applied and saved
    /// to XMP (Lightroom: select, Auto, then Metadata › Save Metadata to Files, ⌘S).
    func learnLightroomAuto() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = "Choose a folder of photos on which Lightroom Classic's Auto was applied and saved (⌘S). 20 or more photos of different light work best."
        p.prompt = "Learn"
        guard p.runModal() == .OK, let dir = p.url else { return }
        busyMessage = "Learning Lightroom's Auto Tone…"
        Task.detached(priority: .userInitiated) {
            let exts: Set<String> = ["jpg", "jpeg", "tif", "tiff", "dng", "heic", "png", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef", "srw"]
            let raws: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef", "srw"]
            let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            var X: [[Double]] = [], Y: [[Double]] = []
            while let u = en?.nextObject() as? URL {
                let ext = u.pathExtension.lowercased()
                guard exts.contains(ext), let lr = LightroomAutoModel.lightroomValues(for: u) else { continue }
                guard let src = Engine.shared.source(url: u, isRaw: raws.contains(ext), maxPixels: 900, settings: DevelopSettings()) else { continue }
                X.append(Engine.shared.lightroomFeatures(src, base: DevelopSettings()))
                Y.append(lr)
            }
            let found = X.count
            var msg: String
            if found < 8 {
                msg = "Found \(found) photo(s) with Lightroom Auto values. Apply Auto in Lightroom to at least 8 (better 20+) photos and save the metadata (⌘S), then try again."
            } else {
                let m = LightroomAutoModel.fit(X, Y)
                do {
                    try m.save()
                    let e = m.meanError
                    msg = String(format: "Learned Lightroom's Auto from %d photos. Average difference: exposure %.2f, highlights %.0f, shadows %.0f, whites %.0f, blacks %.0f. Auto Tone now follows Lightroom.", found, e[0], e[2], e[3], e[4], e[5])
                } catch { msg = "Could not save: \(error.localizedDescription)" }
            }
            await MainActor.run { self.busyMessage = nil; self.flash(msg) }
        }
    }
    /// Learn the photographer's Lightroom colour: JPEGs exported from Lightroom next to (or in a folder with) the
    /// originals with the same file names. Each pair is matched and the average becomes the preset
    /// "Lightroom Look (learned)" in the Presets list.
    func learnLightroomColour() {
        guard let lib = library else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = "Choose the folder of JPEGs exported from Lightroom Classic. Editwise finds the originals with the same names (same folder, a subfolder, or this library)."
        p.prompt = "Learn"
        guard p.runModal() == .OK, let dir = p.url else { return }
        let byName = Dictionary(lib.photos.map { (($0.name as NSString).deletingPathExtension.lowercased(), (lib.url(for: $0), $0.isRaw)) }, uniquingKeysWith: { a, _ in a })
        busyMessage = "Learning your Lightroom colour…"
        Task.detached(priority: .userInitiated) {
            let raws: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef", "srw"]
            let files = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?.allObjects as? [URL]) ?? []
            var originals: [String: (URL, Bool)] = byName
            for f in files where raws.contains(f.pathExtension.lowercased()) { originals[f.deletingPathExtension().lastPathComponent.lowercased()] = (f, true) }
            var sums: [String: Double] = [:], n = 0
            for f in files where ["jpg", "jpeg"].contains(f.pathExtension.lowercased()) {
                let key = f.deletingPathExtension().lastPathComponent.lowercased()
                guard let o = originals[key], o.0 != f,
                      let exported = CIImage(contentsOf: f, options: [.applyOrientationProperty: true]),
                      let src = Engine.shared.source(url: o.0, isRaw: o.1, maxPixels: 900, settings: DevelopSettings()) else { continue }
                let d = Engine.shared.matchLook(reference: Engine.shared.lookProfile(exported), target: src, base: DevelopSettings())
                for (k, v) in d { if let x = v as? Double { sums[k, default: 0] += x } }
                n += 1
                if n >= 60 { break }
            }
            let count = n
            await MainActor.run {
                self.busyMessage = nil
                guard count >= 3 else { self.flash("Found \(count) export/original pair(s). Export at least 3 (better 10+) edited photos from Lightroom with their original names."); return }
                // the shared look: colour and tone, not each photo's exposure (Auto Tone handles that)
                var look: [String: Any] = [:]
                for k in ["temp", "tint", "contrast", "highlights", "shadows", "whites", "blacks", "saturation", "vignetteAmount"] {
                    if let v = sums[k] { look[k] = (v / Double(count)).rounded() }
                }
                guard let data = try? JSONSerialization.data(withJSONObject: look), let json = String(data: data, encoding: .utf8) else { return }
                lib.presets.removeAll { $0.name == "Lightroom Look (learned)" }
                lib.presets.append(UserPreset(name: "Lightroom Look (learned)", folder: "Lightroom", json: json))
                lib.saveNow()
                self.flash("Learned your Lightroom colour from \(count) photos: preset “Lightroom Look (learned)” is in Presets ▸ Lightroom.")
            }
        }
    }
    func forgetLightroomAuto() { LightroomAutoModel.forget(); flash("Auto Tone uses Editwise's own rules again") }
    #endif

    func autoTone() {
        guard let src = proxy else {
            // library: run on each target
            for id in targets { autoTone(id) }
            return
        }
        settings = engine.autoTone(src, base: settings)
        commit("Auto Tone")
    }
    private func autoTone(_ id: UUID) {
        guard let lib = library, let p = lib.photo(id) else { return }
        let url = lib.url(for: p)
        Task.detached {
            guard let src = Engine.shared.source(url: url, isRaw: p.isRaw, maxPixels: 800, settings: p.settings) else { return }
            let s = Engine.shared.autoTone(src, base: p.settings)
            await MainActor.run { self.apply(to: [id], label: "Auto Tone") { $0 = s } }
        }
    }

    /// Night Mode: noise reduction set from the photo's measured noise, Auto Tone when it is dark.
    func nightMode() {
        if let src = proxy, let a = active {
            let r = Night.apply(engine, src: src, base: settings, fullLong: Double(max(a.width, a.height)), iso: a.exif.iso)
            settings = r.settings; commit("Night Mode"); flash(r.note); return
        }
        guard let lib = library else { return }
        let ids = targets
        if ids.isEmpty { flash("Choose photos first"); return }
        let jobs = ids.compactMap { id in lib.photo(id).map { (id, $0, lib.url(for: $0)) } }
        Task.detached {
            var last = ""
            for (id, p, url) in jobs {
                guard let src = Engine.shared.source(url: url, isRaw: p.isRaw, maxPixels: 1600, settings: p.settings) else { continue }
                let r = Night.apply(Engine.shared, src: src, base: p.settings, fullLong: Double(max(p.width, p.height)), iso: p.exif.iso)
                last = r.note
                await MainActor.run { self.apply(to: [id], label: "Night Mode") { $0 = r.settings } }
            }
            let msg = jobs.count == 1 ? last : "Night Mode done for \(jobs.count) photos"
            await MainActor.run { self.flash(msg) }
        }
    }

    // MARK: metadata
    func setRating(_ r: Int) {
        guard let lib = library else { return }
        for id in targets { lib.update(id) { $0.rating = r } }
        flash(r == 0 ? "Rating removed" : String(repeating: "★", count: r))
    }
    func setFlag(_ f: Int) {
        guard let lib = library else { return }
        for id in targets { lib.update(id) { $0.flag = f } }
        flash(f == 1 ? "Flagged as pick" : f == -1 ? "Flagged as rejected" : "Unflagged")
    }
    func setLabel(_ l: String) {
        guard let lib = library else { return }
        let new = active?.label == l ? "" : l
        for id in targets { lib.update(id) { $0.label = new } }
    }
    func addKeywords(_ words: [String]) {
        guard let lib = library else { return }
        for id in targets { lib.update(id) { p in p.keywords = Array(Set(p.keywords + words)).sorted() } }
    }
    func removeKeyword(_ w: String) {
        guard let lib = library else { return }
        for id in targets { lib.update(id) { $0.keywords.removeAll { $0 == w } } }
    }

    // MARK: import / remove / copies / snapshots
    #if os(macOS)
    func importPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true; p.canChooseFiles = true
        p.allowedContentTypes = Library.imageTypes
        p.message = "Choose photos or folders to add to your Editwise library"
        p.prompt = "Add"
        // Copy or not: by default photos stay where they are (a NAS or an external disk), so a 256 GB Mac does
        // not fill up; Editwise keeps only its catalog and small previews.
        let copy = NSButton(checkboxWithTitle: "Copy the photos into the Editwise library (uses space on this computer)", target: nil, action: nil)
        copy.state = importCopies ? .on : .off
        let note = NSTextField(wrappingLabelWithString: "Off: the photos stay where they are (for example on your NAS) and nothing is copied. Keep that folder connected while you edit.")
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        let box = NSStackView(views: [copy, note]); box.orientation = .vertical; box.alignment = .leading; box.spacing = 4
        box.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        box.frame = NSRect(x: 0, y: 0, width: 520, height: 64)
        note.preferredMaxLayoutWidth = 496
        p.accessoryView = box
        p.isAccessoryViewDisclosed = true
        if p.runModal() == .OK {
            importCopies = copy.state == .on
            importURLs(p.urls)
        }
    }
    /// Install Lightroom / Camera Raw presets (.xmp, .lrtemplate, DNG presets, folders or .zip packs).
    func importPresetsPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true; p.canChooseFiles = true
        p.allowedContentTypes = PresetImport.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        p.message = "Choose presets to install: Lightroom .xmp / .lrtemplate, DNG presets, a folder or a .zip pack"
        p.prompt = "Install"
        if p.runModal() == .OK { importPresets(p.urls) }
    }
    #endif
    @discardableResult
    func importPresets(_ urls: [URL]) -> Int {
        guard let lib = library else { needsLibraryChoice = true; return 0 }
        let found = PresetImport.load(urls)
        for f in found.presets {
            let folder = "Imported / " + (f.group?.isEmpty == false ? f.group! : "Presets")
            guard let d = try? JSONSerialization.data(withJSONObject: f.dict), let j = String(data: d, encoding: .utf8) else { continue }
            if let i = lib.presets.firstIndex(where: { $0.folder == folder && $0.name == f.name }) {
                lib.presets[i].json = j
            } else {
                lib.presets.append(UserPreset(name: f.name, folder: folder, json: j))
            }
        }
        lib.saveNow()
        var msg = "Installed \(found.presets.count) preset\(found.presets.count == 1 ? "" : "s")"
        if !found.skipped.isEmpty { msg += " · \(found.skipped.count) file\(found.skipped.count == 1 ? "" : "s") had no usable settings" }
        flash(found.presets.isEmpty && found.skipped.isEmpty ? "No presets found there" : msg)
        objectWillChange.send()
        return found.presets.count
    }
    /// Whether Add copies photos into the library. Off by default: big jobs stay on the NAS / external disk.
    var importCopies: Bool {
        get { UserDefaults.standard.bool(forKey: "import.copy") }
        set { UserDefaults.standard.set(newValue, forKey: "import.copy") }
    }
    func importURLs(_ urls: [URL], copy: Bool? = nil) {
        guard let lib = library else { needsLibraryChoice = true; return }
        let copying = copy ?? importCopies
        lib.importFiles(urls, copy: copying) { [weak self] added, skipped, failed in
            guard let self else { return }
            var msg = (copying ? "Imported " : "Added ") + "\(added.count) photo\(added.count == 1 ? "" : "s")" + (copying ? "" : " (not copied)")
            if skipped > 0 { msg += " · \(skipped) duplicates skipped" }
            if failed > 0 { msg += " · \(failed) could not be read" }
            self.flash(msg)
            if self.active == nil, let f = added.first { self.setActive(f) }
            self.objectWillChange.send()
        }
    }
    #if os(macOS)
    func removeSelected() {
        let ids = Set(targets)
        guard !ids.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Remove \(ids.count) photo\(ids.count == 1 ? "" : "s")?"
        a.informativeText = "“Remove” takes them out of the catalog and keeps the files. “Delete” also moves the original files to the Trash."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Delete Files"); a.addButton(withTitle: "Cancel")
        let r = a.runModal()
        guard r != .alertThirdButtonReturn else { return }
        removeTargets(ids, deleteFiles: r == .alertSecondButtonReturn)
    }
    #endif
    /// Takes photos out of the catalog (and, with deleteFiles, moves the originals to the Trash).
    func removeTargets(_ ids: Set<UUID>, deleteFiles: Bool) {
        guard let lib = library else { return }
        let v = visible
        let idx = v.firstIndex { $0.id == activeID } ?? 0
        lib.remove(ids, deleteFiles: deleteFiles)
        let rest = visible
        activeID = nil; proxy = nil
        setActive(rest.isEmpty ? nil : rest[min(idx, rest.count - 1)].id)
    }
    func virtualCopy() {
        guard let lib = library, let id = activeID, let n = lib.virtualCopy(of: id) else { return }
        setActive(n); flash("Virtual copy created")
    }
    func newSnapshot(_ name: String) {
        guard let lib = library, let id = activeID else { return }
        let s = settings
        lib.update(id) { $0.snapshots.append(Snapshot(name: name, settings: s)) }
        objectWillChange.send()
    }

    // MARK: tools
    private func toolChanged(_ old: Tool) {
        if old == .crop && tool != .crop {
            if let b = cropBackup, b.crop != settings.crop || b.angle != settings.angle || b.aspect != settings.aspect || b.flipH != settings.flipH { commit("Crop & Straighten") }
            cropBackup = nil
        }
        if tool == .crop { cropBackup = settings; zoom = nil }
        if tool != .mask { maskCreate = nil; peoplePicker = nil }
        if tool == .wb { flash("Click a neutral grey or white area") }
        scheduleRender()
    }
    func cancelCrop() {
        if let b = cropBackup { settings.crop = b.crop; settings.angle = b.angle; settings.aspect = b.aspect; settings.flipH = b.flipH }
        cropBackup = nil
        tool = .none
    }
    // MARK: white balance presets
    /// The camera's as-shot temperature for RAW photos (nil for JPEG/HEIC, where Temp is relative).
    @Published var asShotKelvin: Double?
    var whiteBalanceName: String {
        if settings.temp == 0 && settings.tint == 0 { return "As Shot" }
        if let a = lastAutoWB, a.id == activeID, a.temp == settings.temp, a.tint == settings.tint { return "Auto" }
        let base = asShotKelvin ?? 5500
        for p in WBPreset.all where WBPreset.temp(forKelvin: p.kelvin, asShot: base) == settings.temp && p.tint == settings.tint { return p.name }
        return "Custom"
    }
    private var lastAutoWB: (id: UUID?, temp: Double, tint: Double)?
    func setWhiteBalance(_ name: String) {
        switch name {
        case "As Shot": settings.temp = 0; settings.tint = 0
        case "Auto":
            guard let src = proxy, let wb = engine.autoWhiteBalance(src) else { flash("Auto white balance could not read this photo"); return }
            settings.temp = wb.0; settings.tint = wb.1
            lastAutoWB = (activeID, wb.0, wb.1)
        default:
            guard let p = WBPreset.all.first(where: { $0.name == name }) else { return }
            settings.temp = WBPreset.temp(forKelvin: p.kelvin, asShot: asShotKelvin ?? 5500)
            settings.tint = p.tint
        }
        commit("White Balance: \(name)")
    }

    func pickWhiteBalance(atSource p: CGPoint) {
        guard let src = proxy else { return }
        var neutral = DevelopSettings(); neutral.crop = .full
        let img = engine.developed(src, neutral, Engine.Options())
        let pt = CGPoint(x: p.x * src.extent.width, y: (1 - p.y) * src.extent.height)
        let c = engine.sample(img, at: pt, radius: max(2, Double(src.extent.width) * 0.003))
        guard let (t, m) = engine.whiteBalance(pick: c) else { flash("That spot is clipped – pick a grey that isn't pure white"); return }
        settings.temp = t; settings.tint = m
        commit("White Balance (picker)")
        tool = .none
    }
    func createAIMask(_ kind: MaskKind) {
        guard let lib = library, let src = proxy else { return }
        let file = "\(UUID().uuidString).png"
        let url = lib.masksDir.appendingPathComponent(file)
        busyMessage = "Finding \(kind.title.lowercased()) with on-device AI…"
        Task.detached(priority: .userInitiated) {
            do {
                try Engine.shared.makeAIMask(kind: kind, from: src, saveTo: url)
                await MainActor.run {
                    self.busyMessage = nil
                    var m = Mask(); m.kind = kind; m.aiFile = file; m.feather = 15
                    m.name = "\(kind.title) \(self.settings.masks.filter { $0.kind == kind }.count + 1)"
                    self.settings.masks.append(m); self.selectedMask = m.id
                    self.showMaskOverlay = true
                    self.commit("Add \(m.name)")
                }
            } catch {
                await MainActor.run { self.busyMessage = nil; self.flash(error.localizedDescription) }
            }
        }
    }
    // MARK: Lens profiles
    /// Picks the lens profile that matches the photo's EXIF lens.
    func autoDetectLens() {
        guard let p = active else { return }
        if let lp = LensDB.match(lens: p.exif.lens, camera: p.exif.camera) {
            settings.lensID = lp.id
            settings.lensFocal = p.exif.focal > 0 ? p.exif.focal : lp.minFocal
            commit("Lens Profile: \(lp.name)")
            flash("Lens found: \(lp.make) \(lp.name)")
        } else {
            flash(p.exif.lens.isEmpty ? "This photo doesn't say which lens was used. Pick it from the list." : "No profile for “\(p.exif.lens)”. Pick the closest lens from the list.")
        }
    }
    func setLens(_ id: String) {
        settings.lensID = id
        if let lp = LensDB.find(id) {
            let f = active?.exif.focal ?? 0
            settings.lensFocal = (f >= lp.minFocal * 0.9 && f <= lp.maxFocal * 1.1) ? f : lp.minFocal
            commit("Lens Profile: \(lp.name)")
        } else { commit("Lens Profile: None") }
    }

    // MARK: People masks (each person, and parts of a person)
    func scanPeople() {
        guard let src = proxy, let p = active else { return }
        let key = "\(p.id)-\(Int(src.extent.width))x\(Int(src.extent.height))"
        busyMessage = "Finding people with on-device AI…"
        Task.detached(priority: .userInitiated) {
            do {
                let found = try Engine.shared.scanPeople(src, key: key)
                await MainActor.run { self.busyMessage = nil; self.peoplePicker = found }
            } catch {
                await MainActor.run { self.busyMessage = nil; self.flash(error.localizedDescription) }
            }
        }
    }
    func createPeopleMask(people: [Int], parts: Set<PersonPart>) {
        guard let lib = library, let src = proxy, let p = active else { return }
        let key = "\(p.id)-\(Int(src.extent.width))x\(Int(src.extent.height))"
        let file = "\(UUID().uuidString).png"
        let url = lib.masksDir.appendingPathComponent(file)
        busyMessage = "Making the mask…"
        Task.detached(priority: .userInitiated) {
            do {
                try Engine.shared.makePeopleMask(from: src, key: key, people: people, parts: parts, saveTo: url)
                await MainActor.run {
                    self.busyMessage = nil
                    var m = Mask(); m.kind = .people; m.aiFile = file; m.feather = 10
                    m.people = people.sorted()
                    m.parts = PersonPart.allCases.filter { parts.contains($0) }.map(\.rawValue)
                    let who = people.isEmpty ? "All People" : people.sorted().map { "Person \($0)" }.joined(separator: ", ")
                    let what = parts.isEmpty || parts.contains(.entire) ? "" : " · " + PersonPart.allCases.filter { parts.contains($0) }.map(\.title).joined(separator: ", ")
                    m.name = who + what
                    self.settings.masks.append(m); self.selectedMask = m.id
                    self.showMaskOverlay = true
                    self.peoplePicker = nil
                    self.commit("Add \(m.name)")
                }
            } catch {
                await MainActor.run { self.busyMessage = nil; self.flash(error.localizedDescription) }
            }
        }
    }

    // MARK: People (face grouping)
    @Published var findingPeople = false
    /// Scans photos not scanned yet for faces, then groups all faces into people.
    func findPeopleInLibrary() {
        guard let lib = library, !findingPeople else { return }
        guard FaceID.shared.available else { flash("Finding people needs the face model, which is missing from this copy of the app"); return }
        let todo = lib.photos.filter { $0.faces == nil }.map { ($0.id, lib.url(for: $0), $0.isRaw) }
        findingPeople = true
        busyMessage = "Looking for faces: 0 of \(todo.count)…"
        Task.detached(priority: .utility) {
            var found: [(UUID, [FaceRef])] = []
            for (n, job) in todo.enumerated() {
                let (id, url, raw) = job
                // one photo at a time, its memory handed back before the next (hundreds of RAW files in a row)
                let faces: [FaceRef] = autoreleasepool {
                    guard let src = Engine.shared.source(url: url, isRaw: raw, maxPixels: 1024, settings: DevelopSettings()),
                          let cg = Engine.shared.background.createCGImage(src, from: src.extent, format: .RGBA8, colorSpace: Engine.shared.srgb)
                    else { return [] }
                    return FaceID.shared.faces(in: cg)
                }
                found.append((id, faces))
                if n % 5 == 4 { let d = n + 1; await MainActor.run { self.busyMessage = "Looking for faces: \(d) of \(todo.count)…" } }
            }
            let result = found
            await MainActor.run {
                for (id, f) in result { lib.update(id) { $0.faces = f } }
                FaceGroups.group(lib)
                lib.scheduleSave()
                self.findingPeople = false; self.busyMessage = nil
                let shown = lib.people.filter { p in lib.photos.contains { $0.faces?.contains { $0.person == p.id } == true } }.count
                self.flash(todo.isEmpty ? "All photos are already scanned" : "Found \(shown) people in \(lib.photos.filter { ($0.faces?.count ?? 0) > 0 }.count) photos")
            }
        }
    }

    // MARK: Multi-camera sync
    /// Sets each camera's clock shift and, when asked, matches its colours to the reference camera.
    func cameraSyncApply(_ ids: [UUID], reference: String, shifts: [String: Double], matchColour: Bool) {
        guard let lib = library else { return }
        let photos = ids.compactMap { lib.photo($0) }
        var moved = 0
        for p in photos {
            guard let sh = shifts[CameraSync.camera(p)], abs(sh - p.timeShift) >= 0.5 else { continue }
            lib.update(p.id) { CameraSync.setShift(&$0, sh) }; moved += 1
        }
        objectWillChange.send()
        guard matchColour else { flash(moved > 0 ? "Clock fixed on \(moved) photo\(moved == 1 ? "" : "s")" : "Nothing to change"); return }
        let groups = CameraSync.groups(photos.compactMap { lib.photo($0.id) })
        guard let refGroup = groups.first(where: { $0.camera == reference }), groups.count > 1 else { flash("Choose photos from at least two cameras"); return }
        busyMessage = "Matching camera colours…"
        let urls = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, lib.url(for: $0)) })
        let movedN = moved
        Task.detached(priority: .userInitiated) {
            let e = Engine.shared
            func samples(_ g: CameraSync.Group) -> [(CIImage, DevelopSettings)] {
                let pick = g.photos.count <= 12 ? g.photos : (0..<12).map { g.photos[$0 * g.photos.count / 12] }
                return pick.compactMap { p in
                    guard let u = urls[p.id], let src = e.source(url: u, isRaw: p.isRaw, maxPixels: 400, settings: p.settings) else { return nil }
                    return (src, p.settings)
                }
            }
            func measure(_ smp: [(CIImage, DevelopSettings)], _ d: CameraSync.Delta) -> CameraSync.Stats {
                CameraSync.measure(smp.map { src, s0 in
                    var s = s0; s.temp += d.temp; s.tint += d.tint; s.exposure += d.exposure; s.saturation += d.saturation
                    return e.linearPixels(e.output(src, s, Engine.Options()))
                })
            }
            let refStats = measure(samples(refGroup), (0, 0, 0, 0))
            var changes: [([UUID], CameraSync.Delta)] = []
            for g in groups where g.camera != reference {
                let smp = samples(g)
                guard !smp.isEmpty else { continue }
                let d = CameraSync.solve(refStats, measure(smp, (0, 0, 0, 0))) { measure(smp, $0) }
                changes.append((g.photos.map(\.id), d))
            }
            let ch = changes
            await MainActor.run {
                self.busyMessage = nil
                for (cids, d) in ch {
                    self.apply(to: cids, label: "Match Camera Colours") { s in
                        s.temp = min(100, max(-100, s.temp + d.temp)); s.tint = min(100, max(-100, s.tint + d.tint))
                        s.exposure = min(5, max(-5, s.exposure + d.exposure)); s.saturation = min(100, max(-100, s.saturation + d.saturation))
                    }
                }
                self.flash("Matched \(ch.count) camera\(ch.count == 1 ? "" : "s") to \(reference)" + (movedN > 0 ? " · clock fixed on \(movedN) photos" : ""))
            }
        }
    }

    // MARK: Portrait retouch
    static let retouchPrefix = "Retouch · "

    /// One-click retouch: smooth skin, brighter eyes, whiter teeth, as AI masks the user can still fine-tune.
    /// Works on the photo in Develop or on many photos at once (each gets its own masks).
    func portraitRetouch(_ ids: [UUID], skin: Double, eyes: Double, teeth: Double) {
        guard let lib = library, !ids.isEmpty else { return }
        let activeProxy = module == .develop ? proxy : nil, activeID = activeID
        let jobs: [(UUID, URL, Bool, DevelopSettings)] = ids.compactMap { id in lib.photo(id).map { (id, lib.url(for: $0), $0.isRaw, $0.settings) } }
        let masksDir = lib.masksDir
        busyMessage = "Retouching 0 of \(jobs.count)…"
        Task.detached(priority: .userInitiated) {
            var ok = 0, noFace = 0
            for (n, job) in jobs.enumerated() {
                let (id, url, isRaw, st) = job
                var made: [Mask] = []
                let src = id == activeID && activeProxy != nil ? activeProxy : Engine.shared.source(url: url, isRaw: isRaw, maxPixels: 2560, settings: st)
                if let src {
                    let key = "\(id)-\(Int(src.extent.width))x\(Int(src.extent.height))"
                    func make(_ title: String, _ parts: Set<PersonPart>, _ adj: (inout LocalAdjust) -> Void) -> Bool {
                        let file = "\(UUID().uuidString).png"
                        do { try Engine.shared.makePeopleMask(from: src, key: key, people: [], parts: parts, saveTo: masksDir.appendingPathComponent(file)) } catch { return false }
                        var m = Mask(); m.kind = .people; m.aiFile = file; m.feather = 6; m.name = AppState.retouchPrefix + title
                        m.parts = PersonPart.allCases.filter { parts.contains($0) }.map(\.rawValue)
                        adj(&m.adj); made.append(m); return true
                    }
                    let found = skin <= 0 || make("Skin", [.faceSkin, .bodySkin]) { $0.smooth = skin; $0.clarity = -skin * 0.1 }
                    if found {
                        if eyes > 0 { _ = make("Eyes", [.eyes]) { $0.exposure = eyes / 100 * 0.5; $0.clarity = eyes * 0.25; $0.saturation = eyes * 0.1 } }
                        if teeth > 0 { _ = make("Teeth", [.teeth]) { $0.exposure = teeth / 100 * 0.35; $0.saturation = -teeth * 0.7; $0.temp = -teeth * 0.15 } }
                    }
                }
                if made.isEmpty { noFace += 1 } else { ok += 1 }
                let ms = made, done = n + 1, okN = ok, noN = noFace
                await MainActor.run {
                    if !ms.isEmpty {
                        self.apply(to: [id], label: "Portrait Retouch") { s in
                            s.masks.removeAll { $0.name.hasPrefix(AppState.retouchPrefix) }
                            s.masks.append(contentsOf: ms)
                        }
                    }
                    if done == jobs.count {
                        self.busyMessage = nil
                        self.flash("Retouched \(okN) photo\(okN == 1 ? "" : "s")" + (noN > 0 ? " · \(noN) without a face" : ""))
                    } else { self.busyMessage = "Retouching \(done) of \(jobs.count)…" }
                }
            }
        }
    }

    func addRangeMask(_ kind: MaskKind) {
        var m = Mask(); m.kind = kind
        m.name = "\(kind.title) \(settings.masks.filter { $0.kind == kind }.count + 1)"
        showMaskOverlay = true
        if kind == .luminance { m.range.mode = 1; m.range.lo = 60; m.range.hi = 100 }
        if kind == .color { m.range.mode = 2 }
        settings.masks.append(m); selectedMask = m.id
        commit("Add \(m.name)")
    }

    func deleteMask(_ id: UUID) {
        guard let m = settings.masks.first(where: { $0.id == id }) else { return }
        settings.masks.removeAll { $0.id == id }
        if selectedMask == id { selectedMask = settings.masks.last?.id }
        commit("Delete \(m.name)")
    }
    func addShapeMask(_ kind: MaskKind) {
        var m = Mask(); m.kind = kind
        m.name = "\(kind.title) \(settings.masks.filter { $0.kind == kind }.count + 1)"
        if kind == .brush { m.feather = 30 }
        showMaskOverlay = true
        settings.masks.append(m); selectedMask = m.id
        commit("Add \(m.name)")
    }
    func updateMask(_ id: UUID?, _ change: (inout Mask) -> Void) {
        guard let id, let i = settings.masks.firstIndex(where: { $0.id == id }) else { return }
        change(&settings.masks[i])
    }

    // MARK: zoom
    func toggleZoom(at point: CGPoint? = nil) {
        guard tool != .crop else { return }
        if zoom == nil { if let pt = point { pan = pt }; zoom = rememberedZoom; lastZoom = zoom } else { zoom = nil }
        render()
    }
    /// The zoom the photographer last chose (buttons, pinch, scroll); a click goes back to it. 100 % until then.
    var lastZoom: Double?
    var rememberedZoom: Double { lastZoom.map { $0 > fitZoom * 1.001 ? $0 : 1 } ?? 1 }
    /// Click on the photo: zoomed → fit; fit → the last zoom, centred on the clicked point.
    func clickZoom(at viewPoint: CGPoint) {
        guard tool != .crop else { return }
        if zoom != nil { setZoom(nil) } else { setZoom(rememberedZoom, anchor: viewPoint) }
    }

    // Set by the canvas as it lays out (plain values, so they don't redraw anything).
    /// True when this Mac's screen can show brighter-than-white (XDR / HDR displays).
    #if os(macOS)
    static var screenHasHDR: Bool { (NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1.01 }
    #else
    static var screenHasHDR: Bool { false }   // SwiftUI images on iPhone are drawn in SDR
    #endif

    /// Split before / after: where the divider is, 0…1 of the view width (left = before, right = after).
    @Published var splitPos: Double = 0.5
    var canvasSize = CGSize.zero
    var canvasHover: CGPoint?
    var fitZoom: Double = 0.25            // the zoom at which the photo just fits
    static let maxZoom = 8.0

    /// Output size measured in original-photo pixels (zoom 1 = one of these per screen point).
    var outputOriginalSize: CGSize {
        guard let p = active, let src = workingImage else { return outputSize }
        let k = Double(max(src.extent.width, src.extent.height)) / Double(max(p.width, p.height, 1))
        return CGSize(width: outputSize.width / k, height: outputSize.height / k)
    }
    /// Keeps the photo's edges at the view's edges when it is bigger than the view.
    func clampPan(_ p: CGPoint, zoom z: Double) -> CGPoint {
        let o = outputOriginalSize, w = o.width * z, h = o.height * z, v = canvasSize
        func c(_ x: Double, _ img: Double, _ view: Double) -> Double {
            guard img > view, img > 0 else { return 0.5 }
            let m = view / 2 / img
            return min(max(x, m), 1 - m)
        }
        return CGPoint(x: c(p.x, w, v.width), y: c(p.y, h, v.height))
    }
    /// Zooms to `z` (nil or at most "fit" = fit) keeping the point under `anchor` (view points) still.
    func setZoom(_ z: Double?, anchor: CGPoint? = nil) {
        guard tool != .crop else { return }
        let o = outputOriginalSize, v = canvasSize
        guard var nz = z, nz > fitZoom * 1.001, o.width > 0, v.width > 0 else {
            if zoom != nil { zoom = nil; render() }
            return
        }
        nz = min(nz, AppState.maxZoom)
        lastZoom = nz
        let a = anchor ?? CGPoint(x: v.width / 2, y: v.height / 2)
        // where the anchor is on the photo now (0…1)
        let cur = zoom ?? fitZoom
        let cw = o.width * cur, ch = o.height * cur
        let cp = zoom == nil ? CGPoint(x: 0.5, y: 0.5) : clampPan(pan, zoom: cur)
        let x0 = cw <= v.width ? (v.width - cw) / 2 : v.width / 2 - cp.x * cw
        let y0 = ch <= v.height ? (v.height - ch) / 2 : v.height / 2 - cp.y * ch
        let n = CGPoint(x: min(1, max(0, (a.x - x0) / max(cw, 1))), y: min(1, max(0, (a.y - y0) / max(ch, 1))))
        // put that point back under the anchor at the new zoom
        let nw = o.width * nz, nh = o.height * nz
        pan = clampPan(CGPoint(x: (v.width / 2 - (a.x - n.x * nw)) / nw, y: (v.height / 2 - (a.y - n.y * nh)) / nh), zoom: nz)
        zoom = nz
        render()
    }
    func zoomBy(_ factor: Double, anchor: CGPoint? = nil) { setZoom((zoom ?? fitZoom) * factor, anchor: anchor) }
    func zoomIn() { zoomBy(1.25, anchor: canvasHover) }
    func zoomOut() { zoomBy(1 / 1.25, anchor: canvasHover) }
    func panBy(dx: Double, dy: Double) {
        guard let z = zoom else { return }
        let o = outputOriginalSize
        pan = clampPan(CGPoint(x: pan.x - dx / max(o.width * z, 1), y: pan.y - dy / max(o.height * z, 1)), zoom: z)
    }

    // MARK: feedback
    private var toastTask: Task<Void, Never>?
    func flash(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if Task.isCancelled { return }
            self?.toast = nil
        }
    }

    // MARK: keyboard (single keys like Lightroom; ignored while typing in a text field)
    #if os(macOS)
    private func handleKey(_ e: NSEvent) -> Bool {
        // recording a new shortcut in the Keyboard Shortcuts window
        if let id = recordingShortcut {
            if e.keyCode == 53 && e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { recordingShortcut = nil; return true }
            if let sc = Shortcut(event: e) { recordedShortcut = (id, sc) }
            recordingShortcut = nil
            return true
        }
        if let r = NSApp.keyWindow?.firstResponder, r is NSTextView { return false }
        if NSApp.modalWindow != nil || splashQuote != nil || showBranding || groupDialog != nil || showExport || showRetouch || showCameraSync || showProofing || showImportPicks || album != nil || showShortcuts || showCull || showClaudeConnect { return false }
        guard let sc = Shortcut(event: e) else { return false }
        return KeyMap.handle(sc, self)
    }
    #endif

    var gridColumns = 5

    /// Size of the straightened frame (= source image size) in working pixels.
    var frameSize: CGSize { proxy.map { $0.extent.size } ?? CGSize(width: 3, height: 2) }

    static let aspects: [(String, String)] = [("original", "Original"), ("free", "Free"), ("1:1", "1 × 1"), ("4:5", "4 × 5 / 8 × 10"),
        ("5:7", "5 × 7"), ("2:3", "2 × 3 / 4 × 6"), ("3:4", "3 × 4"), ("9:16", "9 × 16"), ("16:9", "16 × 9"), ("3:2", "3 × 2"), ("4:3", "4 × 3")]

    /// Width ÷ height of the crop in pixels, nil when free.
    var cropRatio: Double? {
        let a = settings.aspect
        if a == "free" { return nil }
        if a == "original" { return Double(frameSize.width / max(frameSize.height, 1)) }
        let parts = a.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2, parts[1] > 0 else { return nil }
        // portrait/landscape follows the current crop orientation
        let r = parts[0] / parts[1]
        let curLandscape = settings.crop.w * Double(frameSize.width) >= settings.crop.h * Double(frameSize.height)
        if parts[0] == parts[1] { return 1 }
        return (curLandscape == (r >= 1)) ? r : 1 / r
    }

    func setAspect(_ a: String) {
        settings.aspect = a
        guard let ratio = cropRatio else { return }
        let W = Double(frameSize.width), H = Double(frameSize.height)
        var c = settings.crop
        let cx = c.x + c.w / 2, cy = c.y + c.h / 2
        let areaW = c.w * W, areaH = c.h * H
        var w = areaW, h = areaW / ratio
        if h > areaH { h = areaH; w = areaH * ratio }
        var nw = w / W, nh = h / H
        let k = min(1, 1 / nw, 1 / nh); nw *= k; nh *= k
        c.w = nw; c.h = nh
        c.x = min(max(0, cx - nw / 2), 1 - nw); c.y = min(max(0, cy - nh / 2), 1 - nh)
        settings.crop = c
    }

    func swapCropOrientation() {
        guard let src = proxy else { return }
        let W = Double(src.extent.width), H = Double(src.extent.height)
        var c = settings.crop
        let pw = c.w * W, ph = c.h * H, cx = (c.x + c.w / 2) * W, cy = (c.y + c.h / 2) * H
        var nw = ph, nh = pw
        let k = min(1, W / nw, H / nh); nw *= k; nh *= k
        c.x = max(0, min(W - nw, cx - nw / 2)) / W; c.y = max(0, min(H - nh, cy - nh / 2)) / H
        c.w = nw / W; c.h = nh / H
        settings.crop = c
    }
}

extension Notification.Name { static let togglePanels = Notification.Name("SBHTogglePanels") }
extension Double { var nonZero: Double? { self == 0 ? nil : self } }


// MARK: - Build-machine self-test (launch argument -SBHPathSelfTest): proves the library can never touch files outside itself.
extension AppState {
    func runPathSelfTest() {
        var lines: [String] = []
        var ok = true
        func check(_ name: String, _ cond: Bool) { lines.append("\(cond ? "PASS" : "FAIL") \(name)"); if !cond { ok = false } }
        check("plain path accepted", Library.isSafeRelativePath("2026/12-07/a.jpg"))
        for bad in ["../decoy.txt", "2026/../../decoy.txt", "/etc/hosts", "~/x", "a//b", "./a", "a/..", "", "a\\b"] {
            check("rejects \(bad.debugDescription)", !Library.isSafeRelativePath(bad))
        }
        check("mask file name accepted", Library.isSafeFileName("ABC.png"))
        check("mask path rejected", !Library.isSafeFileName("../../x.png"))
        if let lib = library {
            check("library loaded its real photos", !lib.photos.isEmpty)
            check("tampered catalog entries ignored", !lib.photos.contains { !Library.isSafeRelativePath($0.file) })
            let esc = lib.url(for: Photo(file: "../decoy.txt", name: "x"))
            check("escaping path is redirected to a placeholder that does not exist", esc.lastPathComponent == ".sbh-invalid-path" && !FileManager.default.fileExists(atPath: esc.path))
            check("decoy outside the library is detected as outside", !Library.isInside(lib.root.deletingLastPathComponent().appendingPathComponent("decoy.txt"), lib.originals))
            check("normal url is inside Originals", Library.isInside(lib.originals.appendingPathComponent("2026/a.jpg"), lib.originals))
            lib.remove(Set(lib.photos.map(\.id)), deleteFiles: true)
            let decoy = lib.root.deletingLastPathComponent().appendingPathComponent("decoy.txt")
            check("file outside the library still exists after delete-all", FileManager.default.fileExists(atPath: decoy.path))
        } else { check("library opened", false) }
        lines.append(ok ? "RESULT PASS" : "RESULT FAIL")
        try? lines.joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "sbh-selftest.txt", atomically: true, encoding: .utf8)
        NSLog("SBH self-test:\n%@", lines.joined(separator: "\n"))
        exit(ok ? 0 : 1)
    }
}


/// Light / Dark / Match System (View ▸ Appearance). Default: follow the Mac.
enum AppearanceMode: String, CaseIterable {
    case system = "Match System", light = "Light", dark = "Dark"
    static var current: AppearanceMode { AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system }
    var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
    #if os(macOS)
    var nsAppearance: NSAppearance? { self == .light ? NSAppearance(named: .aqua) : self == .dark ? NSAppearance(named: .darkAqua) : nil }
    #endif
}

extension AppState {
    func refreshAlbums() { albums = library.map { Album.list($0) } ?? [] }

    /// Lays the chosen photos out on album spreads (in the order they were taken) and opens the album.
    func newAlbum(_ ids: [UUID]? = nil) {
        guard let lib = library else { return }
        let photos = (ids ?? targets).compactMap { lib.photo($0) }.sorted { $0.captured < $1.captured }
        if photos.isEmpty { flash("Choose the photos for the album first"); return }
        let per = UserDefaults.standard.object(forKey: "album.per") as? Double ?? 3
        let d = Album.autoLayout(photos, size: UserDefaults.standard.integer(forKey: "album.size"), perSpread: per,
                                 name: "Album " + Date().formatted(date: .abbreviated, time: .omitted))
        Album.save(lib, d); refreshAlbums()
        album = d
    }
}

extension AppState {
    func splashDone() { splashQuote = nil; askBrandingIfNeeded() }
    /// First start only, once a library is open and nothing else is on screen.
    func askBrandingIfNeeded() {
        guard !Branding.asked, !Branding.automated, library != nil, !needsLibraryChoice, !showActivation, splashQuote == nil else { return }
        showBranding = true
    }
    func brandChanged() { brandVersion += 1 }
}
