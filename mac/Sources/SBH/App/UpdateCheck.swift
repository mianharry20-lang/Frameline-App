import Foundation
import AppKit

/// Check for Updates (Bildfang menu): only when clicked. One plain download of a small public file;
/// nothing about the user, the Mac or the licence is sent. Same file as the Windows app.
enum UpdateCheck {
    static let defaultURL = "https://raw.githubusercontent.com/mianharry20-lang/Frameline-App/HEAD/update.json"
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    struct Info { var latest: String; var download: String; var notes: String; var newer: Bool }

    static func compare(_ a: String, _ b: String) -> Int {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".", omittingEmptySubsequences: false)
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let u = i < x.count ? x[i] : 0, v = i < y.count ? y[i] : 0
            if u != v { return u < v ? -1 : 1 }
        }
        return 0
    }

    static func parse(_ data: Data, platform: String, current: String) -> Info? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let p = root[platform] as? [String: Any],
              let v = p["version"] as? String, !v.isEmpty else { return nil }
        var dl = p["download"] as? String ?? ""
        if !dl.lowercased().hasPrefix("https://") { dl = "" }
        return Info(latest: v, download: dl, notes: root["notes"] as? String ?? "", newer: compare(v, current) > 0)
    }

    @MainActor static func run() {
        var s = UserDefaults.standard.string(forKey: "update.url")?.trimmingCharacters(in: .whitespaces) ?? ""
        if s.isEmpty { s = defaultURL }
        guard s.lowercased().hasPrefix("https://"), let url = URL(string: s) else { alert("Check for Updates", "The update address must start with https://"); return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("Bildfang-update-check", forHTTPHeaderField: "User-Agent")
        req.httpShouldHandleCookies = false
        Task {
            let result: Info?
            do { let (d, _) = try await URLSession(configuration: .ephemeral).data(for: req); result = parse(d, platform: "mac", current: current) }
            catch { alert("Check for Updates", "No connection to the update address. You can try again later; Bildfang works fine without it."); return }
            guard let info = result else { alert("Check for Updates", "The update file could not be read."); return }
            if !info.newer { alert("Check for Updates", "You have the latest version (\(current))."); return }
            let a = NSAlert(); a.messageText = "Bildfang \(info.latest) is available"
            a.informativeText = "You have \(current).\n\n\(info.notes)\n\nYour library, edits and licence stay as they are when you update." + (info.download.isEmpty ? "\n\nAsk Bildfang support for the download link." : "")
            if !info.download.isEmpty { a.addButton(withTitle: "Download"); a.addButton(withTitle: "Later") } else { a.addButton(withTitle: "OK") }
            if a.runModal() == .alertFirstButtonReturn, !info.download.isEmpty, let u = URL(string: info.download) { NSWorkspace.shared.open(u) }
        }
    }

    @MainActor static func alert(_ t: String, _ m: String) {
        let a = NSAlert(); a.messageText = t; a.informativeText = m; a.runModal()
    }
}
