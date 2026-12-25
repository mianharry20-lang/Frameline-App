import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct ExifInfo: Codable, Hashable {
    var camera: String = ""
    var lens: String = ""
    var iso: Int = 0
    var shutter: Double = 0
    var aperture: Double = 0
    var focal: Double = 0
    var exposureBias: Double = 0

    var summary: String {
        var p: [String] = []
        if iso > 0 { p.append("ISO \(iso)") }
        if focal > 0 { p.append("\(Int(focal.rounded())) mm") }
        if aperture > 0 { p.append(String(format: "f/%.1f", aperture)) }
        if shutter > 0 { p.append(shutter >= 1 ? String(format: "%.1f s", shutter) : "1/\(Int((1 / shutter).rounded())) s") }
        return p.joined(separator: "   ")
    }
}

struct HistoryStep: Codable, Hashable {
    var label: String
    var settings: DevelopSettings
    var date = Date()
}

struct Snapshot: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var settings: DevelopSettings
    var date = Date()
}

struct Photo: Codable, Hashable, Identifiable {
    var id = UUID()
    var file: String                 // path relative to the library's Originals folder
    var linked: String? = nil        // added without copying: the full path where the photo stays (e.g. on a NAS)
    var name: String
    var isRaw = false
    var width = 0, height = 0
    var fileSize = 0
    var captured = Date()
    var imported = Date()
    var modified = Date()
    var rating = 0
    var flag = 0                     // 1 pick, -1 reject
    var label = ""                   // red, yellow, green, blue, purple
    var keywords: [String] = []
    var caption = ""
    var exif = ExifInfo()
    var settings = DevelopSettings()
    var snapshots: [Snapshot] = []
    var virtualCopy: String? = nil
    var cull: CullInfo? = nil
    var timeShift: Double = 0        // seconds added to the camera clock (multi-camera sync)
    var faces: [FaceRef]? = nil      // nil until the photo is scanned for people
    var edited: Bool { !settings.isDefault }

    init(file: String, name: String) { self.file = file; self.name = name }
}

extension Photo {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(file: try c.decode(String.self, forKey: .file), name: c.v(.name, "Photo"))
        id = c.v(.id, id); isRaw = c.v(.isRaw, false); width = c.v(.width, 0); height = c.v(.height, 0); fileSize = c.v(.fileSize, 0)
        captured = c.v(.captured, Date()); imported = c.v(.imported, Date()); modified = c.v(.modified, Date())
        rating = c.v(.rating, 0); flag = c.v(.flag, 0); label = c.v(.label, ""); keywords = c.v(.keywords, []); caption = c.v(.caption, "")
        exif = c.v(.exif, ExifInfo()); settings = c.v(.settings, DevelopSettings()); snapshots = c.v(.snapshots, [])
        virtualCopy = c.v(.virtualCopy, nil as String?)
        cull = c.v(.cull, nil as CullInfo?)
        timeShift = c.v(.timeShift, 0)
        faces = c.v(.faces, nil as [FaceRef]?)
        linked = c.v(.linked, nil as String?)
    }
}

struct PhotoCollection: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var photoIDs: [UUID] = []
}

struct UserPreset: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var folder: String
    var json: String                 // partial settings as JSON
    var dict: [String: Any] { (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:] }
}

/// A face in a photo: box (0…1, top-left origin), identity print and the person it belongs to.
struct FaceRef: Codable, Hashable {
    var x = 0.0, y = 0.0, w = 0.0, h = 0.0
    var print = ""          // 128 signed bytes, base64
    var person = ""         // PersonName id; "" not grouped yet, "-" not a person to show
}

struct PersonName: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name = ""
}

struct CatalogFile: Codable {
    var version = 1
    var photos: [Photo] = []
    var collections: [PhotoCollection] = []
    var presets: [UserPreset] = []
    var lastImport: [UUID] = []
    var people: [PersonName] = []

