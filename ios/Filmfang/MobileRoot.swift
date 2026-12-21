import SwiftUI
import AVFoundation

/// Tabs like the Mac pages: Media → Cull → Edit → Color → Export.
struct MobileRoot: View {
    @EnvironmentObject var app: AppState
    static let tabs: [Page] = [.media, .cut, .edit, .color, .deliver]

    var body: some View {
        TabView(selection: $app.page) {
            ForEach(Self.tabs) { p in
                NavigationStack {
                    ZStack {
                        CrystalBackdrop(page: p).ignoresSafeArea()
                        FF.bg.ignoresSafeArea()
                        page(p)
                    }
                    .navigationTitle(p == .deliver ? "Export" : p.rawValue)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
                    .toolbar { MobileToolbar() }
                    .safeAreaInset(edge: .top, spacing: 0) { StatusLine() }
                }
                .tabItem { Label(p == .deliver ? "Export" : p.rawValue, systemImage: icon(p)) }
                .tag(p)
            }
        }
        .tint(FF.tint(app.page))
        .preferredColorScheme(.dark)
        .onChange(of: app.page) { _, p in
            if p != .edit && p != .color { app.player.pause() }
            if p == .color { app.updateScopes() }
        }
    }

    @ViewBuilder func page(_ p: Page) -> some View {
        switch p {
        case .media: MediaTab()
        case .cut: CullTab()
        case .edit: EditTab()
        case .color: ColorTab()
        default: ExportTab()
        }
    }
    func icon(_ p: Page) -> String {
        switch p {
        case .media: return "photo.on.rectangle.angled"
        case .cut: return "wand.and.stars"
        case .edit: return "film"
        case .color: return "paintpalette"
        default: return "square.and.arrow.up"
        }
    }

    /// Puts the app on a page with something useful selected (used for the build machine's screenshots).
    static func prepare(_ app: AppState, for page: Page) {
        app.page = page
        if page == .color || page == .edit, let c = app.seq?.clips.filter({ $0.kind == .video }).min(by: { $0.start < $1.start }) {
            app.selectedClips = [c.id]
            app.seek(c.start + 5)
        }
    }
}

struct MobileToolbar: ToolbarContent {
    @EnvironmentObject var app: AppState
    @State private var naming = false
    @State private var newName = ""
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button { newName = ""; naming = true } label: { Label("New Project", systemImage: "plus") }
                let files = (try? FileManager.default.contentsOfDirectory(at: ProjectStore.folder, includingPropertiesForKeys: nil)) ?? []
                let projects = files.filter { $0.pathExtension == "filmfang" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                if !projects.isEmpty {
                    Section("Open") {
                        ForEach(projects, id: \.self) { u in
                            Button(u.deletingPathExtension().lastPathComponent + (u == app.projectURL ? "  ✓" : "")) { app.saveNow(); app.open(u) }
                        }
                    }
                }
                if let s = app.seq {
                    Section("Timeline: \(s.width)×\(s.height) · \(s.rate.label) fps") {
                        ForEach(app.project.sequences) { q in
                            Button(q.name + (q.id == s.id ? "  ✓" : "")) { app.project.activeSequence = q.id; app.playhead = q.playhead; app.scheduleBuild() }
                        }
                        Button { app.newSequence() } label: { Label("New Timeline", systemImage: "film.stack") }
                    }
                }
            } label: {
                Label(app.project.name, systemImage: "folder").labelStyle(.titleAndIcon).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            .alert("New project", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Create") { app.newProject(newName.isEmpty ? "Untitled" : newName) }
                Button("Cancel", role: .cancel) {}
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { app.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!app.canUndo).accessibilityLabel("Undo \(app.undoName)")
            Button { app.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!app.canRedo).accessibilityLabel("Redo")
        }
    }
}

/// One line of feedback under the title bar (what just happened, or progress).
struct StatusLine: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if let b = app.busy {
            HStack(spacing: 8) {
                ProgressView(value: app.progress).frame(maxWidth: 120)
                Text(b).lineLimit(1)
            }
            .font(.caption).foregroundStyle(FF.dim).padding(.horizontal).padding(.vertical, 5)
            .frame(maxWidth: .infinity).background(.ultraThinMaterial)
        } else if !app.status.isEmpty {
            Text(app.status).font(.caption).foregroundStyle(FF.dim).lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal).padding(.vertical, 5).frame(maxWidth: .infinity).background(.ultraThinMaterial)
                .onTapGesture { app.status = "" }
        }
    }
}

/// Glass card used on every phone screen.
struct Card<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(FF.text) }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial.opacity(FF.safeUI ? 0 : 1), in: RoundedRectangle(cornerRadius: 16))
        .glass(16)
    }
}

/// Big, thumb-friendly button style.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var color: Color = FF.accent
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(prominent ? AnyShapeStyle(color.opacity(c.isPressed ? 0.6 : 0.85)) : AnyShapeStyle(Color.white.opacity(c.isPressed ? 0.16 : 0.09))))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(prominent ? color : Color.white.opacity(0.16), lineWidth: 1))
            .foregroundStyle(prominent ? Color.black : FF.text)
            .scaleEffect(c.isPressed ? 0.98 : 1)
    }
}

/// The timeline viewer with play / scrub controls.
struct Viewer: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Color.black
                PlayerSurface(player: app.player)
                if app.seq == nil || (app.seq?.clips.isEmpty ?? true) {
                    Text("Timeline is empty").font(.footnote).foregroundStyle(FF.dim)
                }
            }
            .aspectRatio(viewerAspect, contentMode: .fit)
            .frame(maxHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Transport()
        }
    }
    var viewerAspect: CGFloat {
        guard let s = app.seq, s.height > 0 else { return 16 / 9 }
        return CGFloat(s.width) / CGFloat(s.height)
    }
}

struct Transport: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        let dur = max(1, app.seq?.duration ?? 1)
        HStack(spacing: 12) {
            Button { app.step(-1) } label: { Image(systemName: "backward.frame.fill") }
            Button { app.togglePlay() } label: { Image(systemName: app.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22)) }
                .frame(width: 34)
            Button { app.step(1) } label: { Image(systemName: "forward.frame.fill") }
            Slider(value: Binding(get: { Double(app.playhead) }, set: { app.player.pause(); app.seek(Int($0)) }), in: 0...Double(dur))
            Text(timecode(app.playhead)).font(.system(size: 12, design: .monospaced)).foregroundStyle(FF.dim).frame(minWidth: 54, alignment: .trailing)
        }
        .foregroundStyle(FF.text)
        .disabled(app.seq == nil)
    }
    func timecode(_ f: Int) -> String {
        let s = app.rate.seconds(f)
        return String(format: "%d:%02d.%02d", Int(s) / 60, Int(s) % 60, Int((s - floor(s)) * 100))
    }
}
