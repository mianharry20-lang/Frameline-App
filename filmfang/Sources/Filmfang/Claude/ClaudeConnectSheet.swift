import SwiftUI
import AppKit

/// Adds Filmfang as a connector to the Claude desktop app, so Claude can see and edit videos using the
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
              let s = (o["mcpServers"] as? [String: Any])?["cinera"] as? [String: Any] else { return false }
        return (s["command"] as? String) == executable
    }

    /// The app path Claude was told to start, if Filmfang is in Claude's settings at all.
    static func connectedPath() -> String? {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = (o["mcpServers"] as? [String: Any])?["cinera"] as? [String: Any] else { return nil }
        return s["command"] as? String
    }

    /// Starts this app's connector the way Claude does and asks it for its tools.
    /// Returns the number of tools, or a reason it failed.
    static func selfTest() -> Result<Int, NSError> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["--mcp"]
        let input = Pipe(), output = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(NSError(domain: "Cinera", code: 1, userInfo: [NSLocalizedDescriptionKey: "The connector could not start: \(error.localizedDescription)"])) }
        let msgs = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"filmfang-check","version":"1"}}}"#,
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
        if done.wait(timeout: .now() + 8) == .timedOut { p.terminate(); return .failure(NSError(domain: "Cinera", code: 1, userInfo: [NSLocalizedDescriptionKey: "The connector did not answer in time."])) }
        for line in box.data.split(separator: 10) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], (o["id"] as? Int) == 2,
                  let tools = (o["result"] as? [String: Any])?["tools"] as? [Any] else { continue }
            return .success(tools.count)
        }
        return .failure(NSError(domain: "Cinera", code: 1, userInfo: [NSLocalizedDescriptionKey: "The connector started but did not list its tools."]))
    }

    /// The last problem Claude logged about Filmfang, if any.
    static func claudeLogProblem() -> String? {
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Claude/mcp-server-cinera.log")
        guard let d = try? Data(contentsOf: log) else { return nil }
        let tail = String(decoding: d.suffix(6000), as: UTF8.self)
        return tail.split(separator: "\n").last { $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("disconnected") }
            .map { String($0.suffix(300)) }
    }

    /// Adds or updates only the "filmfang" entry (and removes the old "sbh" one from before the rename); every other setting in the file is kept. A backup is written first.
    static func connect() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var root: [String: Any] = [:]
        if let d = try? Data(contentsOf: url), !d.isEmpty {
            guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                throw NSError(domain: "Cinera", code: 1, userInfo: [NSLocalizedDescriptionKey: "Claude's settings file is not valid JSON, so Cinera left it alone."])
            }
            root = o
            try? d.write(to: url.deletingLastPathComponent().appendingPathComponent("claude_desktop_config.before-cinera.json"))
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        
        servers.removeValue(forKey: "filmfang")                 // the entry from before the rename
        servers["cinera"] = ["command": executable, "args": ["--mcp"]]
        root["mcpServers"] = servers
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try out.write(to: url, options: .atomic)
    }

    /// After the rename (Filmfang → Cinera): a connection made with the old app keeps working; the "filmfang"
    /// entry in Claude's settings becomes "cinera" with this app's path.
    static func migrateFromOldName() {
        guard let d = try? Data(contentsOf: url), var root = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              var servers = root["mcpServers"] as? [String: Any], var entry = servers["filmfang"] as? [String: Any] else { return }
        guard !executable.contains("/AppTranslocation/") else { return }
        entry["command"] = executable
        servers.removeValue(forKey: "filmfang")
        if servers["cinera"] == nil { servers["cinera"] = entry }
        root["mcpServers"] = servers
        try? d.write(to: url.deletingLastPathComponent().appendingPathComponent("claude_desktop_config.before-cinera.json"))
        if let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]) { try? out.write(to: url, options: .atomic) }
    }

    static func disconnect() throws {
        guard let d = try? Data(contentsOf: url), var root = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers.removeValue(forKey: "filmfang"); servers.removeValue(forKey: "cinera")
        root["mcpServers"] = servers
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: url, options: .atomic)
    }
}

struct ClaudeConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var connected = ClaudeDesktopConfig.isConnected()
    @State private var message: String?
    @State private var testing = false
    private let stale: Bool = {
        if let p = ClaudeDesktopConfig.connectedPath() { return p != ClaudeDesktopConfig.executable }
        return false
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 22, weight: .semibold)).foregroundStyle(FF.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Edit with Claude").font(.system(size: 16, weight: .semibold))
                    Text("Talk to Claude in the Claude app; it culls, cuts, grades and exports your footage in Cinera.")
                        .font(.system(size: 11)).foregroundStyle(FF.dim)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                bullet("Uses the Claude plan you already have (Free, Pro or Max). No API key, nothing extra to pay.")
                bullet("Claude can run AI Cull, keep or drop parts, keep nikah / dua clips whole, build a selects timeline, grade, add transitions and export.")
                bullet("Every edit appears live, and can be undone (⌘Z).")
                bullet("Client privacy: Claude never sees your video, frames, audio, file names, folders, camera details or dates – only anonymous ids (clip-1, shot-1) and numbers. The footage never leaves this Mac. Cinera only listens on this Mac, and only while Claude is connected.")
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Install the Claude app for Mac (claude.ai/download) and sign in.")
                    Text("2. Click Connect below.")
                    Text("3. Quit Claude completely (⌘Q, not just the red button) and open it again.")
                    Text("4. In a new chat, click the “+” (or the sliders icon) under the message box → Connectors, and make sure Cinera is switched on. Claude → Settings → Developer should show Cinera as running.")
                    Text("5. Ask for example: “Cull all clips in Cinera, keep the nikah whole and make a selects timeline.”")
                }
                .font(.system(size: 11.5)).frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            if ClaudeDesktopConfig.translocated {
                Label("Move Cinera to the Applications folder first, then open it from there and connect again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange)
            }
            if stale {
                Label("Claude is set up for another copy of Cinera (it was moved or updated). Click Connect Again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !ClaudeDesktopConfig.claudeInstalled {
                Label("The Claude app for Mac was not found. Install it from claude.ai/download first.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message).font(.system(size: 11.5)).foregroundStyle(FF.accent).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if connected {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12, weight: .medium))
                    Button("Disconnect") {
                        do { try ClaudeDesktopConfig.disconnect(); ClaudeBridge.shared.stop(); connected = false; message = "Removed. Cinera no longer listens for Claude. Restart Claude to finish." }
                        catch { message = error.localizedDescription }
                    }
                }
                Spacer()
                Button(testing ? "Testing…" : "Test Connection") { test() }.disabled(testing)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(connected ? "Connect Again" : "Connect") {
                    do {
                        try ClaudeDesktopConfig.connect()
                        if let s = ClaudeBridge.shared.state { ClaudeBridge.shared.start(state: s) }
                        connected = true
                        message = "Done. Now quit Claude (⌘Q) and open it again. In a new chat, Cinera is under “+” → Connectors (or the sliders icon)."
                    } catch { message = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(ClaudeDesktopConfig.translocated)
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
                    var t = "Cinera's connector works (\(n) tools)."
                    t += inConfig ? " Claude is set up to use it: quit Claude with ⌘Q and open it again if Cinera is not under “+” → Connectors yet."
                                  : " Claude is not set up yet: click Connect."
                    if let problem { t += "\nClaude's last message about Cinera: \(problem)" }
                    message = t
                case .failure(let e):
                    message = e.localizedDescription + (problem.map { "\nClaude's log: \($0)" } ?? "")
                }
            }
        }
    }

    func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(FF.accent).padding(.top, 2)
            Text(s).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