    init(photos: [Photo], collections: [PhotoCollection], presets: [UserPreset], lastImport: [UUID], people: [PersonName] = []) {
        self.photos = photos; self.collections = collections; self.presets = presets; self.lastImport = lastImport; self.people = people
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.v(.version, 1)
        photos = try c.decode([Photo].self, forKey: .photos)
        collections = c.v(.collections, []); presets = c.v(.presets, []); lastImport = c.v(.lastImport, []); people = c.v(.people, [])
    }
}

/// A library = one folder (can live inside Google Drive):
///   catalog.json, Originals/, Masks/, History/
@MainActor
final class Library: ObservableObject {
    let root: URL
    /// Not @Published on purpose: a published array with didSet copies all of it on every single change,
    /// which made rating one photo in a 50,000-photo catalog take ~25 ms. Changes notify by hand instead.
    private var store: [Photo] = []
    private(set) var photos: [Photo] {
        get { store }
        set { objectWillChange.send(); store = newValue; revision &+= 1 }
    }
    @Published var collections: [PhotoCollection] = [] { didSet { revision &+= 1 } }
    @Published var presets: [UserPreset] = []
    @Published var lastImport: [UUID] = [] { didSet { revision &+= 1 } }
    @Published var people: [PersonName] = [] { didSet { revision &+= 1 } }
    /// Goes up on every change to photos, collections or the last import: views cache work against it.
    private(set) var revision = 0
    private static let saveQueue = DispatchQueue(label: "SBH.catalog-save", qos: .utility)
    private var saving = false, saveAgain = false
    @Published var importProgress: (done: Int, total: Int)? = nil

    private var index: [UUID: Int] = [:]
    private var saveWork: DispatchWorkItem?
    private var lastWrite: Date = .distantPast
    private var watchTimer: Timer?

    var catalogURL: URL { root.appendingPathComponent("catalog.json") }
    var originals: URL { root.appendingPathComponent("Originals", isDirectory: true) }
    var masksDir: URL { root.appendingPathComponent("Masks", isDirectory: true) }
    var historyDir: URL { root.appendingPathComponent("History", isDirectory: true) }

