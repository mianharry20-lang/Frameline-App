import SwiftUI
import AppKit

/// Adds SBH as a connector to the Claude desktop app, so Claude can see and edit photos using the
/// person's own Claude plan (Free, Pro, Max): no API key and no extra payment.
enum ClaudeDesktopConfig {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }
    static var claudeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
            || FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path)
    }
    static var executable: String { Bundle.main.executablePath ?? "" }
    /// Apps opened straight from Downloads run from a temporary random path; the connector needs a fixed one.
    static var translocated: Bool { executable.contains("/AppTranslocation/") }

    static func isConnected() -> Bool {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = (o["mcpServers"] as? [String: Any])?["editwise"] as? [String: Any] else { return false }
        guard (s["command"] as? String) == executable else { return false }
        // connected = Claude carries this Mac's pairing key (older entries without one must connect again)
        let args = s["args"] as? [String] ?? []
        guard let i = args.firstIndex(of: "--pair"), i + 1 < args.count, let mine = ClaudePairing.stored() else { return false }
        return args[i + 1] == mine
    }

    /// After the rename (Bildfang → Editwise): a connection made with the old app keeps working. The "bildfang"
    /// entry in Claude's settings becomes "editwise" with this app's path and the same pairing key, and Claude Code
    /// is told the same. Nothing happens when the old app was never connected.
    static func migrateFromOldName() {
        guard !Edition.isCull, !translocated, let d = try? Data(contentsOf: url),
              var root = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              var servers = root["mcpServers"] as? [String: Any], let old = servers["bildfang"] as? [String: Any] else { return }
        var entry = old
        entry["command"] = executable
        servers.removeValue(forKey: "bildfang")
        if servers["editwise"] == nil { servers["editwise"] = entry }
        root["mcpServers"] = servers
        try? d.write(to: url.deletingLastPathComponent().appendingPathComponent("claude_desktop_config.before-editwise.json"))
        if let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]) {
            try? out.write(to: url, options: .atomic)
        }
        if UserDefaults.standard.string(forKey: "claudeTarget") == "code", let claude = claudeCLI(), let pair = ClaudePairing.stored() {
            let exe = executable
            DispatchQueue.global(qos: .utility).async {
                _ = Self.run(claude, ["mcp", "remove", "--scope", "user", "bildfang"])
                _ = Self.run(claude, ["mcp", "add", "--scope", "user", "editwise", "--", exe, "--mcp", "--pair", pair])
            }
        }
    }

    /// The app path Claude was told to start, if Editwise is in Claude's settings at all.
    static func connectedPath() -> String? {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = (o["mcpServers"] as? [String: Any])?["editwise"] as? [String: Any] else { return nil }
        return s["command"] as? String
    }

    /// Starts this app's connector the way Claude does and asks it for its tools.
    /// Returns the number of tools, or a reason it failed.
    static func selfTest() -> Result<Int, SBHError> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["--mcp"]
        let input = Pipe(), output = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(SBHError("The connector could not start: \(error.localizedDescription)")) }
        let msgs = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"editwise-check","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#,
        ]
        input.fileHandleForWriting.write(Data((msgs.joined(separator: "\n") + "\n").utf8))
        try? input.fileHandleForWriting.close()
        final class Box: @unchecked Sendable { var data = Data() }
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        let reader = output.fileHandleForReading
        DispatchQueue.global().async { box.data = reader.readDataToEndOfFile(); done.signal() }
        if done.wait(timeout: .now() + 8) == .timedOut { p.terminate(); return .failure(SBHError("The connector did not answer in time.")) }
        for line in box.data.split(separator: 10) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], (o["id"] as? Int) == 2,
                  let tools = (o["result"] as? [String: Any])?["tools"] as? [Any] else { continue }
            return .success(tools.count)
        }
        return .failure(SBHError("The connector started but did not list its tools."))
    }

    /// The last problem Claude logged about Editwise, if any.
    static func claudeLogProblem() -> String? {
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Claude/mcp-server-editwise.log")
        guard let d = try? Data(contentsOf: log) else { return nil }
        let tail = String(decoding: d.suffix(6000), as: UTF8.self)
        return tail.split(separator: "\n").last { $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("disconnected") }
            .map { String($0.suffix(300)) }
    }

    /// Adds or updates only the "editwise" entry (and removes the old "sbh" one from before the rename); every other setting in the file is kept. A backup is written first.
    /// Only an activated Editwise can connect: the pairing key is made for its license number.
    static func connect() throws {
        let (lic, info) = LicenseStore.current()
        guard lic == .valid, let serial = info?.serial else {
            throw NSError(domain: "SBH", code: 3, userInfo: [NSLocalizedDescriptionKey: "Claude can be connected with an activated Editwise license only. Activate Editwise first (the free trial does not include Claude)."])
        }
        _ = serial
        let pair = try newPairing()
        UserDefaults.standard.set("desktop", forKey: "claudeTarget")
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var root: [String: Any] = [:]
        if let d = try? Data(contentsOf: url), !d.isEmpty {
            guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                throw NSError(domain: "SBH", code: 1, userInfo: [NSLocalizedDescriptionKey: "Claude's settings file is not valid JSON, so Editwise left it alone."])
            }
            root = o
            try? d.write(to: url.deletingLastPathComponent().appendingPathComponent("claude_desktop_config.before-editwise.json"))
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        for old in ["sbh", "frameline", "bildfang"] { servers.removeValue(forKey: old) }   // entries from before the renames
        servers["editwise"] = ["command": executable, "args": ["--mcp", "--pair", pair]]
        root["mcpServers"] = servers
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try out.write(to: url, options: .atomic)
    }

    /// Claude Code (the terminal app): adds Editwise with `claude mcp add`, so Claude Code uses it with the
    /// customer's own Claude Code login or API key.
    static func connectClaudeCode() throws -> String {
        let pair = try newPairing()
        let cmd = ["mcp", "add", "--scope", "user", "editwise", "--", executable, "--mcp", "--pair", pair]
        let shown = "claude " + cmd.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
        guard let claude = claudeCLI() else {
            UserDefaults.standard.set("code", forKey: "claudeTarget")
            return "Claude Code was not found on this Mac. Install it (claude.ai/code), then run this in Terminal:\n\(shown)"
        }
        _ = run(claude, ["mcp", "remove", "--scope", "user", "editwise"])
        let (ok, out) = run(claude, cmd)
        guard ok else { throw NSError(domain: "SBH", code: 4, userInfo: [NSLocalizedDescriptionKey: "Claude Code did not accept Editwise: \(out.prefix(300))\nYou can run it yourself:\n\(shown)"]) }
        UserDefaults.standard.set("code", forKey: "claudeTarget")
        return "Added to Claude Code. Start `claude` in Terminal and ask it to edit photos in Editwise (check with /mcp)."
    }
    /// Any other Claude / MCP app the customer chooses: the setup to paste there.
    static func customSetup() throws -> String {
        let pair = try newPairing()
        UserDefaults.standard.set("custom", forKey: "claudeTarget")
        let entry: [String: Any] = ["mcpServers": ["editwise": ["command": executable, "args": ["--mcp", "--pair", pair]]]]
        let d = (try? JSONSerialization.data(withJSONObject: entry, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
    /// Connected to Claude Code or a custom app (the pairing exists and that was the choice).
    static var connectedElsewhere: Bool {
        ClaudePairing.stored() != nil && ["code", "custom"].contains(UserDefaults.standard.string(forKey: "claudeTarget") ?? "")
    }
    private static func newPairing() throws -> String {
        let (lic, info) = LicenseStore.current()
        guard lic == .valid, let serial = info?.serial else {
            throw NSError(domain: "SBH", code: 3, userInfo: [NSLocalizedDescriptionKey: "Claude can be connected with an activated Editwise license only. Activate Editwise first (the free trial does not include Claude)."])
        }
        return ClaudePairing.create(serial: serial)
    }
    static func claudeCLI() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", home + "/.claude/local/claude", home + "/.local/bin/claude", home + "/.npm-global/bin/claude"]
            where FileManager.default.isExecutableFile(atPath: p) { return p }
        return nil
    }
    private static func run(_ exe: String, _ args: [String]) -> (Bool, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        do { try p.run() } catch { return (false, error.localizedDescription) }
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    static func disconnect() throws {
        UserDefaults.standard.removeObject(forKey: "claudeTarget")
        if let claude = claudeCLI() { _ = run(claude, ["mcp", "remove", "--scope", "user", "editwise"]) }
        ClaudePairing.remove()
        guard let d = try? Data(contentsOf: url), var root = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers.removeValue(forKey: "sbh"); servers.removeValue(forKey: "frameline"); servers.removeValue(forKey: "editwise")
        root["mcpServers"] = servers
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: url, options: .atomic)
    }
}

struct ClaudeConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var connected = ClaudeDesktopConfig.isConnected() || ClaudeDesktopConfig.connectedElsewhere
    @State private var message: String?
    @State private var testing = false
    @State private var target = UserDefaults.standard.string(forKey: "claudeTarget") ?? "desktop"
    @State private var customJSON = ""
    private let licensed = LicenseStore.current().0 == .valid
    private let stale: Bool = {
        if let p = ClaudeDesktopConfig.connectedPath() { return p != ClaudeDesktopConfig.executable }
        return false
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.accentGradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Edit with Claude").font(.system(size: 16, weight: .semibold))
                    Text("Talk to Claude in the Claude app; it sees and edits your photos in Editwise.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                bullet("Uses the Claude plan you already have (Free, Pro or Max). No API key, nothing extra to pay.")
                bullet("Claude can change sliders, apply presets, make presets from a screenshot, rate, flag and run AI Cull.")
                bullet("Every edit appears live, is saved in History as “Claude: …” and can be undone.")
                bullet("Client privacy: Claude never sees your photos, file names, camera / GPS details, dates, keywords or captions. Editwise only listens on this Mac, and only while Claude is connected.")
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Install the Claude app for Mac (claude.ai/download) and sign in.")
                    Text("2. Click Connect below.")
                    Text("3. Quit Claude completely (⌘Q, not just the red button) and open it again.")
                    Text("4. In a new chat, click the “+” (or the sliders icon) under the message box → Connectors, and make sure Editwise is switched on. Claude → Settings → Developer should show Editwise as running.")
                    Text("5. Ask for example: “Make the photo open in Editwise warmer and brighter.”")
                }
                .font(.system(size: 11.5)).frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            if ClaudeDesktopConfig.translocated {
                Label("Move Editwise to the Applications folder first, then open it from there and connect again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange)
            }
            if stale {
                Label("Claude is set up for another copy of Editwise (it was moved or updated). Click Connect Again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !ClaudeDesktopConfig.claudeInstalled {
                Label("The Claude app for Mac was not found. Install it from claude.ai/download first.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Connect to", selection: $target) {
                Text("Claude app").tag("desktop")
                Text("Claude Code").tag("code")
                Text("Other (custom)").tag("custom")
            }
            .pickerStyle(.segmented)
            Text(target == "desktop" ? "Uses the Claude app on this Mac and the Claude account signed in there (Free, Pro or Max)."
                 : target == "code" ? "Uses Claude Code in Terminal with its own login or API key."
                 : "For any other Claude or MCP app you choose: paste the setup below into it.")
                .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Label("Claude always runs on the customer's own subscription or key, whichever app is chosen. Editwise has no Claude account or key of its own.", systemImage: "person.badge.key.fill")
                .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if target == "custom" && !customJSON.isEmpty {
                ScrollView { Text(customJSON).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 90).padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Theme.fill))
                SmallButton("Copy setup") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(customJSON, forType: .string) }
            }
            if !licensed {
                Label("Claude is for activated Editwise licenses. Activate Editwise with your license key to connect your own Claude.", systemImage: "lock.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if connected, let serial = LicenseStore.current().1?.serial {
                Label("Paired with this Mac for license #\(serial). Other Macs, copies or trials cannot use this connection.", systemImage: "lock.shield.fill")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message).font(.system(size: 11.5)).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if connected {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12, weight: .medium))
                    Button("Disconnect") {
                        do { try ClaudeDesktopConfig.disconnect(); ClaudeBridge.shared.stop(); connected = false; message = "Removed. Editwise no longer listens for Claude. Restart Claude to finish." }
                        catch { message = error.localizedDescription }
                    }
                }
                Spacer()
                Button(testing ? "Testing…" : "Test Connection") { test() }.disabled(testing)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(connected ? "Connect Again" : "Connect") {
                    do {
                        switch target {
                        case "code": message = try ClaudeDesktopConfig.connectClaudeCode()
                        case "custom": customJSON = try ClaudeDesktopConfig.customSetup(); message = "Paste this setup into your Claude / MCP app, then restart it. The pairing key works only with this licensed copy on this Mac."
                        default:
                            try ClaudeDesktopConfig.connect()
                            message = "Done. Now quit Claude (⌘Q) and open it again. In a new chat, Editwise is under “+” → Connectors (or the sliders icon)."
                        }
                        if let s = ClaudeBridge.shared.state { ClaudeBridge.shared.start(state: s) }
                        connected = true
                    } catch { message = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled((ClaudeDesktopConfig.translocated && target != "custom") || !licensed)
            }
        }
        .padding(22)
        .frame(width: 540)
    }

    func test() {
        testing = true; message = nil
        Task { @MainActor in
            let (r, problem, inConfig) = await Task.detached {
                (ClaudeDesktopConfig.selfTest(), ClaudeDesktopConfig.claudeLogProblem(), ClaudeDesktopConfig.isConnected())
            }.value
            do {
                testing = false
                switch r {
                case .success(let n):
                    var t = "Editwise's connector works (\(n) tools)."
                    t += inConfig ? " Claude is set up to use it: quit Claude with ⌘Q and open it again if Editwise is not under “+” → Connectors yet."
                                  : " Claude is not set up yet: click Connect."
                    if let problem { t += "\nClaude's last message about Editwise: \(problem)" }
                    message = t
                case .failure(let e):
                    message = e.localizedDescription + (problem.map { "\nClaude's log: \($0)" } ?? "")
                }
            }
        }
    }

    func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent).padding(.top, 2)
            Text(s).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
