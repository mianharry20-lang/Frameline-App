import Foundation
#if os(macOS)
import AppKit
#endif

/// Editwise (editing) and Pickwise (culling only) are the same program started from two app bundles.
enum Edition {
    static let blickfangID = "com.shotbyharis.blickfang"
    /// Pickwise: Library and AI Cull only, sends the picks to Lightroom Classic.
    static let isCull: Bool = Bundle.main.bundleIdentifier == blickfangID || CommandLine.arguments.contains("--blickfang")
}

#if os(macOS)
/// One click from Pickwise to Lightroom Classic. The "Pickwise Link" plug-in (installed into Lightroom's Modules
/// folder by Pickwise) watches a small inbox; Pickwise writes the list of photos there and opens Lightroom.
/// Lightroom adds the files where they are: no copy, no conversion, original quality.
enum LightroomLink {
    static var inbox: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Blickfang/Lightroom Inbox", isDirectory: true)
    }
    static var modules: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Adobe/Lightroom/Modules", isDirectory: true)
    }
    static var installedPlugin: URL { modules.appendingPathComponent("Pickwise.lrplugin", isDirectory: true) }
    static var bundledPlugin: URL? { Bundle.main.url(forResource: "Pickwise", withExtension: "lrplugin") }

    /// Lightroom Classic on this Mac ("/Applications/Adobe Lightroom Classic/Adobe Lightroom Classic.app").
    static func lightroomApp() -> URL? {
        for root in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
            for d in items.filter({ $0.hasPrefix("Adobe Lightroom Classic") }).sorted(by: >) {
                let dir = root + "/" + d
                if d.hasSuffix(".app") { return URL(fileURLWithPath: dir) }
                if let apps = try? FileManager.default.contentsOfDirectory(atPath: dir),
                   let a = apps.first(where: { $0.hasPrefix("Adobe Lightroom Classic") && $0.hasSuffix(".app") }) {
                    return URL(fileURLWithPath: dir + "/" + a)
                }
            }
        }
        return nil
    }
    /// Adobe Lightroom (the cloud one, not Classic).
    static func lightroomCloudApp() -> URL? {
        for p in ["/Applications/Adobe Lightroom/Adobe Lightroom.app", "/Applications/Adobe Lightroom CC/Adobe Lightroom CC.app",
                  "/Applications/Adobe Lightroom.app", NSHomeDirectory() + "/Applications/Adobe Lightroom/Adobe Lightroom.app"]
            where FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.adobe.lrmobilephone")
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.adobe.mas.lightroomCC")
    }
    /// Lightroom (cloud) has no plug-ins: the files are handed to it and it opens its Add Photos window with them.
    static func sendToLightroomCloud(_ files: [URL]) throws -> String {
        guard let lr = lightroomCloudApp() else {
            throw NSError(domain: "Pickwise", code: 5, userInfo: [NSLocalizedDescriptionKey: "Adobe Lightroom was not found in Applications."])
        }
        NSWorkspace.shared.open(files, withApplicationAt: lr, configuration: NSWorkspace.OpenConfiguration())
        return "\(files.count) photos handed to Lightroom: click Add in its window (original files)."
    }

    /// Moves (cut and paste, not copy) each file into a "Selected" folder inside the folder it is in, together
    /// with its .xmp sidecar. Returns old path → new path for the files that moved.
    static func moveIntoSelected(_ files: [URL], folderName: String = "Selected") -> (moved: [String: String], failed: Int) {
        let fm = FileManager.default
        var moved: [String: String] = [:], failed = 0
        for f in files {
            let parent = f.deletingLastPathComponent()
            if parent.lastPathComponent == folderName { continue }             // already sorted
            let dest = parent.appendingPathComponent(folderName, isDirectory: true)
            do {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                var target = dest.appendingPathComponent(f.lastPathComponent)
                var n = 2
                while fm.fileExists(atPath: target.path) {
                    target = dest.appendingPathComponent("\(f.deletingPathExtension().lastPathComponent)-\(n).\(f.pathExtension)"); n += 1
                }
                try fm.moveItem(at: f, to: target)
                let side = f.deletingPathExtension().appendingPathExtension("xmp")
                let sideTo = target.deletingPathExtension().appendingPathExtension("xmp")
                if fm.fileExists(atPath: side.path), !fm.fileExists(atPath: sideTo.path) { try? fm.moveItem(at: side, to: sideTo) }
                moved[f.path] = target.path
            } catch { failed += 1 }
        }
        return (moved, failed)
    }

    static var lightroomRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { ($0.localizedName ?? "").hasPrefix("Adobe Lightroom Classic") || $0.bundleIdentifier == "com.adobe.LightroomClassicCC7" }
    }

    /// Installs or updates the plug-in. Returns true when it was not there before (Lightroom must be restarted once).
    @discardableResult static func installPlugin() throws -> Bool {
        guard let src = bundledPlugin else { throw NSError(domain: "Pickwise", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Lightroom plug-in is missing from Pickwise."]) }
        let fm = FileManager.default
        // the plug-in from before the rename reads the same inbox: two of them would add every photo twice
        let old = modules.appendingPathComponent("Blickfang.lrplugin", isDirectory: true)
        let hadOld = fm.fileExists(atPath: old.path)
        if hadOld { try? fm.removeItem(at: old) }
        let isNew = !fm.fileExists(atPath: installedPlugin.path) && !hadOld
        if !isNew, samePlugin(src, installedPlugin) { return false }
        try fm.createDirectory(at: modules, withIntermediateDirectories: true)
        if fm.fileExists(atPath: installedPlugin.path) { try fm.removeItem(at: installedPlugin) }
        try fm.copyItem(at: src, to: installedPlugin)
        return isNew
    }

    private static func samePlugin(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: a.path),
              let other = try? fm.contentsOfDirectory(atPath: b.path), Set(names) == Set(other) else { return false }
        return names.allSatisfy { fm.contentsEqual(atPath: a.appendingPathComponent($0).path, andPath: b.appendingPathComponent($0).path) }
    }

    struct Item { var path: String; var flag: Int; var stars: Int }

    /// Sends the photos and opens Lightroom. Returns a message for the user.
    static func send(_ items: [Item], collection: String) throws -> String {
        guard !items.isEmpty else { return "Select photos (or flag picks) first." }
        guard let lr = lightroomApp() else {
            throw NSError(domain: "Pickwise", code: 2, userInfo: [NSLocalizedDescriptionKey: "Adobe Lightroom Classic was not found in Applications."])
        }
        let wasRunning = lightroomRunning
        let isNew = try installPlugin()
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        var text = "collection\t\(collection.replacingOccurrences(of: "\t", with: " "))\n"
        for it in items { text += "\(it.path)\t\(it.flag)\t\(it.stars)\n" }
        let name = "send-\(Int(Date().timeIntervalSince1970 * 1000))"
        let part = inbox.appendingPathComponent(name + ".part"), done = inbox.appendingPathComponent(name + ".txt")
        try text.write(to: part, atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: part, to: done)                 // the plug-in only reads complete lists
        NSWorkspace.shared.openApplication(at: lr, configuration: NSWorkspace.OpenConfiguration())
        if isNew && wasRunning {
            return "The Pickwise Link plug-in was just installed: quit Lightroom Classic once and open it again. The \(items.count) photos are waiting and arrive then."
        }
        return "\(items.count) photo\(items.count == 1 ? "" : "s") sent to Lightroom Classic (collection “\(collection)”), original files, no copy."
    }
}
#endif
