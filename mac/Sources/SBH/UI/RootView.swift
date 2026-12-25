import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [URL] = []
    func add(_ u: URL) { lock.lock(); list.append(u); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return list }
}

struct RootView: View {
    @EnvironmentObject var state: AppState
    @State private var hideLeft = false
    @State private var hideRight = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            if let t = state.trial, t.phase == .active { TrialBar(trial: t) }
            ZStack {
                if state.library == nil {
                    LibraryHome()                 // no library open: choose one (like Photoshop / Final Cut Pro)
                } else if state.module == .library {
                    LibraryView(hideLeft: hideLeft, hideRight: hideRight)
                } else if state.module == .cull {
                    CullView(hideLeft: hideLeft, hideRight: hideRight)
                } else {
                    DevelopView(hideLeft: hideLeft, hideRight: hideRight)
                }
            }
            if state.library != nil { Filmstrip() }
        }
        .background(CrystalBackdrop())
        .sheet(isPresented: $state.showActivation) { ActivationView(duringTrial: true).environmentObject(state) }
        .overlay(alignment: .bottom) {
            if let t = state.toast {
                Text(t).font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.8)))
                    .foregroundStyle(.white)
                    .padding(.bottom, 130)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let p = state.cullProgress {
                CullProgressCard(p: p)
            } else if let m = state.busyMessage {
                VStack(spacing: 12) { ProgressView(); Text(m).font(.system(size: 12)) }
                    .padding(24).glassCard(cornerRadius: 16)
            } else if let p = state.library?.importProgress {
                VStack(spacing: 10) {
                    Text("Importing \(p.done + 1) of \(p.total)…").font(.system(size: 12))
                    ProgressView(value: Double(p.done), total: Double(max(p.total, 1))).frame(width: 240)
                }
                .padding(22).glassCard(cornerRadius: 16)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .togglePanels)) { n in
            if (n.object as? Bool) == true { let both = !(hideLeft && hideRight); hideLeft = both; hideRight = both }
            else { hideRight.toggle(); hideLeft = hideRight }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let box = URLCollector()
            let group = DispatchGroup()
            let st = state
            for p in providers {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    if let u { box.add(u) }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                let urls = box.urls
                Task { @MainActor in if !urls.isEmpty { st.importURLs(urls) } }
            }
            return true
        }
        .sheet(isPresented: $state.needsLibraryChoice) { LibraryChooser().environmentObject(state) }
        .sheet(isPresented: $state.showBranding) { BrandingSheet().environmentObject(state) }
        .overlay {
            if let q = state.splashQuote { SplashView(quote: q).environmentObject(state).transition(.opacity) }
        }
        .sheet(isPresented: $state.showExport) { ExportSheet().environmentObject(state) }
        .sheet(isPresented: $state.showRetouch) { RetouchSheet().environmentObject(state) }
        .sheet(isPresented: $state.showCameraSync) { CameraSyncSheet().environmentObject(state) }
        .sheet(isPresented: $state.showProofing) { ProofingSheet().environmentObject(state) }
        .sheet(isPresented: $state.showImportPicks) { ImportPicksSheet().environmentObject(state) }
        .sheet(item: $state.album) { AlbumView(design: $0).environmentObject(state) }
        .sheet(isPresented: $state.showCull) { CullSheet().environmentObject(state) }
        .sheet(isPresented: $state.showClaudeConnect, onDismiss: { state.claudeConnected = ClaudeDesktopConfig.isConnected() }) { ClaudeConnectSheet() }
        .sheet(isPresented: $state.showHelp) { HelpSheet().environmentObject(state) }
        .sheet(isPresented: $state.showShortcuts) { ShortcutsSheet().environmentObject(state) }
        .sheet(item: $state.groupDialog) { d in GroupDialogView(kind: d).environmentObject(state) }
        .sheet(isPresented: $state.showSlideshow) { Slideshow().environmentObject(state) }
    }
}

