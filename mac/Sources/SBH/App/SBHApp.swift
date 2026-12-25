import SwiftUI
import AppKit

@main
enum SBHMain {
    static func main() {
        // Started by the Claude desktop app as a connector: no window, just the tool bridge on stdin/stdout.
        if CommandLine.arguments.contains("--mcp") { MCPServer.run() }
        // Prints this Mac's Computer ID (shown on the activation screen) into a file; used by the build machine.
        if let i = CommandLine.arguments.firstIndex(of: "--computer-id") {
            let id = License.computerID(License.thisMachine())
            if i + 1 < CommandLine.arguments.count { try? id.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8) } else { print(id) }
            exit(0)
        }
        // Same as "Connect" with "Other" in Edit with Claude: needs an activated license, makes this Mac's pairing
        // key and prints it (the build machine uses it for the connector test).
        if CommandLine.arguments.contains("--claude-pair") {
            let (lic, info) = LicenseStore.current()
            guard lic == .valid, let serial = info?.serial else { print("FAIL not activated"); exit(3) }
            print(ClaudePairing.create(serial: serial))
            exit(0)
        }
        // Build machine: test the picture engine without opening a window
        if let i = CommandLine.arguments.firstIndex(of: "--enginetest") {
            guard LicenseStore.current().0 == .valid else { print("FAIL not activated"); exit(3) }
            let photo = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil
            MainActor.assumeIsolated { EngineTest.run(photo: photo) }
        }
        // Build machine: run the Auto buttons on a folder of photos and time full-size rendering (see AutoCheck)
        if let i = CommandLine.arguments.firstIndex(of: "--autocheck"), i + 2 < CommandLine.arguments.count {
            guard LicenseStore.current().0 == .valid else { print("FAIL not activated"); exit(3) }
            MainActor.assumeIsolated { AutoCheck.run(input: CommandLine.arguments[i + 1], output: CommandLine.arguments[i + 2]) }
        }
        SBHApp.main()
    }
}

