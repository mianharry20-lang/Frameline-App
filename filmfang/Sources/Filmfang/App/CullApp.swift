import SwiftUI
import AppKit
import AVFoundation

/// "Shotfang": a separate app for culling only. Import footage, press Cull, see how many shots are usable,
/// then send the good parts as a timeline to Premiere Pro (XML) or to Filmfang. It is the same program as Filmfang,
/// started from its own app bundle (its own name, icon and settings).
enum AppMode {
    static let cullBundleID = "com.shotbyharis.shotfang"
    static let isCull: Bool = Bundle.main.bundleIdentifier == cullBundleID || CommandLine.arguments.contains("--cull-app")
}

final class CullAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct FilmfangCullApp: App {
    @NSApplicationDelegateAdaptor(CullAppDelegate.self) var delegate
    @StateObject private var app = AppState()

    var body: some Scene {
        Window("Shotfang", id: "main") {
            CullRoot()
                .environmentObject(app)
                .frame(minWidth: 1100, maxWidth: .infinity, minHeight: 680, maxHeight: .infinity)
                .onAppear {
                    app.openLastProject()
                    if app.projectURL == nil { app.newProject("Cull session") }
                    if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), i + 1 < CommandLine.arguments.count {
                        CullSnapshots.run(app, dir: CommandLine.arguments[i + 1])
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in app.saveNow() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1400, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Session…") { NewProjectPrompt.ask(app) }.keyboardShortcut("n")
                Button("Open Session…") { openProjectPanel(app) }.keyboardShortcut("o")
                Divider()
                Button("Import Footage…") { app.importPanel() }.keyboardShortcut("i")
            }
        }
    }
}

struct CullRoot: View {
    @EnvironmentObject var app: AppState
    @State private var showSend = false

    var clips: [Media] { app.project.media.filter(\.hasVideo) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            CullPage(standalone: true, onSend: { showSend = true })
        }
        .background(ZStack { CrystalBackdrop(page: .media); FF.bg }.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSend) { SendSheet().environmentObject(app) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for pr in providers {
                _ = pr.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in app.importURLs([url]) } }
                }
            }
            return true
        }
    }

    var topBar: some View {
        let analysed = clips.filter { $0.cull != nil }
        let shots = analysed.reduce(0) { $0 + ($1.cull?.segments.filter(\.good).count ?? 0) }
        let keep = analysed.reduce(0) { $0 + ($1.cull?.keepSeconds ?? 0) }
        let total = clips.reduce(0) { $0 + $1.duration }
        let running = !app.cullRunning.isEmpty
        return HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
            Text("Shotfang").font(.system(size: 13, weight: .bold))
            Menu(app.project.name) {
                Button("New session…") { NewProjectPrompt.ask(app) }
                Button("Open session…") { openProjectPanel(app) }
            }.menuStyle(.borderlessButton).fixedSize()
            Divider().frame(height: 18)
            Button { app.importPanel() } label: { Label("Import footage", systemImage: "square.and.arrow.down") }
                .buttonStyle(FFButtonStyle())
            Button {
                let todo = clips.filter { $0.cull == nil || ($0.cull!.engine < CullResult.currentEngine && !$0.cull!.edited) }
                app.analyze((todo.isEmpty ? clips : todo).map(\.id))
            } label: { Label(running ? "Culling…" : "Cull", systemImage: "wand.and.stars").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 8) }
                .buttonStyle(FFButtonStyle(active: true)).disabled(clips.isEmpty || running)
            if running {
                ProgressView().controlSize(.small)
            }
            Text(app.busy ?? app.status).font(FF.small).foregroundStyle(FF.dim).lineLimit(1).truncationMode(.tail)
            Spacer()
            if !analysed.isEmpty {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(shots) usable shot\(shots == 1 ? "" : "s")").font(.system(size: 13, weight: .bold)).foregroundStyle(FF.good)
                    Text("\(clock(keep)) of \(clock(total)) · \(analysed.count)/\(clips.count) clips checked").font(FF.small).foregroundStyle(FF.dim)
                }
            }
            Button { showSend = true } label: { Label("Send timeline…", systemImage: "arrow.up.forward.app").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 6) }
                .buttonStyle(FFButtonStyle(active: !analysed.isEmpty)).disabled(analysed.isEmpty)
        }
        .padding(.leading, 78).padding(.trailing, 12).frame(height: 44)
        .background(FF.header)
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}