    init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        for d in [root, originals, masksDir, historyDir] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        load()
        // Pick up changes made by another device through Google Drive.
        watchTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkExternalChange() }
        }
    }

    // MARK: persistence
    private func load() {
        guard let data = try? Data(contentsOf: catalogURL) else { return }
        do {
            let cat = try JSONDecoder.sbh.decode(CatalogFile.self, from: data)
            let unsafe = cat.photos.filter { !Library.isSafeRelativePath($0.file) }
            if !unsafe.isEmpty { NSLog("SBH: ignored \(unsafe.count) catalog entries with unsafe file paths") }
            photos = cat.photos.filter { Library.isSafeRelativePath($0.file) }; collections = cat.collections; presets = cat.presets; lastImport = cat.lastImport; people = cat.people
            reindex()
        } catch {
            // keep a copy of an unreadable catalog instead of overwriting it
            let bad = root.appendingPathComponent("catalog-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: catalogURL, to: bad)
            NSLog("SBH catalog load failed: \(error)")
        }
    }
    private func reindex() { index = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }) }

    func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.saveWork = nil; self?.saveInBackground() } }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }
    /// Writes the catalog now, on this thread (used when quitting and by tests).
    func saveNow() {
        let cat = CatalogFile(photos: photos, collections: collections, presets: presets, lastImport: lastImport, people: people)
        guard let data = try? JSONEncoder.sbh.encode(cat) else { return }
        do {
            try data.write(to: catalogURL, options: .atomic)
            lastWrite = (try? catalogURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        } catch { NSLog("SBH save failed: \(error)") }
    }

    /// Writes the catalog in the background so a big library never freezes the window while saving.
    /// Takes a snapshot first (cheap: copy-on-write), so later edits wait for the next save.
    func saveInBackground() {
        if saving { saveAgain = true; return }
        saving = true
        let cat = CatalogFile(photos: photos, collections: collections, presets: presets, lastImport: lastImport, people: people)
        let url = catalogURL
        Library.saveQueue.async { [weak self] in
            var stamp: Date?
            if let data = try? JSONEncoder.sbh.encode(cat) {
                do {
                    try data.write(to: url, options: .atomic)
                    stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                } catch { NSLog("SBH save failed: \(error)") }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let stamp { self.lastWrite = stamp }
                    self.saving = false
                    if self.saveAgain { self.saveAgain = false; self.saveInBackground() }
                }
            }
        }
    }
    private func checkExternalChange() {
        guard let m = try? catalogURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return }
        if m.timeIntervalSince(lastWrite) > 2, !saving, saveWork == nil || saveWork!.isCancelled {
            lastWrite = m
            let before = photos.count
            load()
            if photos.count != before { NSLog("SBH: catalog updated from another device") }
        }
    }

    // MARK: access
    func photo(_ id: UUID?) -> Photo? { guard let id, let i = index[id] else { return nil }; return photos[i] }
    func update(_ id: UUID, _ change: (inout Photo) -> Void) {
        guard let i = index[id] else { return }
        objectWillChange.send()
        change(&store[i])
        store[i].modified = Date()
        revision &+= 1
        scheduleSave()
    }
    /// Resolves a photo's file inside Originals. A catalog edited by hand (or tampered with through a synced
    /// folder) must never make SBH read or trash anything outside the library, so unsafe paths map to a
    /// location that cannot exist.
    func url(for p: Photo) -> URL {
        if let l = p.linked { return Library.linkedURL(l) ?? originals.appendingPathComponent(".sbh-invalid-path") }
        guard Library.isSafeRelativePath(p.file) else { return originals.appendingPathComponent(".sbh-invalid-path") }
        return originals.appendingPathComponent(p.file)
    }

    // MARK: path safety
    /// A photo added without copying lives at a full path outside the library. Only plain absolute paths count
    /// (no "~", no "." / ".." parts), and such files are only read, except that "Import to Lightroom" moves the chosen ones into a "Selected" folder next to them when the user asks for it.
    nonisolated static func linkedURL(_ path: String) -> URL? {
        guard path.hasPrefix("/"), !path.contains("\0"), !path.contains("\\") else { return nil }
        for c in path.dropFirst().split(separator: "/", omittingEmptySubsequences: false) where c.isEmpty || c == "." || c == ".." { return nil }
        return URL(fileURLWithPath: path)
    }
    /// True when the photo's file can be opened right now (a linked photo's NAS or disk may be disconnected).
    func isAvailable(_ p: Photo) -> Bool { FileManager.default.fileExists(atPath: url(for: p).path) }
    /// A relative path made only of ordinary components: no absolute paths, no "~", no "." or "..", no empty parts.
    nonisolated static func isSafeRelativePath(_ s: String) -> Bool {
        if s.isEmpty || s.hasPrefix("/") || s.hasPrefix("~") || s.contains("\\") || s.contains("\0") { return false }
        for c in s.split(separator: "/", omittingEmptySubsequences: false) {
            if c.isEmpty || c == "." || c == ".." { return false }
        }
        return true
    }
    /// A single file name (no folders at all), e.g. an AI mask PNG inside Masks.
    nonisolated static func isSafeFileName(_ s: String) -> Bool { isSafeRelativePath(s) && !s.contains("/") }
    /// True when `url` really lives inside `folder`, after following symbolic links.
    nonisolated static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let f = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let u = url.resolvingSymlinksInPath().standardizedFileURL.path
        return u.hasPrefix(f.hasSuffix("/") ? f : f + "/")
    }

    // MARK: history (one small file per photo, loaded on demand)
    func history(for id: UUID) -> [HistoryStep] {
        let u = historyDir.appendingPathComponent("\(id.uuidString).json")
        return (try? JSONDecoder.sbh.decode([HistoryStep].self, from: Data(contentsOf: u))) ?? []
    }
    func saveHistory(_ h: [HistoryStep], for id: UUID) {
        let u = historyDir.appendingPathComponent("\(id.uuidString).json")
        let trimmed = h.count > 120 ? Array(h.prefix(1) + h.suffix(119)) : h
        if let d = try? JSONEncoder.sbh.encode(trimmed) { try? d.write(to: u, options: .atomic) }
    }

    // MARK: import
    static let imageTypes: [UTType] = [.image, .rawImage]

    /// copy: true copies every photo into Originals; false only remembers where it is (nothing is copied to this
    /// computer – for big jobs on a NAS or an external disk).
    func importFiles(_ urls: [URL], copy: Bool = true, completion: @escaping ([UUID], Int, Int) -> Void) {
        let files = Library.expand(urls)
        let existing = Set(photos.filter { $0.virtualCopy == nil }.map { "\($0.name)|\($0.fileSize)" })
        let origRoot = originals
        importProgress = (0, files.count)
        Task.detached(priority: .userInitiated) {
            var added: [Photo] = []
            var skipped = 0, failed = 0
            for (i, f) in files.enumerated() {
                await MainActor.run { self.importProgress = (i, files.count) }
                let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if existing.contains("\(f.lastPathComponent)|\(size)") { skipped += 1; continue }
                guard let info = Library.readInfo(f) else { failed += 1; continue }
                if !copy {
                    let path = f.standardizedFileURL.path
                    guard Library.linkedURL(path) != nil else { failed += 1; continue }
                    var p = Photo(file: "linked/\(UUID().uuidString)/\(f.lastPathComponent)", name: f.lastPathComponent)
                    p.linked = path
                    p.isRaw = info.isRaw; p.width = info.width; p.height = info.height; p.fileSize = size
                    p.captured = info.captured; p.exif = info.exif
                    added.append(p)
                    continue
                }
                let df = DateFormatter(); df.dateFormat = "yyyy/MM-dd"
                let sub = df.string(from: info.captured)
                let dir = origRoot.appendingPathComponent(sub, isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var dest = dir.appendingPathComponent(f.lastPathComponent)
                var n = 2
                while FileManager.default.fileExists(atPath: dest.path) {
                    dest = dir.appendingPathComponent("\(f.deletingPathExtension().lastPathComponent)-\(n).\(f.pathExtension)"); n += 1
                }
                do { try FileManager.default.copyItem(at: f, to: dest) } catch { failed += 1; continue }
                var p = Photo(file: "\(sub)/\(dest.lastPathComponent)", name: f.lastPathComponent)
                p.isRaw = info.isRaw; p.width = info.width; p.height = info.height; p.fileSize = size
                p.captured = info.captured; p.exif = info.exif
                added.append(p)
            }
            let final = added
            await MainActor.run {
                self.photos.append(contentsOf: final)
                self.reindex()
                if !final.isEmpty { self.lastImport = final.map(\.id) }
                self.importProgress = nil
                self.saveNow()
                completion(final.map(\.id), skipped, failed)
            }
        }
    }

    nonisolated static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let f as URL in en where isImage(f) { out.append(f) }
                }
            } else if isImage(u) { out.append(u) }
        }
        return out
    }
    nonisolated static func isImage(_ u: URL) -> Bool {
        guard let t = UTType(filenameExtension: u.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .image) || t.conforms(to: .rawImage)
    }
    nonisolated static func isRawURL(_ u: URL) -> Bool {
        UTType(filenameExtension: u.pathExtension.lowercased())?.conforms(to: .rawImage) ?? false
    }

    struct FileInfo { var width: Int; var height: Int; var isRaw: Bool; var captured: Date; var exif: ExifInfo }
    nonisolated static func readInfo(_ url: URL) -> FileInfo? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        var w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        var h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orient = props[kCGImagePropertyOrientation] as? Int ?? 1
        if orient >= 5 { swap(&w, &h) }
        let ex = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        var e = ExifInfo()
        let make = (tiff[kCGImagePropertyTIFFMake] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let model = (tiff[kCGImagePropertyTIFFModel] as? String ?? "").trimmingCharacters(in: .whitespaces)
        e.camera = model.hasPrefix(make) ? model : [make, model].filter { !$0.isEmpty }.joined(separator: " ")
        e.lens = (ex[kCGImagePropertyExifLensModel] as? String) ?? (aux[kCGImagePropertyExifAuxLensModel] as? String) ?? ""
        e.iso = (ex[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first ?? 0
        e.shutter = ex[kCGImagePropertyExifExposureTime] as? Double ?? 0
        e.aperture = ex[kCGImagePropertyExifFNumber] as? Double ?? 0
        e.focal = ex[kCGImagePropertyExifFocalLength] as? Double ?? 0
        e.exposureBias = ex[kCGImagePropertyExifExposureBiasValue] as? Double ?? 0
        var date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        if let s = ex[kCGImagePropertyExifDateTimeOriginal] as? String {
            let df = DateFormatter(); df.dateFormat = "yyyy:MM:dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX")
            if let d = df.date(from: s) { date = d }
        }
        return FileInfo(width: w, height: h, isRaw: isRawURL(url), captured: date, exif: e)
    }

    // MARK: catalog operations
    func remove(_ ids: Set<UUID>, deleteFiles: Bool) {
        let gone = photos.filter { ids.contains($0.id) }
        photos.removeAll { ids.contains($0.id) }
        reindex()
        for c in collections.indices { collections[c].photoIDs.removeAll { ids.contains($0) } }
        if deleteFiles {
            for p in gone where p.linked == nil && !photos.contains(where: { $0.file == p.file }) {
                let u = url(for: p)
                // Only ever move the library's own copy to the Trash — never anything outside Originals.
                guard Library.isSafeRelativePath(p.file), Library.isInside(u, originals) else {
                    NSLog("SBH: refused to delete a file outside the library: \(p.file)"); continue
                }
                try? FileManager.default.trashItem(at: u, resultingItemURL: nil)
            }
        }
        for p in gone { try? FileManager.default.removeItem(at: historyDir.appendingPathComponent("\(p.id.uuidString).json")) }
        saveNow()
    }
    func virtualCopy(of id: UUID) -> UUID? {
        guard let p = photo(id) else { return nil }
        var c = p
        c.id = UUID(); c.imported = Date(); c.snapshots = []
        c.virtualCopy = "Copy \(photos.filter { $0.file == p.file }.count + 1)"
        photos.append(c); reindex(); saveNow()
        return c.id
    }
}

