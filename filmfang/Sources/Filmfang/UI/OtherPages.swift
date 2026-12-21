import SwiftUI
import AppKit
import AVFoundation

struct MediaPage: View {
    @EnvironmentObject var app: AppState
    var sel: Media? { app.selectedMedia.first.flatMap { app.media($0) } }
    var body: some View {
        VSplitView {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    PanelHeader("Storage")
                    VStack(alignment: .leading, spacing: 8) {
                        Button { app.importPanel() } label: { Label("Import media…", systemImage: "square.and.arrow.down") }.buttonStyle(FFButtonStyle(active: true))
                        Text("Videos are linked, never copied. Filmfang reads them straight from your NAS, SSD or card, so your Mac's disk stays free.")
                            .font(FF.small).foregroundStyle(FF.dim)
                        Text("Drag folders from Finder into the Media Pool to import them.").font(FF.small).foregroundStyle(FF.dim)
                        Divider()
                        let offline = app.project.media.filter { !$0.isAvailable }
                        if !offline.isEmpty {
                            Label("\(offline.count) offline file(s)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(FF.warn)
                            Text("Connect the drive they are on, or right-click → Relink.").font(FF.small).foregroundStyle(FF.dim)
                        }
                        Text("Projects are saved automatically in Movies ▸ Filmfang Projects.").font(FF.small).foregroundStyle(FF.dim)
                        Spacer()
                    }.padding(10)
                }
                .frame(width: 240).background(FF.panel)
                Rectangle().fill(FF.line).frame(width: 1)
                SourceViewer()
                Rectangle().fill(FF.line).frame(width: 1)
                ClipInfo(media: sel).frame(width: 320)
            }.frame(minHeight: 260, idealHeight: 420)
            MediaPool().background(FF.panel).frame(minHeight: 200)
        }
        .onChange(of: app.selectedMedia) { _, s in if let id = s.first, s.count == 1 { app.loadSource(id) } }
    }
}

struct ClipInfo: View {
    @EnvironmentObject var app: AppState
    var media: Media?
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Clip attributes")
            if let m = media {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        row("File", m.name)
                        row("Where", m.url.deletingLastPathComponent().path)
                        row("Codec", "\(MediaProbe.codecLabel(m.codec)) · \(m.bitDepth)-bit")
                        row("Size", "\(m.codedWidth)×\(m.codedHeight)\(m.rotation != 0 ? " (shown \(m.displayWidth)×\(m.displayHeight))" : "")")
                        row("Frame rate", String(format: "%.3f fps", m.fps))
                        row("Duration", String(format: "%.2f s", m.duration))
                        row("Audio", m.hasAudio ? "\(m.audioChannels) ch" : "none")
                        if !m.camera.isEmpty { row("Camera", m.camera) }
                        row("Colour", m.detectedInput.label)
                        Divider()
                        Text("INTERPRET").font(.system(size: 9, weight: .bold)).foregroundStyle(FF.dim)
                        Picker("Colour", selection: Binding(get: { m.inputOverride }, set: { app.setInput($0, for: app.selectedMedia) })) {
                            Text("Automatic (\(m.detectedInput.short))").tag(ColorInput?.none)
                            ForEach(ColorInput.allCases) { Text($0.label).tag(ColorInput?.some($0)) }
                        }
                        Picker("Rotation", selection: Binding(get: { m.rotationOverride }, set: { app.setRotation($0, for: app.selectedMedia) })) {
                            Text("Automatic (\(m.fileRotation)°)").tag(Int?.none)
                            Text("0° (landscape)").tag(Int?.some(0))
                            Text("90° (portrait, camera turned right)").tag(Int?.some(90))
                            Text("270° (portrait, camera turned left)").tag(Int?.some(270))
                            Text("180°").tag(Int?.some(180))
                        }
                        Text("Portrait clips open as portrait. If a camera did not record its orientation, choose it here once.").font(FF.small).foregroundStyle(FF.dim)
                        Button("New timeline from this clip (\(m.displayWidth)×\(m.displayHeight))") { app.newSequence(from: m); app.appendToTimeline([m.id]); app.page = .edit }
                            .buttonStyle(FFButtonStyle())
                    }.padding(10)
                }
            } else { Spacer(); Text("Select a clip").foregroundStyle(FF.dim); Spacer() }
        }.background(FF.panel)
    }
    func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) { Text(k).foregroundStyle(FF.dim).frame(width: 74, alignment: .leading); Text(v).textSelection(.enabled).lineLimit(3) }.font(FF.small)
    }
}