struct TopBar: View {
    @EnvironmentObject var state: AppState
    @Namespace private var tabNS
    var body: some View {
        HStack(spacing: 12) {
            Spacer().frame(width: 64)   // traffic lights
            HStack(spacing: 7) {
                Image(nsImage: Branding.logo() ?? NSApp.applicationIconImage).resizable().interpolation(.high)
                    .aspectRatio(contentMode: .fit).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 0) {
                    if Branding.name.isEmpty {
                        Text(appDisplayName).font(.system(size: 14, weight: .heavy)).tracking(0.6).foregroundStyle(Theme.strong)
                        Text("by Haris").font(.system(size: 9)).foregroundStyle(Theme.dim)
                    } else {
                        Text(Branding.name).font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.strong).lineLimit(1)
                        Text("Editwise").font(.system(size: 9)).foregroundStyle(Theme.dim)
                    }
                }
                .frame(maxWidth: 260, alignment: .leading)
            }
            .id(state.brandVersion)
            .onTapGesture(count: 2) { state.showBranding = true }
            .help("Studio Branding: double-click to change your studio name and logo")
            .fixedSize()
            Spacer(minLength: 8)
            // Crystal segmented switch
            HStack(spacing: 2) {
                moduleTab("Library", .library, "square.grid.2x2")
                moduleTab("AI Culling", .cull, "sparkles.rectangle.stack")
                if !Edition.isCull { moduleTab("Develop", .develop, "slider.horizontal.3") }   // Pickwise: culling only
            }
            .padding(3)
            .background(Capsule().fill(Theme.well))
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.7))
            .fixedSize()
            Spacer(minLength: 8)
            // Always visible, in Library and Develop: opens "Edit with Claude".
            Button { state.showClaudeConnect = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.accentGradient)
                    Text("Claude").font(.system(size: 12, weight: .medium))
                    Circle().fill(state.claudeConnected ? Color.green : Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
            .help(state.claudeConnected ? "Edit with Claude: connected. Click for help or to test." : "Edit with Claude: not connected yet. Click to connect.")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Button { state.importPanel() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    Button { state.showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                        .disabled(state.active == nil)
                }
                HStack(spacing: 6) {
                    Button { state.importPanel() } label: { Image(systemName: "square.and.arrow.down") }.help("Import (⇧⌘I)")
                    Button { state.showExport = true } label: { Image(systemName: "square.and.arrow.up") }.help("Export (⇧⌘E)")
                        .disabled(state.active == nil)
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Theme.bar).background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
    func moduleTab(_ t: String, _ m: Module, _ icon: String) -> some View {
        let on = state.module == m
        return Button { withAnimation(.spring(duration: 0.3)) { state.setModule(m) } } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(t).font(.system(size: 13, weight: on ? .semibold : .medium))
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
            .foregroundStyle(on ? Theme.onAccent : Theme.dim)
            .background {
                if on {
                    Capsule().fill(Theme.accentGradient)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.7))
                        .shadow(color: Theme.accent.opacity(0.45), radius: 8, y: 2)
                        .matchedGeometryEffect(id: "tab", in: tabNS)
                }
            }
            .contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}

struct LibraryChooser: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let drive = LibraryLocations.googleDrive

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "camera.aperture").font(.system(size: 30)).foregroundStyle(Theme.gold)
                VStack(alignment: .leading) {
                    Text("Welcome to \(appDisplayName)").font(.title2.bold())
                    Text("Choose where your library lives. Photos you import are copied there; your edits are saved next to them.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let drive {
                choice(icon: "externaldrive.badge.icloud", title: "Google Drive (recommended)",
                       detail: "Syncs your library through Google Drive for desktop:\n\(drive.path)", url: drive)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(.orange)
                    Text("Google Drive for desktop wasn't found. Install it from google.com/drive/download and sign in, then choose this window again from File ▸ Change Library Location to keep your library in Drive.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            choice(icon: "photo.on.rectangle", title: "Pictures folder on this Mac", detail: LibraryLocations.pictures.path, url: LibraryLocations.pictures)
            Button {
                let p = NSOpenPanel()
                p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                p.prompt = "Use This Folder"
                p.message = "Choose a folder for your Editwise library (an existing library folder opens as it is)"
                if p.runModal() == .OK, let u = p.url { open(u) }
            } label: { Label("Choose another folder…", systemImage: "folder") }
            if state.library != nil {
                HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
        }
        .padding(26).frame(width: 560)
    }

    func choice(icon: String, title: String, detail: String, url: URL) -> some View {
        Button { open(url) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 22)).frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill))
        }.buttonStyle(.plain)
    }
    func open(_ u: URL) { state.openLibrary(u); if state.library != nil { dismiss() } }
}