extension JSONEncoder {
    static var sbh: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }
}
extension JSONDecoder {
    static var sbh: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

/// Where libraries can live. Google Drive for desktop mounts at ~/Library/CloudStorage/GoogleDrive-<account>/My Drive.
enum LibraryLocations {
    #if os(iOS)
    /// On iPhone the library lives in the app's own folder (Files app › On My iPhone › Editwise).
    static var phone: URL { named(in: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) }
    #else
    static var googleDrive: URL? {
        let cs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: cs, includingPropertiesForKeys: nil) else { return nil }
        for d in items where d.lastPathComponent.hasPrefix("GoogleDrive") {
            for name in ["My Drive", "Meine Ablage", "Mon Drive", "Mi unidad"] {
                let md = d.appendingPathComponent(name, isDirectory: true)
                if FileManager.default.fileExists(atPath: md.path) { return named(in: md) }
            }
        }
        return nil
    }
    static var pictures: URL {
        named(in: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true))
    }
    #endif
    /// The app was called "SBH - Shot by Haris" before 1.5. A library made then keeps its folder name, so another
    /// Mac choosing Google Drive still finds the same photos; new libraries are called "Editwise".
    static func named(in parent: URL) -> URL {
        let old = parent.appendingPathComponent("SBH - Shot by Haris", isDirectory: true)
        if FileManager.default.fileExists(atPath: old.appendingPathComponent("catalog.json").path) { return old }
        // the apps were called Bildfang and Blickfang before: their default library stays where it is
        let before = parent.appendingPathComponent(Edition.isCull ? "Blickfang" : "Bildfang", isDirectory: true)
        if FileManager.default.fileExists(atPath: before.appendingPathComponent("catalog.json").path) { return before }
        return parent.appendingPathComponent(Edition.isCull ? "Pickwise" : "Editwise", isDirectory: true)
    }
}