struct AudioPage: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VSplitView {
            HStack(spacing: 0) {
                ProgramViewer()
                Rectangle().fill(FF.line).frame(width: 1)
                mixer
            }.frame(minHeight: 260, idealHeight: 380)
            TimelinePanel().frame(minHeight: 200)
        }
    }
    var mixer: some View {
        VStack(spacing: 0) {
            PanelHeader("Mixer")
            if let s = app.seq {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(0..<s.audioTracks.count, id: \.self) { t in
                        fader(s.audioTracks[t].name, value: Binding(get: { app.seq?.audioTracks[t].volumeDB ?? 0 }, set: { v in app.editSeq("Volume", coalesce: true) { $0.audioTracks[t].volumeDB = v } }),
                              muted: s.audioTracks[t].muted, solo: s.audioTracks[t].solo,
                              onMute: { app.editSeq("Mute") { $0.audioTracks[t].muted.toggle() } }, onSolo: { app.editSeq("Solo") { $0.audioTracks[t].solo.toggle() } })
                    }
                    Rectangle().fill(FF.line).frame(width: 1)
                    fader("Main", value: Binding(get: { app.seq?.masterDB ?? 0 }, set: { v in app.editSeq("Main volume", coalesce: true) { $0.masterDB = v } }), muted: false, solo: false, onMute: nil, onSolo: nil)
                }.padding(12)
            }
            Spacer()
        }
        .frame(width: 520).background(FF.panel)
    }
    func fader(_ name: String, value: Binding<Double>, muted: Bool, solo: Bool, onMute: (() -> Void)?, onSolo: (() -> Void)?) -> some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.1f", value.wrappedValue)).font(FF.mono)
            Slider(value: value, in: -40...12).rotationEffect(.degrees(-90)).frame(width: 160, height: 30).frame(width: 40, height: 160)
            if let onMute { Button("M", action: onMute).buttonStyle(FFButtonStyle(active: muted)) }
            if let onSolo { Button("S", action: onSolo).buttonStyle(FFButtonStyle(active: solo)) }
            Text(name).font(.system(size: 11, weight: .semibold))
        }
        .onTapGesture(count: 2) { value.wrappedValue = 0 }
    }
}

struct DeliverPage: View {
    @EnvironmentObject var app: AppState
    @State private var preset = ExportPreset.all[0]
    @State private var fileName = ""
    @State private var folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
    @State private var inOut = false
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PanelHeader("Render settings")
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(ExportPreset.all) { p in
                            Button { preset = p } label: {
                                VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.system(size: 11, weight: .semibold)); Text(p.detail).font(FF.small).foregroundStyle(FF.dim) }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(FFButtonStyle(active: preset == p))
                        }
                        Divider()
                        TextField("File name", text: $fileName).textFieldStyle(.roundedBorder)
                        HStack {
                            Text(folder.path).font(FF.small).foregroundStyle(FF.dim).lineLimit(1).truncationMode(.head)
                            Spacer()
                            Button("Browse…") {
                                let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                                if p.runModal() == .OK, let u = p.url { folder = u }
                            }.buttonStyle(FFButtonStyle())
                        }
                        Toggle("Only the In–Out range (I / O on the timeline)", isOn: $inOut).disabled(app.seq?.inPoint == nil || app.seq?.outPoint == nil)
                        if let s = app.seq {
                            let size = Exporter.outputSize(s, preset)
                            Text("Output \(Int(size.width))×\(Int(size.height)) · \(s.rate.label) fps · 16-bit processing").font(FF.small).foregroundStyle(FF.dim)
                        }
                        Button { render() } label: { Label("Add to render queue and start", systemImage: "paperplane.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(FFButtonStyle(active: true)).disabled(app.seq == nil)
                    }.padding(10)
                }
            }
            .frame(width: 330).background(FF.panel)
            Rectangle().fill(FF.line).frame(width: 1)
            ProgramViewer()
            Rectangle().fill(FF.line).frame(width: 1)
            VStack(spacing: 0) {
                PanelHeader("Render queue")
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(app.exportJobs.reversed()) { j in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(j.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                ProgressView(value: j.progress).tint(j.failed ? FF.bad : FF.accent)
                                HStack {
                                    Text(j.state).font(FF.small).foregroundStyle(j.failed ? FF.bad : FF.dim).lineLimit(2)
                                    Spacer()
                                    if j.done { Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([j.url]) }.buttonStyle(FFButtonStyle()) }
                                }
                            }.padding(8).background(RoundedRectangle(cornerRadius: 4).fill(FF.panel2))
                        }
                    }.padding(8)
                }
            }.frame(width: 300).background(FF.panel)
        }
        .onAppear { if fileName.isEmpty { fileName = app.seq?.name ?? "Export" } }
    }
    func render() {
        var name = fileName.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = app.seq?.name ?? "Export" }
        let url = folder.appendingPathComponent(app.safeName(name)).appendingPathExtension(preset.ext)
        app.export(preset, to: url, inOutOnly: inOut)
    }
}
