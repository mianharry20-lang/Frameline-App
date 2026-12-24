import Foundation
#if os(macOS)
import AppKit
#endif

/// Bildfang (editing) and Blickfang (culling only) are the same program started from two app bundles.
enum Edition {
    static let blickfangID = "com.shotbyharis.blickfang"
    /// Blickfang: Library and AI Cull only, sends the picks to Lightroom Classic.
    static let isCull: Bool = Bundle.main.bundleIdentifier == blickfangID || CommandLine.arguments.contains("--blickfang")
}

#if os(macOS)
/// One click from Blickfang to Lightroom Classic. The "Blickfang Link" plug-in (installed into Lightroom's Modules
/// folder by Blickfang) watches a small inbox; Blickfang writes the list of photos there and opens Lightroom.
/// Lightroom adds the files where they are: no copy, no conversion, original quality.
enum LightroomLink {
    static var inbox: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Blickfang/Lightroom Inbox", isDirectory: true)
    }
    static var modules: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Adobe/Lightroom/Modules", isDirectory: true)
    }
    static var installedPlugin: URL { modules.appendingPathComponent("Blickfang.lrplugin", isDirectory: true) }
    static var bundledPlugin: URL? { Bundle.main.url(forResource: "Blickfang", withExtension: "lrplugin") }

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
    static var lightroomRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { ($0.localizedName ?? "").hasPrefix("Adobe Lightroom Classic") || $0.bundleIdentifier == "com.adobe.LightroomClassicCC7" }
    }

    /// Installs or updates the plug-in. Returns true when it was not there before (Lightroom must be restarted once).
    @discardableResult static func installPlugin() throws -> Bool {
        guard let src = bundledPlugin else { throw NSError(domain: "Blickfang", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Lightroom plug-in is missing from Blickfang."]) }
        let fm = FileManager.default
        let isNew = !fm.fileExists(atPath: installedPlugin.path)
        try fm.createDirectory(at: modules, withIntermediateDirectories: true)
        if fm.fileExists(atPath: installedPlugin.path) { try fm.removeItem(at: installedPlugin) }
        try fm.copyItem(at: src, to: installedPlugin)
        return isNew
    }

    struct Item { var path: String; var flag: Int; var stars: Int }

    /// Sends the photos and opens Lightroom. Returns a message for the user.
    static func send(_ items: [Item], collection: String) throws -> String {
        guard !items.isEmpty else { return "Select photos (or flag picks) first." }
        guard let lr = lightroomApp() else {
            throw NSError(domain: "Blickfang", code: 2, userInfo: [NSLocalizedDescriptionKey: "Adobe Lightroom Classic was not found in Applications."])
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
            return "The Blickfang Link plug-in was just installed: quit Lightroom Classic once and open it again. The \(items.count) photos are waiting and arrive then."
        }
        return "\(items.count) photo\(items.count == 1 ? "" : "s") sent to Lightroom Classic (collection “\(collection)”), original files, no copy."
    }
}
#endif
