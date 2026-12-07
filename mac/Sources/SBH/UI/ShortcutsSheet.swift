import SwiftUI

/// Settings ▸ Keyboard Shortcuts: every command, its keys, and a way to change them.
struct ShortcutsSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var version = 0                 // bumps when bindings change so rows redraw
    @State private var warning: String?

    var body: some View {
        let all = KeyMap.actions(state)
        let q = search.lowercased()
        let shown = all.filter { q.isEmpty || $0.title.lowercased().contains(q) || KeyMap.shortcuts(for: $0).contains { $0.display.lowercased().contains(q) } }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "keyboard").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accentGradient)
                Text("Keyboard Shortcuts").font(.system(size: 16, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
                    TextField("Search commands or keys", text: $search).textFieldStyle(.plain).frame(width: 190)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(Theme.well))
            }
            Text("Click a key to change it, then press the new key (with ⌘ ⌥ ⌃ ⇧ if you like). Esc cancels. You can also give your favourite presets a key.")
                .font(.system(size: 11)).foregroundStyle(Theme.dim)
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(KeyMap.groups, id: \.self) { g in
                        let rows = shown.filter { $0.group == g }
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows) { a in row(a, all: all) }
                            } header: {
                                Text(g.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.dim)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6).padding(.horizontal, 4)
                                    .background(.regularMaterial)
                            }
                        }
                    }
                }
                .id(version)
            }
            .frame(height: 430)
            HStack {
                Button("Reset All to Defaults") { KeyMap.resetAll(); version += 1; warning = nil }
                Spacer()
                Text("⌘ menu shortcuts (⌘Z, ⇧⌘E …) keep working unless you use the same keys here.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                Button("Done") { state.recordingShortcut = nil; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onChange(of: state.recordedShortcut?.shortcut) { _, _ in
            guard let r = state.recordedShortcut, let a = all.first(where: { $0.id == r.id }) else { return }
            state.recordedShortcut = nil
            let others = KeyMap.conflicts(r.shortcut, except: a.id, in: all)
            KeyMap.set([r.shortcut], for: a)
            warning = others.isEmpty ? nil
                : "\(r.shortcut.display) is also used by “\(others.map(\.title).joined(separator: "”, “"))”. Both will try it; change one if that is not what you want."
            version += 1
        }
        .onDisappear { state.recordingShortcut = nil }
    }

    func row(_ a: KeyAction, all: [KeyAction]) -> some View {
        let keys = KeyMap.shortcuts(for: a)
        let recording = state.recordingShortcut == a.id
        return HStack(spacing: 8) {
            Text(a.title).font(.system(size: 12)).lineLimit(1)
            Spacer()
            if recording {
                Text("Press keys…").font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accent.opacity(0.25)))
                    .overlay(Capsule().strokeBorder(Theme.accentGradient, lineWidth: 1.2))
            } else {
                Button { state.recordingShortcut = a.id } label: {
                    Text(keys.isEmpty ? "Add key" : keys.map(\.display).joined(separator: "  or  "))
                        .font(.system(size: 11, weight: keys.isEmpty ? .regular : .semibold, design: keys.isEmpty ? .default : .rounded))
                        .foregroundStyle(keys.isEmpty ? Theme.faint : (KeyMap.isCustom(a) ? Theme.accent : Theme.text))
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.well))
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help("Click, then press the new key")
            }
            Menu {
                Button("Remove Key") { KeyMap.set([], for: a); version += 1 }.disabled(keys.isEmpty)
                Button("Reset to Default (\(a.defaults.isEmpty ? "none" : a.defaults.map(\.display).joined(separator: ", ")))") { KeyMap.reset(a); version += 1 }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
        }
        .padding(.vertical, 4).padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(recording ? Theme.accent.opacity(0.08) : .clear))
    }
}
