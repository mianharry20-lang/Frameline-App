import SwiftUI
import AppKit
import AVFoundation
import Vision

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
            // the version always shows, so it is clear which build and which culling rules are running
            Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") · rules \(CullResult.currentEngine)")
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(FF.dim)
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
    @State private var plan: [[CullExport.Planned]]? = nil
    @State private var planning = "Grouping similar shots…"

    var clips: [Media] { app.project.media.filter { $0.hasVideo && $0.cull != nil } }

    var body: some View {
        let shots = clips.reduce(0) { $0 + ($1.cull?.segments.filter(\.good).count ?? 0) }
        let keep = clips.reduce(0) { $0 + ($1.cull?.keepSeconds ?? 0) }
        VStack(alignment: .leading, spacing: 14) {
            Text("Send the usable shots as a timeline").font(.system(size: 15, weight: .bold))
            Text("\(shots) usable shots · \(clock(keep)) from \(clips.count) clips, in recording order. The original files are used where they are; nothing is copied.")
                .font(FF.font).foregroundStyle(FF.dim)
            if let plan {
                let alts = plan.reduce(0) { $0 + $1.count - 1 }
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(plan.count) scenes → \(plan.count) best shots on V1").font(.system(size: 12, weight: .semibold)).foregroundStyle(FF.good)
                    Text("\(alts) similar shot\(alts == 1 ? "" : "s") above them (V2, V3), orange and switched off: turn one on to swap it in").font(FF.small).foregroundStyle(Color.orange)
                }
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(planning).font(FF.small).foregroundStyle(FF.dim) }
            }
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
                }.buttonStyle(FFButtonStyle(active: true)).disabled(plan == nil)
                Button { send(premiere: false) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "film.stack").font(.system(size: 26))
                        Text("Filmfang").font(.system(size: 13, weight: .semibold))
                        Text("Opens as a new project").font(FF.small).foregroundStyle(FF.dim)
                    }.frame(width: 200, height: 96)
                }.buttonStyle(FFButtonStyle(active: true)).disabled(plan == nil)
            }
            if !result.isEmpty { Text(result).font(FF.small).foregroundStyle(FF.good).textSelection(.enabled) }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(22).frame(width: 470)
        .onAppear {
            rate = CullExport.commonRate(clips)
            let cs = clips
            Task {
                let p = await CullExport.plan(cs) { msg in Task { @MainActor in planning = msg } }
                plan = p
            }
        }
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
                try CullExport.premiereXML(plan ?? CullExport.plainPlan(clips), name: name + " – Selects", rate: rate).write(to: url, atomically: true, encoding: .utf8)
                if let pr = CullExport.premiereApp() {
                    NSWorkspace.shared.open([url], withApplicationAt: pr, configuration: NSWorkspace.OpenConfiguration())
                    result = "Saved and opened in Premiere Pro: \(url.lastPathComponent)"
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    result = "Saved \(url.lastPathComponent). In Premiere Pro: File › Import… and choose it."
                }
            } else {
                let url = try CullExport.filmfangProject(clips, groups: plan ?? CullExport.plainPlan(clips), name: name + " – Selects", rate: rate)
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

    /// One shot on the timeline: best of its group (V1) or a similar, still usable alternative (V2, orange, switched off).
    struct Planned { var media: Media; var a: Double; var b: Double; var score: Double; var time: Double }

    /// The good parts of every clip, in recording order (camera file time, then file name).
    static func ordered(_ clips: [Media]) -> [Planned] {
        let byPath = clips.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var out: [Planned] = []
        for (k, m) in byPath.enumerated() {
            let base = m.created?.timeIntervalSince1970 ?? Double(k)
            for seg in (m.cull?.segments ?? []) where seg.good {
                let b = min(seg.end, m.duration)
                if b - seg.start > 0.05 { out.append(Planned(media: m, a: seg.start, b: b, score: seg.score, time: base + seg.start)) }
            }
        }
        return out.sorted { $0.time == $1.time ? $0.media.path < $1.media.path : $0.time < $1.time }
    }
    /// Every good part as its own group (no grouping).
    static func plainPlan(_ clips: [Media]) -> [[Planned]] { ordered(clips).map { [$0] } }
    /// For the old callers: (clip, in, out) in recording order.
    static func parts(_ clips: [Media]) -> [(Media, Double, Double)] { ordered(clips).map { ($0.media, $0.a, $0.b) } }

    /// Groups shots of the same scene (same place, pose and direction, shot within 20 minutes): Apple Vision compares
    /// a frame from the middle of every shot. Each group: best first (by score), then up to 2 similar ones.
    static func plan(_ clips: [Media], progress: @escaping (String) -> Void = { _ in }) async -> [[Planned]] {
        let shots = ordered(clips)
        guard shots.count > 2 else { return shots.map { [$0] } }
        var prints: [VNFeaturePrintObservation?] = []
        for (i, s) in shots.enumerated() {
            if i % 5 == 0 { progress("Comparing shots \(i + 1) of \(shots.count)…") }
            prints.append(await featurePrint(s.media, at: (s.a + s.b) / 2))
        }
        let n = shots.count
        var dist = [[Float]](repeating: [Float](repeating: .infinity, count: n), count: n)
        var all: [Float] = []
        for i in 0..<n { for j in (i + 1)..<n where abs(shots[i].time - shots[j].time) < 1200 {
            guard let a = prints[i], let b = prints[j] else { continue }
            var d: Float = 0
            if (try? a.computeDistance(&d, to: b)) != nil { dist[i][j] = d; dist[j][i] = d; all.append(d) }
        } }
        guard all.count >= 3 else { return shots.map { [$0] } }
        all.sort()
        // "similar" relative to this shoot: much closer than a typical pair of its shots. 0.55 (checked by eye on 89 wedding
        // shots): at 0.6 the groom signing and the bride signing became one scene, and one of them was switched off
        return scenes(shots, distance: dist, limit: all[all.count / 2] * 0.55)
    }

    /// Scenes out of the distances between shots. In a scene every shot is similar to every other one: not a chain
    /// (A like B, B like C), which put a whole room into one scene. Best shot first (by score), then at most 2 similar
    /// ones; what is left over makes scenes of its own, so every usable shot is on the timeline.
    /// In recording order of the best shots.
    static func scenes(_ shots: [Planned], distance: [[Float]], limit: Float) -> [[Planned]] {
        var groups = shots.indices.map { [$0] }
        while true {
            var best: (d: Float, a: Int, b: Int) = (limit, -1, -1)
            for a in groups.indices {
                for b in groups.indices where b > a && distance[groups[a][0]][groups[b][0]] < limit {     // (quick no for most pairs)
                    var far: Float = 0
                    for i in groups[a] { for j in groups[b] { far = max(far, distance[i][j]) } }
                    if far < best.d { best = (far, a, b) }
                }
            }
            guard best.a >= 0 else { break }
            groups[best.a] += groups.remove(at: best.b)
        }
        var out: [[Int]] = []
        for g in groups {
            let sorted = g.sorted { shots[$0].score == shots[$1].score ? $0 < $1 : shots[$0].score > shots[$1].score }
            for k in stride(from: 0, to: sorted.count, by: 3) { out.append(Array(sorted[k..<min(k + 3, sorted.count)])) }
        }
        return out.sorted { $0[0] < $1[0] }.map { $0.map { shots[$0] } }
    }

    /// Where a shot goes on the timeline, in timeline frames. Track 0 = V1.
    struct Placed { var shot: Planned; var track: Int; var start: Int; var length: Int; var source: Double }

    /// Best shots one after another on V1. The similar ones lie exactly above their best shot (V2, the second one V3)
    /// and end with it: a longer one shows its middle, the rest can be pulled out at its edges. So switching one on
    /// never covers the next scene.
    static func layout(_ groups: [[Planned]], rate: Rational) -> [Placed] {
        func fr(_ s: Double) -> Int { Int((s * rate.fps).rounded()) }
        var out: [Placed] = [], at = 0
        for g in groups {
            guard let best = g.first else { continue }
            let len = max(1, fr(best.b) - fr(best.a))
            out.append(Placed(shot: best, track: 0, start: at, length: len, source: best.a))
            for (k, o) in g.dropFirst().enumerated() {
                let whole = max(1, fr(o.b) - fr(o.a)), l = min(whole, len)
                out.append(Placed(shot: o, track: k + 1, start: at, length: l, source: o.a + Double((whole - l) / 2) / rate.fps))
            }
            at += len
        }
        return out
    }

    static func featurePrint(_ m: Media, at t: Double) async -> VNFeaturePrintObservation? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: m.url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 480, height: 480)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        guard let img = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { return nil }
        return await Background.run {
            let r = VNGenerateImageFeaturePrintRequest()
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([r])
            return r.results?.first
        }
    }

    static func timebase(_ fps: Double) -> (Int, Bool) {
        let r = Int(fps.rounded())
        return (max(1, r), abs(fps - Double(r)) > 0.005)
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func premiereXML(_ clips: [Media], name: String, rate: Rational) -> String { premiereXML(plainPlan(clips), name: name, rate: rate) }

    /// Premiere Pro timeline (Final Cut Pro 7 XML): best shots on V1 (with their sound on A1), similar alternatives on
    /// V2 (V3) above their best shot, switched off and labelled orange ("Mango").
    static func premiereXML(_ groups: [[Planned]], name: String, rate: Rational) -> String {
        let (tb, ntsc) = timebase(rate.fps)
        let rateXML = "<rate><timebase>\(tb)</timebase><ntsc>\(ntsc ? "TRUE" : "FALSE")</ntsc></rate>"
        let first = groups.first?.first?.media
        let w = first?.displayWidth ?? 1920, h = first?.displayHeight ?? 1080
        func fr(_ s: Double) -> Int { Int((s * rate.fps).rounded()) }
        var fileDone = Set<UUID>()
        func fileXML(_ m: Media) -> String {
            let fileID = "file-\(m.id.uuidString.prefix(8))"
            guard !fileDone.contains(m.id) else { return "<file id=\"\(fileID)\"/>" }
            fileDone.insert(m.id)
            let (ftb, fntsc) = timebase(m.fps)
            let url = URL(fileURLWithPath: m.path).absoluteString.replacingOccurrences(of: "file:///", with: "file://localhost/")
            return "<file id=\"\(fileID)\"><name>\(esc(m.name))</name><pathurl>\(esc(url))</pathurl><rate><timebase>\(ftb)</timebase><ntsc>\(fntsc ? "TRUE" : "FALSE")</ntsc></rate><duration>\(Int((m.duration * m.fps).rounded()))</duration><media><video><samplecharacteristics><width>\(m.displayWidth)</width><height>\(m.displayHeight)</height></samplecharacteristics></video>\(m.hasAudio ? "<audio><samplecharacteristics><depth>16</depth><samplerate>48000</samplerate></samplecharacteristics><channelcount>2</channelcount></audio>" : "")</media></file>"
        }
        var v1 = "", a1 = ""
        var alts = [""]                    // V2, V3
        var end = 0, k = 0, alt = 0
        for p in layout(groups, rate: rate) {
            let m = p.shot.media
            let inF = fr(p.source), outF = inF + p.length
            let times = "<duration>\(fr(m.duration))</duration>\(rateXML)<start>\(p.start)</start><end>\(p.start + p.length)</end><in>\(inF)</in><out>\(outF)</out>"
            guard p.track == 0 else {
                alt += 1
                while alts.count < p.track { alts.append("") }
                alts[p.track - 1] += "<clipitem id=\"clipitem-alt\(alt)\"><name>\(esc(m.name)) (similar)</name><enabled>FALSE</enabled>\(times)\(fileXML(m))<labels><label2>Mango</label2></labels></clipitem>\n"
                continue
            }
            k += 1
            end = p.start + p.length
            let fx = fileXML(m)
            let links = m.hasAudio ? "<link><linkclipref>clipitem-v\(k)</linkclipref><mediatype>video</mediatype><trackindex>1</trackindex><clipindex>\(k)</clipindex></link><link><linkclipref>clipitem-a\(k)</linkclipref><mediatype>audio</mediatype><trackindex>1</trackindex><clipindex>\(k)</clipindex></link>" : ""
            v1 += "<clipitem id=\"clipitem-v\(k)\"><name>\(esc(m.name))</name><enabled>TRUE</enabled>\(times)\(fx)\(links)</clipitem>\n"
            if m.hasAudio {
                a1 += "<clipitem id=\"clipitem-a\(k)\"><name>\(esc(m.name))</name><enabled>TRUE</enabled>\(times)<file id=\"file-\(m.id.uuidString.prefix(8))\"/><sourcetrack><mediatype>audio</mediatype><trackindex>1</trackindex></sourcetrack>\(links)</clipitem>\n"
            }
        }
        let altXML = alts.map { "<track>\n\($0)</track>" }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE xmeml>
        <xmeml version="4">
        <sequence id="sequence-1"><name>\(esc(name))</name><duration>\(end)</duration>\(rateXML)
        <timecode>\(rateXML)<string>00:00:00:00</string><frame>0</frame><displayformat>NDF</displayformat></timecode>
        <media>
        <video><format><samplecharacteristics>\(rateXML)<width>\(w)</width><height>\(h)</height><pixelaspectratio>square</pixelaspectratio></samplecharacteristics></format>
        <track>
        \(v1)</track>
        \(altXML)</video>
        <audio><numOutputChannels>2</numOutputChannels><format><samplecharacteristics><depth>16</depth><samplerate>48000</samplerate></samplecharacteristics></format>
        <track>
        \(a1)</track></audio>
        </media></sequence>
        </xmeml>

        """
    }

    static func filmfangProject(_ clips: [Media], name: String, rate: Rational) throws -> URL { try filmfangProject(clips, groups: plainPlan(clips), name: name, rate: rate) }

    /// A Filmfang project: best shots on V1 with their sound, similar alternatives on V2 (orange, switched off).
    static func filmfangProject(_ clips: [Media], groups: [[Planned]], name: String, rate: Rational) throws -> URL {
        var p = Project(name: name)
        p.media = clips
        if let first = groups.first?.first?.media {
            var s = Sequence.make(from: first, name: "Selects")
            s.rate = rate
            for x in layout(groups, rate: rate) {
                let m = x.shot.media
                guard x.track > 0 else {
                    _ = s.place(m, from: x.source, to: x.source + Double(x.length) / rate.fps, at: x.start, overwrite: true)
                    continue
                }
                while s.videoTracks.count <= x.track { s.videoTracks.append(Track(name: "V\(s.videoTracks.count + 1)")) }
                var c = Clip(mediaID: m.id, kind: .video, track: x.track, start: x.start, duration: x.length, sourceIn: x.source)
                c.enabled = false; c.label = "orange"; c.name = m.name + " (similar)"
                s.clips.append(c)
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