func clock(_ s: Double) -> String {
    let t = Int(s.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

/// "Send timeline": the usable parts, one after another, to Premiere Pro (as an XML timeline) or to Filmfang.
struct SendSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var rate: Rational = .r25
    @State private var result = ""

    var clips: [Media] { app.project.media.filter { $0.hasVideo && $0.cull != nil } }

    var body: some View {
        let shots = clips.reduce(0) { $0 + ($1.cull?.segments.filter(\.good).count ?? 0) }
        let keep = clips.reduce(0) { $0 + ($1.cull?.keepSeconds ?? 0) }
        VStack(alignment: .leading, spacing: 14) {
            Text("Send the usable shots as a timeline").font(.system(size: 15, weight: .bold))
            Text("\(shots) shots · \(clock(keep)) from \(clips.count) clips, in file order. The original files are used where they are; nothing is copied.")
                .font(FF.font).foregroundStyle(FF.dim)
            Picker("Timeline frame rate", selection: $rate) {
                ForEach(Rational.all, id: \.self) { Text("\($0.label) fps").tag($0) }
            }.frame(width: 300)
            HStack(spacing: 12) {
                Button { send(premiere: true) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "rectangle.stack.badge.play").font(.system(size: 26))
                        Text("Premiere Pro").font(.system(size: 13, weight: .semibold))
                        Text("XML timeline (File › Import)").font(FF.small).foregroundStyle(FF.dim)
                    }.frame(width: 200, height: 96)
                }.buttonStyle(FFButtonStyle(active: true))
                Button { send(premiere: false) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "film.stack").font(.system(size: 26))
                        Text("Filmfang").font(.system(size: 13, weight: .semibold))
                        Text("Opens as a new project").font(FF.small).foregroundStyle(FF.dim)
                    }.frame(width: 200, height: 96)
                }.buttonStyle(FFButtonStyle(active: true))
            }
            if !result.isEmpty { Text(result).font(FF.small).foregroundStyle(FF.good).textSelection(.enabled) }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(22).frame(width: 470)
        .onAppear { rate = CullExport.commonRate(clips) }
    }

    func send(premiere: Bool) {
        let name = app.project.name
        let dir = ProjectStore.folder
        do {
            if premiere {
                let p = NSSavePanel()
                p.nameFieldStringValue = app.safeName(name) + " – Selects.xml"
                p.directoryURL = dir
                p.message = "Save the timeline for Premiere Pro"
                guard p.runModal() == .OK, let url = p.url else { return }
                try CullExport.premiereXML(clips, name: name + " – Selects", rate: rate).write(to: url, atomically: true, encoding: .utf8)
                if let pr = CullExport.premiereApp() {
                    NSWorkspace.shared.open([url], withApplicationAt: pr, configuration: NSWorkspace.OpenConfiguration())
                    result = "Saved and opened in Premiere Pro: \(url.lastPathComponent)"
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    result = "Saved \(url.lastPathComponent). In Premiere Pro: File › Import… and choose it."
                }
            } else {
                let url = try CullExport.filmfangProject(clips, name: name + " – Selects", rate: rate)
                if let ff = CullExport.filmfangApp() {
                    let cfg = NSWorkspace.OpenConfiguration()
                    if NSRunningApplication.runningApplications(withBundleIdentifier: "com.shotbyharis.filmfang").isEmpty {
                        cfg.arguments = ["--open", url.path]                       // starting: it opens this project (one window)
                        NSWorkspace.shared.openApplication(at: ff, configuration: cfg)
                    } else {
                        NSWorkspace.shared.open([url], withApplicationAt: ff, configuration: cfg)   // running: hand it the file
                    }
                    result = "Opened in Filmfang: \(url.lastPathComponent)"
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    result = "Saved \(url.lastPathComponent). Filmfang.app was not found: open it from Filmfang (File › Open Project)."
                }
            }
        } catch { result = "Could not save: \(error.localizedDescription)" }
    }
}