struct HelpSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let fixed: [(String, String)] = [
        ("⌘Z  ⇧⌘Z", "Undo / redo"), ("⇧⌘C  ⇧⌘V", "Copy / paste settings"), ("⇧⌘S", "Sync settings to selected photos"),
        ("⌥⌘V", "Paste from previous photo"), ("⌘U", "Auto tone"), ("⇧⌘I  ⇧⌘E", "Import / export"), ("⌘'", "Virtual copy"),
        ("⇧⌘K", "AI Cull"), ("⌥ + drag slider", "Fine adjustment"), ("Double-click slider name", "Reset slider"),
    ]
    var body: some View {
        let rows: [(String, String)] = KeyMap.actions(state).compactMap { a in
            let k = KeyMap.shortcuts(for: a)
            return k.isEmpty ? nil : (k.map(\.display).joined(separator: " / "), a.title)
        } + fixed
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard shortcuts").font(.title2.bold())
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                    ForEach(rows.indices, id: \.self) { i in
                        let r = rows[i]
                        GridRow {
                            Text(r.0).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.gold)
                            Text(r.1).font(.system(size: 12))
                        }
                    }
                }
            }.frame(height: 420)
            HStack {
                Button("Change Shortcuts…") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { state.showShortcuts = true } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 560)
    }
}

/// Choose setting groups for Copy / Sync / New Preset.
struct GroupDialogView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let kind: AppState.GroupDialog
    @State private var groups = SettingGroups.defaultSelection
    @State private var name = ""
    @State private var folder = "User Presets"

    var title: String {
        switch kind { case .copy: return "Copy Settings"; case .sync: return "Synchronise Settings"; case .newPreset: return "New Develop Preset" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            if kind == .sync { Text("From the active photo to \(max(0, state.selection.count - 1)) other selected photos.").font(.callout).foregroundStyle(.secondary) }
            if kind == .newPreset {
                TextField("Preset name", text: $name).textFieldStyle(.roundedBorder)
                TextField("Folder", text: $folder).textFieldStyle(.roundedBorder)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                    ForEach(SettingGroups.all.indices, id: \.self) { i in
                        let g = SettingGroups.all[i]
                        Toggle(g.name, isOn: Binding(get: { groups.contains(g.name) }, set: { on in if on { groups.insert(g.name) } else { groups.remove(g.name) } }))
                            .font(.system(size: 12))
                    }
                }
            }.frame(height: 270)
            HStack {
                Button("Check All") { groups = Set(SettingGroups.all.map(\.name)) }
                Button("Check None") { groups = [] }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(kind == .copy ? "Copy" : kind == .sync ? "Synchronise" : "Create") {
                    switch kind {
                    case .copy: state.copySettings(groups)
                    case .sync: state.syncSettings(groups)
                    case .newPreset: state.savePreset(name: name.isEmpty ? "Untitled Preset" : name, folder: folder.isEmpty ? "User Presets" : folder, groups: groups)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(groups.isEmpty)
            }
        }
        .padding(22).frame(width: 520)
    }
}

struct Slideshow: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var index = 0
    let timer = Timer.publish(every: 4, on: .main, in: .common).autoconnect()
    var body: some View {
        let list = state.visible
        ZStack {
            Color.black
            if let lib = state.library, !list.isEmpty {
                let p = list[min(index, list.count - 1)]
                ThumbView(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 2048).id(p.id).transition(.opacity)
            }
            VStack { HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).padding() }; Spacer() }
        }
        .frame(minWidth: 1000, minHeight: 680)
        .onReceive(timer) { _ in withAnimation(.easeInOut(duration: 0.8)) { index = list.isEmpty ? 0 : (index + 1) % list.count } }
    }
}

/// Free trial: days left, Buy now (opens the order page with this Mac's ID) and Enter keys.
struct TrialBar: View {
    @EnvironmentObject var state: AppState
    let trial: Trial.Status
    var body: some View {
        HStack(spacing: 8) {
            Text(Trial.message(trial) + "  ·  everything works, nothing is limited")
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.strong)
            Spacer()
            Button {
                if let url = License.buyLink(License.computerID(License.thisMachine())) { NSWorkspace.shared.open(url) }
                else { state.showActivation = true }   // no website address yet: the activation sheet shows the ID and the steps
            } label: {
                Text("Buy now").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 4)
                    .background(Capsule().fill(Theme.accentGradient)).foregroundStyle(.white)
            }.buttonStyle(.plain)
            Button("Enter keys") { state.showActivation = true }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Theme.accent.opacity(0.14))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent.opacity(0.3)).frame(height: 0.8) }
    }
}
