import Foundation
import AppKit

/// Check for Updates (Bildfang menu) plus an automatic check at most once a day when Bildfang starts
/// (can be turned off in the menu). One plain download of a small public file; nothing about the user,
/// the Mac or the licence is sent. Same file as the Windows app.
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

    /// Automatic check on start: on by default, at most once every 20 hours.
    static var auto: Bool {
        get { UserDefaults.standard.object(forKey: "update.auto") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "update.auto") }
    }
    /// A version the user chose to skip is not announced again by the automatic check.
    static var skipped: String { UserDefaults.standard.string(forKey: "update.skip") ?? "" }
    static func autoDue(now: Date = Date()) -> Bool {
        let last = UserDefaults.standard.double(forKey: "update.last")
        return auto && (last == 0 || now.timeIntervalSince1970 - last > 20 * 3600 || now.timeIntervalSince1970 < last)
    }
    /// What the automatic check should announce: only a newer version that was not skipped.
    static func shouldAnnounce(_ info: Info, skipped: String) -> Bool { info.newer && compare(info.latest, skipped) != 0 }

    static func fetch() async -> Result<Info, Error>? {
        var s = UserDefaults.standard.string(forKey: "update.url")?.trimmingCharacters(in: .whitespaces) ?? ""
        if s.isEmpty { s = defaultURL }
        guard s.lowercased().hasPrefix("https://"), let url = URL(string: s) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("Bildfang-update-check", forHTTPHeaderField: "User-Agent")
        req.httpShouldHandleCookies = false
        do {
            let (d, _) = try await URLSession(configuration: .ephemeral).data(for: req)
            guard let i = parse(d, platform: "mac", current: current) else { return .failure(URLError(.cannotParseResponse)) }
            return .success(i)
        } catch { return .failure(error) }
    }

    @MainActor static func run() {
        Task {
            guard let r = await fetch() else { alert("Check for Updates", "The update address must start with https://"); return }
            guard case .success(let info) = r else {
                if case .failure(let e) = r, (e as? URLError)?.code == .cannotParseResponse { alert("Check for Updates", "The update file could not be read."); return }
                alert("Check for Updates", "No connection to the update address. You can try again later; Bildfang works fine without it."); return
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "update.last")
            if !info.newer { alert("Check for Updates", "You have the latest version (\(current))."); return }
            announce(info, automatic: false)
        }
    }

    /// Called a few seconds after Bildfang has opened. Silent unless a new version is out.
    @MainActor static func autoCheck(state: AppState) {
        guard autoDue(), !Branding.automated else { return }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let r = await fetch(), case .success(let info) = r else { return }   // offline: try again next start
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "update.last")
            guard shouldAnnounce(info, skipped: skipped) else { return }
            // Wait until no sheet, splash or question is on screen.
            var waited = 0
            while waited < 600, state.splashQuote != nil || state.showBranding || state.showActivation || state.needsLibraryChoice || NSApp.modalWindow != nil {
                try? await Task.sleep(nanoseconds: 1_000_000_000); waited += 1
            }
            announce(info, automatic: true)
        }
    }

    @MainActor static func announce(_ info: Info, automatic: Bool) {
        let a = NSAlert(); a.messageText = "Bildfang \(info.latest) is available"
        a.informativeText = "You have \(current).\n\n\(info.notes)\n\nYour library, edits and licence stay as they are when you update: download the new version and replace the old app."
            + (info.download.isEmpty ? "\n\nAsk Bildfang support for the download link." : "")
        if !info.download.isEmpty { a.addButton(withTitle: "Download Update"); a.addButton(withTitle: "Later") } else { a.addButton(withTitle: "OK") }
        if automatic { a.addButton(withTitle: "Skip This Version") }
        a.showsSuppressionButton = automatic
        a.suppressionButton?.title = "Check for updates automatically"
        a.suppressionButton?.state = .on
        let r = a.runModal()
        if automatic, a.suppressionButton?.state == .off { auto = false }
        if !info.download.isEmpty, r == .alertFirstButtonReturn, let u = URL(string: info.download) { NSWorkspace.shared.open(u) }
        else if automatic, r == (info.download.isEmpty ? .alertSecondButtonReturn : .alertThirdButtonReturn) {
            UserDefaults.standard.set(info.latest, forKey: "update.skip")
        }
    }

    @MainActor static func alert(_ t: String, _ m: String) {
        let a = NSAlert(); a.messageText = t; a.informativeText = m; a.runModal()
    }
}
