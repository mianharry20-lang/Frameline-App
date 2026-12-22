import SwiftUI
import Metal
import AppKit

@main
struct FilmfangMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--mcp") { MCPServer.run() }      // Claude starts this; it only forwards to the open app
        if args.contains("--snapshots") || args.contains("--gpu-info") {
            print("GPU: \(MTLCreateSystemDefaultDevice()?.name ?? "none")  safeUI: \(FF.safeUI)")
            fflush(stdout)
        }
        if let i = args.firstIndex(of: "--cull-report"), i + 2 < args.count {
            CullReport.runAndExit(folder: args[i + 1], report: args[i + 2], movie: i + 3 < args.count ? args[i + 3] : nil)
        }
        if let i = args.firstIndex(of: "--selftest") {
            let out = i + 1 < args.count ? args[i + 1] : "/tmp/filmfang-selftest.txt"
            SelfTest.runAndExit(report: out)
        }
        if AppMode.isCull {
            ProjectStore.subfolder = "Shotfang Sessions"
            FilmfangCullApp.main()
        } else {
            FilmfangApp.main()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static weak var state: AppState?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    /// Projects sent from Shotfang (or double-clicked .filmfang files) open in the running editor.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let u = urls.first(where: { $0.pathExtension == "filmfang" }) else { return }
        Task { @MainActor in
            guard let state = AppDelegate.state else { AppDelegate.pending = u; return }     // still starting: opened by the window
            state.saveNow()
            state.open(u)
            state.page = .edit
        }
    }
    /// A project handed over before the window was there.
    @MainActor static var pending: URL? = nil
}

struct FilmfangApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var app = AppState()
    @State private var monitor: Any? = nil

    var body: some Scene {
        // one window only: with a WindowGroup, macOS opened a second one for every project sent from Shotfang
        Window("Filmfang", id: "main") {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 1180, maxWidth: .infinity, minHeight: 720, maxHeight: .infinity)
                .onAppear {
                    // the start-up project is opened once; a window that appears again must not load an old file over the work
                    guard AppDelegate.state == nil else { return }
                    AppDelegate.state = app
                    if let u = AppDelegate.pending {
                        AppDelegate.pending = nil
                        app.open(u); app.page = .edit
                    } else if let i = CommandLine.arguments.firstIndex(of: "--open"), i + 1 < CommandLine.arguments.count {
                        app.open(URL(fileURLWithPath: CommandLine.arguments[i + 1])); app.page = .edit
                    } else {
                        app.openLastProject()
                    }
                    ClaudeBridge.shared.state = app        // so "Connect" can start the bridge right away, without restarting Filmfang
                    if ClaudeDesktopConfig.isConnected() { ClaudeBridge.shared.start(state: app) }
                    if monitor == nil { monitor = KeyHandler.install(app) }
                    if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), i + 1 < CommandLine.arguments.count {
                        Snapshots.run(app, dir: CommandLine.arguments[i + 1])
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in app.saveNow() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1600, height: 960)       // first start; afterwards macOS remembers the size
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { NewProjectPrompt.ask(app) }.keyboardShortcut("n")
                Button("Open Project…") { openProjectPanel(app) }.keyboardShortcut("o")
                Button("Save Project") { app.saveNow() }.keyboardShortcut("s")
                Divider()
                Button("Import Media…") { app.importPanel() }.keyboardShortcut("i")
                Button("New Timeline") { app.newSequence() }.keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { app.undo() }.keyboardShortcut("z")
                Button("Redo") { app.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Timeline") {
                Button("Split Clip at Playhead") { app.razorAtPlayhead() }.keyboardShortcut("b")
                Button("Add Transition") { app.applyTransition() }.keyboardShortcut("t")
                Button("Ripple Delete") { app.deleteSelected(ripple: true) }
                Button("Delete (leave gap)") { app.deleteSelected(ripple: false) }
                Button("Select All Clips") { app.selectedClips = Set(app.seq?.clips.map(\.id) ?? []) }.keyboardShortcut("a")
                Divider()
                Button("Zoom In") { app.zoom = min(32, app.zoom * 1.5) }.keyboardShortcut("=")
                Button("Zoom Out") { app.zoom = max(0.06, app.zoom / 1.5) }.keyboardShortcut("-")
            }
            CommandMenu("Color") {
                Button("Copy Colour") { app.copyGrade() }.keyboardShortcut("c", modifiers: [.command, .option])
                Button("Paste Colour") { app.pasteGrade() }.keyboardShortcut("v", modifiers: [.command, .option])
                Button("Colour On / Off") { app.updateGrade { $0.bypass.toggle() } }.keyboardShortcut("d", modifiers: [.shift])
                Button("Load LUT…") { app.loadLUT() }
            }
            CommandMenu("Claude") {
                Button("Connect Claude…") { app.showClaude = true }
            }
            CommandMenu("Workspace") {
                ForEach(Array(Page.editorPages.enumerated()), id: \.offset) { i, p in
                    Button(p.title) { app.page = p }.keyboardShortcut(KeyEquivalent(Character(String(i + 2))), modifiers: [.shift])
                }
            }
        }
    }
}

/// Editing keys (work when no text field has focus).
enum KeyHandler {
    @MainActor static func install(_ app: AppState) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if let r = NSApp.keyWindow?.firstResponder, r is NSTextView { return e }
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods.contains(.command) || mods.contains(.control) { return e }
            let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
            let shift = mods.contains(.shift)
            switch e.keyCode {
            case 49: app.togglePlay(); return nil                       // space
            case 123: app.step(shift ? -Int(app.rate.fps) : -1); return nil   // ←
            case 124: app.step(shift ? Int(app.rate.fps) : 1); return nil     // →
            case 126: app.goToEdit(-1); return nil                       // ↑
            case 125: app.goToEdit(1); return nil                        // ↓
            case 115: app.seek(0); return nil                            // home
            case 119: app.seek(app.seq?.duration ?? 0); return nil       // end
            case 51, 117: app.deleteSelected(ripple: !shift); return nil  // ⌫ / ⌦
            case 101: app.editFromSource(overwrite: false); return nil   // F9 insert
            case 109: app.editFromSource(overwrite: true); return nil    // F10 overwrite
            default: break
            }
            switch ch {
            case "j", "k", "l": app.shuttleKey(Character(ch)); return nil
            case "i": if app.page == .media || shift { app.markSourceIn() } else { app.setTimelineIn() }; return nil
            case "o": if app.page == .media || shift { app.markSourceOut() } else { app.setTimelineOut() }; return nil
            case "a": app.tool = .select; return nil
            case "b": app.tool = .razor; return nil
            case "n": app.snapping.toggle(); return nil
            case "m": app.addMarker(); return nil
            case "d": app.toggleEnabled(); return nil
            case ",": app.moveSelected(by: shift ? -5 : -1); return nil
            case ".": app.moveSelected(by: shift ? 5 : 1); return nil
            default: return e
            }
        }
    }
}
