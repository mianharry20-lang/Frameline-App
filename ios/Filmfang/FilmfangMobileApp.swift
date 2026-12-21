import SwiftUI
import AVFoundation

/// Filmfang for iPhone: the same engine as the Mac app (culling, 16-bit colour, transitions, export)
/// with screens made for one hand on every iPhone size (SE, standard, Pro, Pro Max).
@main
struct FilmfangMobileMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            SelfTest.runAndExit(report: docs.appendingPathComponent("selftest.txt").path)
        }
        FilmfangMobileApp.main()
    }
}

struct FilmfangMobileApp: App {
    @StateObject private var app = AppState()
    @Environment(\.scenePhase) private var phase

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            MobileRoot()
                .environmentObject(app)
                .onAppear {
                    app.page = .media
                    app.openLastProject()
                    if app.project.media.isEmpty && app.projectURL == nil { app.newProject("My Project") }
                    // build machine screenshots: -FFPage Cull / Edit / Color / Deliver
                    if let p = UserDefaults.standard.string(forKey: "FFPage"), let page = Page(rawValue: p) { MobileRoot.prepare(app, for: page) }
                }
        }
        .onChange(of: phase) { _, p in if p != .active { app.saveNow() } }
    }
}
