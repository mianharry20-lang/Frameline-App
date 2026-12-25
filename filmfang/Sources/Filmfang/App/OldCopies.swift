#if os(macOS)
import AppKit

/// Installing a new version (or a renamed one: Bildfang → Editwise, Blickfang → Pickwise, Filmfang → Cinera,
/// Shotfang → Trimly) leaves the old app and the unzipped copy in Downloads behind, so the app shows twice in
/// Spotlight and Launchpad. When the copy in Applications starts it replaces them: copies of itself that are not
/// newer go to the Trash (license, libraries and settings belong to the app's ID and stay). A newer copy is
/// only removed when the person says so.
enum OldCopies {
    static func check() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("-SBH") || $0.hasPrefix("--") }) { return }   // tests
        let me = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard me.path.hasPrefix("/Applications/") else { return }        // only the installed copy cleans up
        let fm = FileManager.default
        let others = Array(Set(NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).map { $0.resolvingSymlinksInPath().standardizedFileURL }))
            .filter { $0 != me && !$0.path.contains("/.Trash/") && !$0.path.hasPrefix("/Volumes/") && fm.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
        guard !others.isEmpty else { return }
        let myVersion = version(Bundle.main)
        let older = others.filter { version(Bundle(url: $0)) <= myVersion }
        let newer = others.filter { version(Bundle(url: $0)) > myVersion }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? me.deletingPathExtension().lastPathComponent
        let short: (URL) -> String = { "• " + $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
        var replaced: [URL] = [], left: [URL] = []
        for u in older { if (try? fm.trashItem(at: u, resultingItemURL: nil)) != nil { replaced.append(u) } else { left.append(u) } }
        if !replaced.isEmpty || !left.isEmpty {
            let a = NSAlert()
            a.messageText = "\(name) replaced the older version"
            var t = ""
            if !replaced.isEmpty { t += "Moved to the Trash:\n" + replaced.map(short).joined(separator: "\n") + "\n\nYour license, libraries, photos and settings are kept." }
            if !left.isEmpty { t += (t.isEmpty ? "" : "\n\n") + "Could not be moved (drag them to the Trash in Finder):\n" + left.map(short).joined(separator: "\n") }
            a.informativeText = t
            a.runModal()
        }
        guard !newer.isEmpty else { return }
        let key = "oldCopies.kept", sig = newer.map(\.path).joined(separator: "\n")
        if UserDefaults.standard.string(forKey: key) == sig { return }
        let b = NSAlert()
        b.messageText = "A newer copy of \(name) is on this Mac"
        b.informativeText = newer.map(short).joined(separator: "\n") + "\n\nThis one in Applications is older. Move the newer copy to the Trash anyway?"
        b.addButton(withTitle: "Keep Both"); b.addButton(withTitle: "Move to Trash")
        if b.runModal() == .alertSecondButtonReturn { for u in newer { try? fm.trashItem(at: u, resultingItemURL: nil) } }
        else { UserDefaults.standard.set(sig, forKey: key) }
    }

    /// Version for comparing copies: (short version, build number).
    private static func version(_ b: Bundle?) -> [Int] {
        let v = (b?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0").split(separator: ".").map { Int($0) ?? 0 }
        let build = Int(b?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
        return Array((v + [0, 0, 0]).prefix(3)) + [build]
    }
}

private func <= (a: [Int], b: [Int]) -> Bool { !(a > b) }
private func > (a: [Int], b: [Int]) -> Bool {
    for (x, y) in zip(a, b) where x != y { return x > y }
    return a.count > b.count
}
#endif
