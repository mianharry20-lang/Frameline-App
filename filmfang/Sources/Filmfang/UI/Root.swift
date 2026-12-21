import SwiftUI
import AppKit

struct RootView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Group {
                switch app.page {
                case .media: MediaPage()
                case .cut: CullPage()
                case .edit: EditPage()
                case .color: ColorPage()
                case .audio: AudioPage()
                case .deliver: DeliverPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PageBar()
        }
        .background(FF.bg)
        .preferredColorScheme(.dark)
        .font(FF.font)
        .foregroundStyle(FF.text)
        .onChange(of: app.page) { _, p in if p == .color { app.updateScopes() } }
    }
}

struct TopBar: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "film").foregroundStyle(FF.accent)
                Text("Filmfang").font(.system(size: 12, weight: .bold))
            }
            Divider().frame(height: 14)
            Menu {
                Button("New Project…") { NewProjectPrompt.ask(app) }
                Button("Open Project…") { openProjectPanel(app) }
                Button("Save") { app.saveNow() }
                Divider()
                Button("Show Projects Folder") { NSWorkspace.shared.open(ProjectStore.folder) }
            } label: { Text(app.project.name).font(.system(size: 11, weight: .semibold)) }
            .menuStyle(.borderlessButton).fixedSize()
            if let s = app.seq {
                Menu {
                    ForEach(app.project.sequences) { q in
                        Button(q.name + (q.id == s.id ? "  ✓" : "")) { app.project.activeSequence = q.id; app.playhead = q.playhead; app.scheduleBuild() }
                    }
                    Divider()
                    Button("New Sequence") { app.newSequence() }
                } label: {
                    Text("\(s.name) · \(s.width)×\(s.height) · \(s.rate.label)\(s.isPortrait ? " · portrait" : "")").foregroundStyle(FF.dim)
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Spacer()
            if let b = app.busy {
                ProgressView(value: app.progress).frame(width: 90).controlSize(.small)
                Text(b).foregroundStyle(FF.dim).lineLimit(1)
            } else {
                Text(app.status).foregroundStyle(FF.dim).lineLimit(1).truncationMode(.tail)
            }
            Spacer()
            IconButton(icon: "arrow.uturn.backward", help: "Undo \(app.undoName) (⌘Z)") { app.undo() }.disabled(!app.canUndo)
            IconButton(icon: "arrow.uturn.forward", help: "Redo (⇧⌘Z)") { app.redo() }.disabled(!app.canRedo)
            Picker("", selection: $app.previewQuality) {
                ForEach(PreviewQuality.allCases) { Text("Preview \($0.rawValue)").tag($0) }
            }.labelsHidden().frame(width: 110).controlSize(.small)
            .onChange(of: app.previewQuality) { _, _ in app.scheduleBuild() }
            .help("Playback resolution. 1/2 keeps 4K smooth on a MacBook Air; export is always full quality.")
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(FF.header)
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}

/// Page switcher along the bottom of the window.
struct PageBar: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 0) {
            Spacer()
            ForEach(Page.allCases) { p in
                Button { app.page = p } label: {
                    VStack(spacing: 2) {
                        Image(systemName: p.icon).font(.system(size: 15))
                        Text(p.rawValue).font(.system(size: 10, weight: .medium))
                    }
                    .frame(width: 78, height: 40)
                    .foregroundStyle(app.page == p ? FF.accent : FF.dim)
                    .background(alignment: .top) { if app.page == p { Rectangle().fill(FF.accent).frame(height: 2) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(p.hint)
            }
            Spacer()
        }
        .background(FF.header)
        .overlay(alignment: .top) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}

enum NewProjectPrompt {
    @MainActor static func ask(_ app: AppState) {
        let a = NSAlert()
        a.messageText = "New project"
        a.informativeText = "Name (e.g. Ali & Sara – Mehndi):"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        f.stringValue = "Untitled"
        a.accessoryView = f
        a.addButton(withTitle: "Create"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { app.newProject(f.stringValue) }
    }
}

@MainActor func openProjectPanel(_ app: AppState) {
    let p = NSOpenPanel()
    p.directoryURL = ProjectStore.folder
    p.allowsOtherFileTypes = true
    p.message = "Open a Filmfang project (.filmfang)"
    if p.runModal() == .OK, let u = p.url { app.saveNow(); app.open(u) }
}

/// Transport row under a viewer: timecode, play controls.
struct Transport: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 4) {
            Text(app.rate.timecode(app.playhead)).font(FF.mono).foregroundStyle(FF.accent).frame(width: 92, alignment: .leading)
            Spacer()
            IconButton(icon: "backward.end.fill", help: "Previous edit (↑)") { app.goToEdit(-1) }
            IconButton(icon: "backward.frame.fill", help: "Back one frame (←)") { app.step(-1) }
            IconButton(icon: app.isPlaying ? "pause.fill" : "play.fill", help: "Play / pause (Space)") { app.togglePlay() }
            IconButton(icon: "forward.frame.fill", help: "Forward one frame (→)") { app.step(1) }
            IconButton(icon: "forward.end.fill", help: "Next edit (↓)") { app.goToEdit(1) }
            Spacer()
            Text(app.rate.timecode(app.seq?.duration ?? 0)).font(FF.mono).foregroundStyle(FF.dim).frame(width: 92, alignment: .trailing)
        }
        .padding(.horizontal, 6).frame(height: 28).background(FF.header)
    }
}

/// The program (timeline) viewer.
struct ProgramViewer: View {
    @EnvironmentObject var app: AppState
    var title = "Timeline"
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: title) {
                if let c = app.colorClip, let m = app.media(c.mediaID) {
                    Text("\(m.name) · \(m.input.short)").font(FF.small).foregroundStyle(FF.dim).lineLimit(1)
                }
            }
            ZStack {
                Color.black
                if app.seq == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "film.stack").font(.system(size: 30)).foregroundStyle(FF.faint)
                        Text("Import footage on the Media page, or drag clips onto the timeline.").foregroundStyle(FF.dim)
                    }
                } else {
                    PlayerSurface(player: app.player)
                }
            }
            ScrubBar()
            Transport()
        }
        .background(FF.panel)
    }
}

/// Thin scrubber under a viewer.
struct ScrubBar: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        GeometryReader { g in
            let dur = max(1, app.seq?.duration ?? 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(FF.well)
                Rectangle().fill(FF.accentDim).frame(width: g.size.width * CGFloat(app.playhead) / CGFloat(dur))
                Rectangle().fill(FF.playhead).frame(width: 2).offset(x: g.size.width * CGFloat(app.playhead) / CGFloat(dur) - 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                app.player.pause()
                app.seek(Int(Double(v.location.x / max(1, g.size.width)) * Double(dur)))
            })
        }.frame(height: 8)
    }
}