/// Timelines out of the culling: Premiere Pro XML (Final Cut Pro 7 "xmeml", which Premiere imports) and Filmfang projects.
enum CullExport {
    /// The frame rate most clips were shot at (Premiere conforms the others).
    static func commonRate(_ clips: [Media]) -> Rational {
        var count: [Rational: Int] = [:]
        for m in clips { count[m.rate, default: 0] += 1 }
        return count.max { $0.value < $1.value }?.key ?? .r25
    }

    /// The good parts of every clip, in file order: (clip, source in, source out) in seconds.
    static func parts(_ clips: [Media]) -> [(Media, Double, Double)] {
        clips.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }.flatMap { m in
            (m.cull?.segments ?? []).filter(\.good).map { (m, $0.start, min($0.end, m.duration)) }.filter { $0.2 - $0.1 > 0.05 }
        }
    }

    static func timebase(_ fps: Double) -> (Int, Bool) {
        let r = Int(fps.rounded())
        return (max(1, r), abs(fps - Double(r)) > 0.005)
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func premiereXML(_ clips: [Media], name: String, rate: Rational) -> String {
        let (tb, ntsc) = timebase(rate.fps)
        let rateXML = "<rate><timebase>\(tb)</timebase><ntsc>\(ntsc ? "TRUE" : "FALSE")</ntsc></rate>"
        let ps = parts(clips)
        let first = ps.first?.0 ?? clips.first
        let w = first?.displayWidth ?? 1920, h = first?.displayHeight ?? 1080
        func fr(_ s: Double) -> Int { Int((s * rate.fps).rounded()) }
        var fileDone = Set<UUID>()
        var vItems = "", aItems = ""
        var at = 0
        for (k, (m, a, b)) in ps.enumerated() {
            let i = k + 1
            let inF = fr(a), outF = max(inF + 1, fr(b)), len = outF - inF
            let fileID = "file-\(m.id.uuidString.prefix(8))"
            let (ftb, fntsc) = timebase(m.fps)
            var fileXML = "<file id=\"\(fileID)\"/>"
            if !fileDone.contains(m.id) {
                fileDone.insert(m.id)
                let url = URL(fileURLWithPath: m.path).absoluteString.replacingOccurrences(of: "file:///", with: "file://localhost/")
                fileXML = """
                <file id="\(fileID)"><name>\(esc(m.name))</name><pathurl>\(esc(url))</pathurl><rate><timebase>\(ftb)</timebase><ntsc>\(fntsc ? "TRUE" : "FALSE")</ntsc></rate><duration>\(Int((m.duration * m.fps).rounded()))</duration><media><video><samplecharacteristics><width>\(m.displayWidth)</width><height>\(m.displayHeight)</height></samplecharacteristics></video>\(m.hasAudio ? "<audio><samplecharacteristics><depth>16</depth><samplerate>48000</samplerate></samplecharacteristics><channelcount>2</channelcount></audio>" : "")</media></file>
                """
            }
            let links = m.hasAudio ? "<link><linkclipref>clipitem-v\(i)</linkclipref><mediatype>video</mediatype><trackindex>1</trackindex><clipindex>\(i)</clipindex></link><link><linkclipref>clipitem-a\(i)</linkclipref><mediatype>audio</mediatype><trackindex>1</trackindex><clipindex>\(i)</clipindex></link>" : ""
            vItems += """
            <clipitem id="clipitem-v\(i)"><name>\(esc(m.name))</name><enabled>TRUE</enabled><duration>\(fr(m.duration))</duration>\(rateXML)<start>\(at)</start><end>\(at + len)</end><in>\(inF)</in><out>\(outF)</out>\(fileXML)\(links)</clipitem>

            """
            if m.hasAudio {
                aItems += """
                <clipitem id="clipitem-a\(i)"><name>\(esc(m.name))</name><enabled>TRUE</enabled><duration>\(fr(m.duration))</duration>\(rateXML)<start>\(at)</start><end>\(at + len)</end><in>\(inF)</in><out>\(outF)</out><file id="\(fileID)"/><sourcetrack><mediatype>audio</mediatype><trackindex>1</trackindex></sourcetrack>\(links)</clipitem>

                """
            }
            at += len
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE xmeml>
        <xmeml version="4">
        <sequence id="sequence-1"><name>\(esc(name))</name><duration>\(at)</duration>\(rateXML)
        <timecode>\(rateXML)<string>00:00:00:00</string><frame>0</frame><displayformat>NDF</displayformat></timecode>
        <media>
        <video><format><samplecharacteristics>\(rateXML)<width>\(w)</width><height>\(h)</height><pixelaspectratio>square</pixelaspectratio></samplecharacteristics></format>
        <track>
        \(vItems)</track></video>
        <audio><numOutputChannels>2</numOutputChannels><format><samplecharacteristics><depth>16</depth><samplerate>48000</samplerate></samplecharacteristics></format>
        <track>
        \(aItems)</track></audio>
        </media></sequence>
        </xmeml>

        """
    }

    /// A Filmfang project holding the culled clips and a "Selects" timeline of their good parts.
    static func filmfangProject(_ clips: [Media], name: String, rate: Rational) throws -> URL {
        var p = Project(name: name)
        p.media = clips
        let ps = parts(clips)
        if let first = ps.first?.0 {
            var s = Sequence.make(from: first, name: "Selects")
            s.rate = rate
            var at = 0
            for (m, a, b) in ps {
                _ = s.place(m, from: a, to: b, at: at, overwrite: true)
                at += max(1, s.rate.frame(b - a))
            }
            p.sequences = [s]
            p.activeSequence = s.id
        }
        let dir = ProjectStore.editorFolder
        var url = dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".filmfang")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + " \(n).filmfang"); n += 1 }
        try ProjectStore.save(p, to: url)
        return url
    }

    static func premiereApp() -> URL? {
        for root in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
            for d in items.filter({ $0.hasPrefix("Adobe Premiere Pro") }).sorted(by: >) {
                let dir = root + "/" + d
                if d.hasSuffix(".app") { return URL(fileURLWithPath: dir) }
                if let apps = try? FileManager.default.contentsOfDirectory(atPath: dir), let a = apps.first(where: { $0.hasPrefix("Adobe Premiere Pro") && $0.hasSuffix(".app") }) {
                    return URL(fileURLWithPath: dir + "/" + a)
                }
            }
        }
        return nil
    }

    static func filmfangApp() -> URL? {
        let next = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Filmfang.app")
        if FileManager.default.fileExists(atPath: next.path) { return next }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.shotbyharis.filmfang")
    }
}

/// Screenshots of the cull app for the build machine.
enum CullSnapshots {
    @MainActor static func run(_ app: AppState, dir: String) {
        Task { @MainActor in
            if let w = NSApp.windows.first { w.setFrame(NSRect(x: 0, y: 0, width: 1600, height: 960), display: true) }
            let clips = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("testclips")
            if app.project.media.isEmpty, FileManager.default.fileExists(atPath: clips.path) { app.importURLs([clips]) }
            for _ in 0..<60 where app.project.media.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
            let ids = app.project.media.filter(\.hasVideo).prefix(6).map(\.id)
            app.analyze(Array(ids))
            for _ in 0..<480 where !app.cullRunning.isEmpty || ids.contains(where: { app.media($0)?.cull == nil }) { try? await Task.sleep(nanoseconds: 500_000_000) }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            Snapshots.capture(name: "Cull-app", dir: dir)
            NSApp.terminate(nil)
        }
    }
}