struct SBHApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState()
    @AppStorage("update.auto") private var autoUpdate = true
    @AppStorage("perf.mode") private var perfMode = DeviceProfile.Mode.auto.rawValue

    var body: some Scene {
        WindowGroup(appDisplayName) {
            Group {
                if state.unlocked { RootView() } else { ActivationView() }
            }
                .environmentObject(state)
                .preferredColorScheme(state.appearance.scheme)
                .frame(minWidth: 860, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Library…") { state.newLibraryPanel() }.keyboardShortcut("n", modifiers: [.command, .option])
                Button("Open Library…") { state.openLibraryPanel() }.keyboardShortcut("o", modifiers: [.command, .option])
                Button("Close Library") { state.closeLibrary() }.keyboardShortcut("w", modifiers: [.command, .shift]).disabled(state.library == nil)
                Divider()
                Button("Import Photos…") { state.importPanel() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Install Presets (Lightroom .xmp / .lrtemplate / .zip)…") { state.importPresetsPanel() }
                Button("Export…") { state.showExport = true }.keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("Change Library Location…") { state.needsLibraryChoice = true }
                Button("Connect to Claude…") { state.showClaudeConnect = true }
                Divider()
                Button("Learn Auto Tone from Lightroom Classic…") { state.learnLightroomAuto() }
                Button("Learn Colour from Lightroom Exports…") { state.learnLightroomColour() }
                Button("Use Editwise's Own Auto Tone") { state.forgetLightroomAuto() }
                Button("Show Library in Finder") { if let r = state.library?.root { NSWorkspace.shared.activateFileViewerSelecting([r]) } }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { state.undo() }.keyboardShortcut("z", modifiers: .command)
                Button("Redo") { state.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Photo") {
                Button("Library") { state.setModule(.library) }.keyboardShortcut("1", modifiers: [.command, .option])
                Button("Develop") { state.setModule(.develop) }.keyboardShortcut("2", modifiers: [.command, .option])
                Button("AI Culling") { state.setModule(.cull) }.keyboardShortcut("3", modifiers: [.command, .option])
                Divider()
                Button("Survey (Compare Selected)") { state.startSurvey() }
                Button("Review Similar Groups") { state.startGroupSurvey() }
                Divider()
                Button("Create Virtual Copy") { state.virtualCopy() }.keyboardShortcut("'", modifiers: .command)
                Button("Remove Photo…") { state.removeSelected() }
                Button("Select All") { state.selection = Set(state.visible.map(\.id)) }.keyboardShortcut("a", modifiers: .command)
                Button("Deselect") { state.selection = state.activeID.map { [$0] } ?? [] }.keyboardShortcut("d", modifiers: .command)
                Divider()
                Button("Slideshow") { state.showSlideshow = true }.keyboardShortcut(.return, modifiers: .command)
            }
            CommandMenu("AI Culling") {
                Button("Open AI Culling") { state.setModule(.cull) }
                Button("Cull Photos…") { state.setModule(.cull); state.showCull = true }.keyboardShortcut("k", modifiers: [.command, .shift])
                Divider()
                Button("Show Best Shots") { state.setModule(.cull); state.filter.source = "cull-best" }
                Button("Show Rejected") { state.setModule(.cull); state.filter.source = "rejects" }
                Button("Review Similar Groups") { state.startGroupSurvey() }
                Divider()
                Button("Clear AI Results of Selected") { state.clearCull(state.targets) }
            }
            CommandMenu("Settings") {
                Button("Keyboard Shortcuts…") { state.showShortcuts = true }.keyboardShortcut("k", modifiers: [.command, .option])
                Divider()
                Button("Copy Settings…") { state.groupDialog = .copy }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Paste Settings") { state.pasteSettings() }.keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Sync Settings…") { state.groupDialog = .sync }.keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Paste from Previous") { state.applyPrevious() }.keyboardShortcut("v", modifiers: [.command, .option])
                Button("New Preset…") { state.groupDialog = .newPreset }.keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button("Auto Tone") { state.autoTone() }.keyboardShortcut("u", modifiers: .command)
                Button("Balance Shadows & Highlights") { state.balanceTone() }
                Button("Reset All Settings") { state.resetSettings() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Picker("Performance", selection: $perfMode) {
                    ForEach(DeviceProfile.Mode.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                }
                Button("This Mac and Editwise…") {
                    let a = NSAlert()
                    a.messageText = "How Editwise uses this Mac"
                    a.informativeText = DeviceProfile.shared.summary + "\n\nAutomatic: Editwise reads this Mac and sets its own limits. Cool & Quiet: least heat and fan noise. Full Speed: uses everything a Mac with a fan can give (heat and memory protection stay on)."
                    a.runModal()
                }
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { state.zoomIn() }.keyboardShortcut("=", modifiers: .command)
                Button("Zoom Out") { state.zoomOut() }.keyboardShortcut("-", modifiers: .command)
                Button("Zoom to Fit") { state.setZoom(nil) }.keyboardShortcut("0", modifiers: .command)
                Divider()
                Picker("Appearance", selection: $state.appearance) {
                    ForEach(AppearanceMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { UpdateCheck.run() }
                Toggle("Check for Updates Automatically", isOn: $autoUpdate)
                Button("Studio Branding…") { state.showBranding = true }
            }
            CommandGroup(replacing: .help) {
                Button("Editwise Keyboard Shortcuts") { state.showHelp = true }.keyboardShortcut("/", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Follow the Mac's Light/Dark setting unless the user picked one in View ▸ Appearance.
        NSApp.appearance = AppearanceMode.current.nsAppearance
        // Build-machine screenshots: -SBHAppearance light|dark, -SBHWindowWidth <points>
        let args = UserDefaults.standard
        if let a = args.string(forKey: "SBHAppearance") { NSApp.appearance = NSAppearance(named: a == "light" ? .aqua : .darkAqua) }
        if args.bool(forKey: "SBHDiag") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { AppDelegate.writeDiagnostics() }
        }
        let w = args.double(forKey: "SBHWindowWidth")
        if w > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let win = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first else { return }
                var f = win.frame; f.size.width = w; f.size.height = min(f.size.height, 720)
                win.setFrame(f, display: true)
            }
        }
    }
}


extension AppDelegate {
    /// Build-machine diagnostics (-SBHDiag YES): window frames, visibility and the top of the view tree.
    @MainActor static func writeDiagnostics() {
        var out = "screen: \(NSScreen.main?.frame ?? .zero) visible: \(NSScreen.main?.visibleFrame ?? .zero)\n"
        for w in NSApp.windows {
            out += "window \(type(of: w)) frame=\(w.frame) visible=\(w.isVisible) onScreen=\(w.occlusionState.contains(.visible)) alpha=\(w.alphaValue) mini=\(w.isMiniaturized) level=\(w.level.rawValue) min=\(w.minSize) max=\(w.maxSize)\n"
            func dump(_ v: NSView, _ d: Int) {
                guard d < 9 else { return }
                out += String(repeating: "  ", count: d + 1) + "\(type(of: v)) \(v.frame) hidden=\(v.isHidden) fitting=\(v.fittingSize)\n"
                for c in v.subviews.prefix(12) { dump(c, d + 1) }
            }
            if let c = w.contentView { dump(c, 0) }
        }
        try? out.write(toFile: NSTemporaryDirectory() + "sbh-diag.txt", atomically: true, encoding: .utf8)
    }
}
