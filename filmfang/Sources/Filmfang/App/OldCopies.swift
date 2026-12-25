#if os(macOS)
import AppKit
import CoreServices

/// After installing a new version, the unzipped copy in Downloads (or an older copy elsewhere) still shows up in
/// Spotlight and Launchpad, so the app appears twice. When the copy in Applications starts, it finds the other
/// copies of itself and offers to move them to the Trash (asked once per set of copies).
enum OldCopies {
    static func check() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("-SBH") || $0.hasPrefix("--") }) { return }   // tests
        let me = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard me.path.hasPrefix("/Applications/") else { return }        // only the installed copy cleans up
        let found = (LSCopyApplicationURLsForBundleIdentifier(id as CFString, nil)?.takeRetainedValue() as? [URL]) ?? []
        let fm = FileManager.default
        let others = Array(Set(found.map { $0.resolvingSymlinksInPath().standardizedFileURL })).filter {
            $0 != me && !$0.path.contains("/.Trash/") && !$0.path.hasPrefix("/Volumes/") && fm.fileExists(atPath: $0.path)
        }.sorted { $0.path < $1.path }
        guard !others.isEmpty else { return }
        let key = "oldCopies.kept"
        let sig = others.map(\.path).joined(separator: "\n")
        if UserDefaults.standard.string(forKey: key) == sig { return }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? me.deletingPathExtension().lastPathComponent
        let a = NSAlert()
        a.messageText = "Other copies of \(name) found"
        a.informativeText = "This is the copy in Applications. These other copies make \(name) show up twice in Spotlight and Launchpad:\n\n"
            + others.map { "• " + $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }.joined(separator: "\n")
            + "\n\nMove them to the Trash? Your libraries and photos are not touched."
        a.addButton(withTitle: "Move to Trash")
        a.addButton(withTitle: "Keep")
        if a.runModal() == .alertFirstButtonReturn {
            var left: [String] = []
            for u in others { if (try? fm.trashItem(at: u, resultingItemURL: nil)) == nil { left.append(u.path) } }
            if !left.isEmpty {
                let b = NSAlert(); b.messageText = "Some copies could not be moved"
                b.informativeText = left.joined(separator: "\n") + "\n\nDrag them to the Trash in Finder."
                b.runModal()
            }
        } else {
            UserDefaults.standard.set(sig, forKey: key)
        }
    }
}
#endif
