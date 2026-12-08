import SwiftUI
import AppKit

struct DevelopView: View {
    @EnvironmentObject var state: AppState
    let hideLeft: Bool
    let hideRight: Bool

    var body: some View {
        // In Develop the right-hand tools matter most, so the left panel folds away first.
        AdaptiveColumns(hideLeft: hideLeft, hideRight: hideRight,
                        leftWidth: 240, rightWidth: 310, leftBreak: 1220, rightBreak: 820,
                        left: { DevelopLeft() },
                        center: { VStack(spacing: 0) { DevelopCanvas(); CanvasToolbar() } },
                        right: { DevelopRight() })
        .onAppear { state.loadSource(); state.render() }
    }
}

// MARK: - Toolbar under the image

struct CanvasToolbar: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 10) {
            ToolButton(symbol: "rectangle.lefthalf.inset.filled", help: "Before / after (\\)", active: state.before) { state.before.toggle(); state.split = false }
            ToolButton(symbol: "rectangle.split.2x1", help: "Before / after slider (Y): drag the line on the photo – left shows before, right after", active: state.split) {
                state.split.toggle(); state.before = false
                if state.split { state.splitPos = 0.5 }
                state.render()
            }
            ToolButton(symbol: "exclamationmark.triangle", help: "Clipping warnings (J): red = highlights that are pure white, blue = shadows that are pure black", active: state.clipping) { state.clipping.toggle() }
            Divider().frame(height: 18)
            AskClaudeButton()
            Divider().frame(height: 18)
            Menu {
                Button("Fit") { state.setZoom(nil) }
                ForEach([0.25, 0.5, 1.0, 2.0, 4.0, 8.0], id: \.self) { z in Button("\(Int(z * 100)) %") { state.setZoom(z) } }
            } label: { Text(state.zoom.map { "\(Int(($0 * 100).rounded())) %" } ?? "Fit").font(.system(size: 11)) }
            .frame(width: 70).controlSize(.small)
            if state.tool == .mask {
                Divider().frame(height: 18)
                Toggle("Show overlay (O)", isOn: $state.showMaskOverlay).toggleStyle(.checkbox).font(.system(size: 11))
            }
            Spacer()
            if let p = state.active {
                Text(p.exif.summary).font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                StarsView(rating: p.rating, size: 10) { state.setRating($0) }
                FlagView(flag: p.flag).font(.system(size: 11))
            }
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(Theme.panelHeader).background(.ultraThinMaterial)
    }
}

// MARK: - Left: navigator, presets, snapshots, history

struct DevelopLeft: View {
    @EnvironmentObject var state: AppState
    @State private var presetSearch = ""
    @State private var openFolders: Set<String> = ["Wedding"]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Panel("Navigator") {
                    if let p = state.active, let lib = state.library {
                        ThumbView(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 400)
                            .frame(height: 150).frame(maxWidth: .infinity)
                    }
                }
                Panel("Presets") {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(Theme.dim)
                        TextField("Search presets", text: $presetSearch).textFieldStyle(.plain).font(.system(size: 11.5))
                        if !presetSearch.isEmpty {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 10)).foregroundStyle(Theme.dim)
                                .onTapGesture { presetSearch = "" }
                        }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
                    .padding(.bottom, 4)

                    let items = presetItems
                    let q = presetSearch.trimmingCharacters(in: .whitespaces).lowercased()
                    if !q.isEmpty {
                        let hits = items.filter { $0.name.lowercased().contains(q) || $0.folder.lowercased().contains(q) }
                        if hits.isEmpty { Text("No presets match").font(.system(size: 11)).foregroundStyle(Theme.dim) }
                        ForEach(hits) { it in
                            VStack(alignment: .leading, spacing: 0) {
                                itemRow(it, indent: 4)
                                Text(it.folder).font(.system(size: 9.5)).foregroundStyle(Theme.dim).padding(.leading, 4)
                            }
                        }
                    } else {
                        let tops = Presets.sortTops(Presets.sortedUnique(items.map { Presets.split($0.folder).top }))
                        ForEach(tops, id: \.self) { top in
                            folderRow(top, key: top, indent: 0, count: items.filter { Presets.split($0.folder).top == top }.count, bold: true)
                            if openFolders.contains(top) {
                                let inTop = items.filter { Presets.split($0.folder).top == top }
                                ForEach(inTop.filter { Presets.split($0.folder).sub == nil }) { it in itemRow(it, indent: 16) }
                                let subs = Presets.sortedUnique(inTop.compactMap { Presets.split($0.folder).sub })
                                ForEach(subs, id: \.self) { sub in
                                    let key = "\(top) / \(sub)"
                                    folderRow(sub, key: key, indent: 12, count: inTop.filter { $0.folder == key }.count, bold: false)
                                    if openFolders.contains(key) {
                                        ForEach(inTop.filter { $0.folder == key }) { it in itemRow(it, indent: 28) }
                                    }
                                }
                            }
                        }
                    }
                    Toggle(isOn: Binding(get: { state.adaptPresets }, set: { state.adaptPresets = $0 })) {
                        Text("Fit presets to each photo").font(.system(size: 11))
                    }
                    .toggleStyle(.checkbox)
                    .help("After a preset, measure the photo and fit highlights, shadows, whites, blacks and faces to it")
                    HStack(spacing: 6) {
                        SmallButton("+ New Preset…") { state.groupDialog = .newPreset }
                        SmallButton("Install…") { state.importPresetsPanel() }
                            .help("Install Lightroom presets (.xmp, .lrtemplate, DNG presets, a folder or a .zip pack)")
                    }
                }
                Panel("Snapshots") {
                    if let p = state.active {
                        ForEach(p.snapshots) { s in
                            HStack {
                                Text(s.name).font(.system(size: 11.5))
                                Spacer()
                                Image(systemName: "trash").font(.system(size: 9)).foregroundStyle(Theme.dim)
                                    .onTapGesture { state.library?.update(p.id) { $0.snapshots.removeAll { $0.id == s.id } } }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { state.settings = s.settings; state.commit("Snapshot: \(s.name)") }
                            .onHover { h in state.previewSettings = h ? s.settings : nil }
                        }
                    }
                    SmallButton("+ Snapshot") { state.newSnapshot(Date().formatted(date: .abbreviated, time: .shortened)) }
                }
                Panel("History") {
                    ForEach(Array(state.history.indices.reversed()), id: \.self) { i in
                        let h = state.history[i]
                        HStack {
                            Text(h.label).font(.system(size: 11.5)).lineLimit(1)
                            Spacer()
                        }
                        .padding(.vertical, 2).padding(.horizontal, 4)
                        .background(RoundedRectangle(cornerRadius: 3).fill(i == state.historyIndex ? Theme.accent.opacity(0.3) : .clear))
                        .foregroundStyle(i > state.historyIndex ? Theme.dim : Theme.text)
                        .contentShape(Rectangle())
                        .onTapGesture { state.gotoHistory(i) }
                    }
                }
            }
        }
        .glassPanel(edge: .trailing)
        .onDisappear { state.previewSettings = nil }
    }

    struct PresetItem: Identifiable {
        let id: String
        let name: String
        let folder: String
        let dict: [String: Any]
        let userID: UUID?        // nil = built-in
    }
    var presetItems: [PresetItem] {
        var out = Presets.builtin.map { PresetItem(id: "b:" + $0.id, name: $0.name, folder: $0.folder, dict: $0.dict, userID: nil) }
        for p in state.library?.presets ?? [] {
            out.append(PresetItem(id: "u:" + p.id.uuidString, name: p.name, folder: p.folder, dict: p.dict, userID: p.id))
        }
        return out
    }

    func folderRow(_ title: String, key: String, indent: CGFloat, count: Int, bold: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: openFolders.contains(key) ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
            Image(systemName: openFolders.contains(key) ? "folder.fill" : "folder").font(.system(size: 10))
            Text(tr(title)).font(.system(size: 11.5, weight: bold ? .semibold : .medium)).lineLimit(1)
            Spacer()
            Text("\(count)").font(.system(size: 9.5)).foregroundStyle(Theme.dim)
        }
        .padding(.leading, indent).padding(.vertical, 1.5)
        .contentShape(Rectangle())
        .onTapGesture { if openFolders.contains(key) { openFolders.remove(key) } else { openFolders.insert(key) } }
    }

    @ViewBuilder
    func itemRow(_ it: PresetItem, indent: CGFloat) -> some View {
        let row = Text(it.name).font(.system(size: 11.5)).lineLimit(1).padding(.leading, indent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // built-in looks replace the look; installed / own presets only change the sliders they contain
            .onTapGesture { state.previewSettings = nil; state.applyPreset(it.dict, name: it.name, look: it.userID == nil) }
            .onHover { h in
                state.previewSettings = h ? (it.userID == nil ? SettingsDict.applyLook(it.dict, to: state.settings) : SettingsDict.apply(it.dict, to: state.settings)) : nil
            }
        if let uid = it.userID, let lib = state.library {
            row.contextMenu {
                Button("Update with Current Settings") {
                    if let i = lib.presets.firstIndex(where: { $0.id == uid }),
                       let d = try? JSONSerialization.data(withJSONObject: SettingsDict.pick(state.settings, groups: SettingGroups.defaultSelection)),
                       let j = String(data: d, encoding: .utf8) { lib.presets[i].json = j; lib.saveNow() }
                }
                Button("Delete Preset") { lib.presets.removeAll { $0.id == uid }; lib.saveNow() }
                Button("Delete Whole Folder “\(it.folder)”") { lib.presets.removeAll { $0.folder == it.folder }; lib.saveNow() }
            }
        } else {
            row
        }
    }
}

// MARK: - Right: histogram, tools, panels

struct DevelopRight: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HistogramView(h: state.histogram).frame(height: 96)
            if let p = state.active {
                Text("\(p.width) × \(p.height)  \(p.isRaw ? "RAW" : "")  \(p.exif.camera)")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
                    .frame(maxWidth: .infinity).padding(.vertical, 3).background(Theme.well)
            }
            HStack(spacing: 6) {
                ToolButton(symbol: "crop.rotate", help: "Crop & Straighten (R)", active: state.tool == .crop) { state.tool = state.tool == .crop ? .none : .crop }
                ToolButton(symbol: "bandage", help: "Spot Removal (Q)", active: state.tool == .spot) { state.tool = state.tool == .spot ? .none : .spot }
                ToolButton(symbol: "circle.dashed.inset.filled", help: "Masking (M)", active: state.tool == .mask) { state.tool = state.tool == .mask ? .none : .mask }
                ToolButton(symbol: "eyedropper", help: "White Balance picker (W)", active: state.tool == .wb) { state.tool = state.tool == .wb ? .none : .wb }
                Spacer()
                Button("Auto") { state.autoTone() }.controlSize(.small).help("Auto Tone (⌘U)")
            }
            .padding(8).background(Theme.panelHeader)
            ScrollView {
                VStack(spacing: 0) {
                    switch state.tool {
                    case .crop: CropOptions()
                    case .spot: SpotOptions()
                    case .mask: MaskOptions()
                    default: EmptyView()
                    }
                    BasicPanel()
                    CurvePanel()
                    MixerPanel()
                    GradingPanel()
                    DetailPanel()
                    LensPanel()
                    TransformPanel()
                    EffectsPanel()
                    CalibrationPanel()
                }
            }
            HStack(spacing: 6) {
                SmallButton("Previous") { state.applyPrevious() }
                SmallButton("Copy…") { state.groupDialog = .copy }
                SmallButton("Paste") { state.pasteSettings() }
                SmallButton("Reset") { state.resetSettings() }
            }
            .padding(8).background(Theme.panelHeader)
        }
        .glassPanel(edge: .leading)
    }
}

func panelSwitch(_ state: AppState, _ key: String) -> Binding<Bool> {
    Binding(get: { state.settings.off[key] != true },
            set: { on in state.settings.off[key] = on ? nil : true; state.commit(on ? "Panel on" : "Panel off") })
}

// MARK: Tool options

struct CropOptions: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Panel("Crop & Straighten") {
            HStack {
                Text("Aspect").font(.system(size: 11))
                Picker("", selection: Binding(get: { state.settings.aspect }, set: { state.setAspect($0) })) {
                    ForEach(AppState.aspects.indices, id: \.self) { i in Text(AppState.aspects[i].1).tag(AppState.aspects[i].0) }
                }.labelsHidden().controlSize(.small)
                Button { state.swapCropOrientation() } label: { Image(systemName: "rotate.right") }.help("Swap orientation (X)").controlSize(.small)
            }
            SBHSlider(label: "Angle", value: $state.settings.angle, range: -45...45, step: 0.1, decimals: 1)
            Toggle("Flip horizontal", isOn: $state.settings.flipH).font(.system(size: 11))
            Text("Drag the corners to crop, inside to move, outside to rotate.").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
            HStack {
                SmallButton("Reset") { state.settings.crop = .full; state.settings.angle = 0; state.settings.flipH = false }
                SmallButton("Cancel") { state.cancelCrop() }
                SmallButton("Done", prominent: true) { state.tool = .none }
            }
        }
    }
}

struct SpotOptions: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Panel("Spot Removal") {
            Picker("", selection: $state.spotHeal) { Text("Heal").tag(true); Text("Clone").tag(false) }
                .pickerStyle(.segmented).labelsHidden()
            SBHSlider(label: "Size", value: Binding(get: { state.spotSize * 1000 }, set: { state.spotSize = $0 / 1000 }), range: 4...150, defaultValue: 20)
            if let id = state.selectedSpot, let i = state.settings.spots.firstIndex(where: { $0.id == id }) {
                SectionLabel("Selected spot")
                SBHSlider(label: "Spot size", value: Binding(get: { state.settings.spots[min(i, state.settings.spots.count - 1)].r * 1000 },
                                                            set: { v in if i < state.settings.spots.count { state.settings.spots[i].r = v / 1000 } }),
                          range: 4...150, defaultValue: 20, onCommit: { _ in state.commit("Spot size") })
                SBHSlider(label: "Feather", value: Binding(get: { state.settings.spots[min(i, state.settings.spots.count - 1)].feather },
                                                          set: { v in if i < state.settings.spots.count { state.settings.spots[i].feather = v } }),
                          range: 0...100, defaultValue: 50, onCommit: { _ in state.commit("Spot feather") })
                Toggle("Heal (match colour and light)", isOn: Binding(get: { state.settings.spots[min(i, state.settings.spots.count - 1)].heal },
                                                                     set: { v in if i < state.settings.spots.count { state.settings.spots[i].heal = v; state.commit("Spot mode") } }))
                    .font(.system(size: 11))
            }
            Text("Click a blemish to fix it (Bildfang picks a source), or drag from the blemish to the area to copy from. Drag circles to move them; ⌫ deletes the selected spot.")
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                SmallButton("Clear All") { state.settings.spots = []; state.selectedSpot = nil; state.commit("Clear Spots") }
                SmallButton("Done", prominent: true) { state.tool = .none }
            }
        }
    }
}

struct MaskOptions: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Panel("Masks") {
            SectionLabel("Create new mask")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(MaskKind.allCases, id: \.self) { k in
                    Button {
                        switch k {
                        case .people: state.scanPeople()
                        case .subject, .sky: state.createAIMask(k)
                        case .luminance, .color: state.addRangeMask(k)
                        default: state.addShapeMask(k)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: k.symbol).font(.system(size: 14))
                            Text(k.title.components(separatedBy: " ").first ?? "").font(.system(size: 8.5))
                        }.frame(maxWidth: .infinity, minHeight: 38)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.fill))
                    }.buttonStyle(.plain).help(k.title)
                }
            }
            SmallButton("Portrait Retouch…") { state.showRetouch = true }
                .help("AI: smooth skin, brighter eyes, whiter teeth (also for many photos from the Library)")
            if let found = state.peoplePicker {
                PeoplePicker(people: found)
            }
            if !state.settings.masks.isEmpty {
                SectionLabel("Masks")
                ForEach(state.settings.masks) { m in
                    HStack(spacing: 6) {
                        Image(systemName: m.kind.symbol).font(.system(size: 11)).frame(width: 16)
                        Text(m.name).font(.system(size: 11.5)).lineLimit(1)
                        Spacer()
                        Image(systemName: m.hidden ? "eye.slash" : "eye").font(.system(size: 10))
                            .onTapGesture { state.updateMask(m.id) { $0.hidden.toggle() }; state.commit("Show/Hide Mask") }
                    }
                    .padding(.vertical, 3).padding(.horizontal, 5)
                    .background(RoundedRectangle(cornerRadius: 4).fill(state.selectedMask == m.id ? Theme.accent.opacity(0.3) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { state.selectedMask = m.id }
                }
            }
            if let id = state.selectedMask, state.settings.masks.contains(where: { $0.id == id }) {
                MaskEditor(id: id)
            } else {
                Text("Pick a mask type above. Subject and Sky are found automatically with on-device AI; People lets you choose each person and parts like face, hair, eyes or clothes.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Lightroom-style People masking: pick one or more people (or everyone), then the parts to select.
struct PeoplePicker: View {
    @EnvironmentObject var state: AppState
    let people: [PersonInfo]
    @State private var chosen: Set<Int> = []          // empty = all people
    @State private var parts: Set<PersonPart> = [.entire]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            SectionLabel("People in this photo (\(people.count))")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                tile(title: "All People", selected: chosen.isEmpty) {
                    Image(systemName: "person.3.fill").font(.system(size: 20)).foregroundStyle(Theme.dim)
                } tap: { chosen = [] }
                ForEach(people) { p in
                    tile(title: "Person \(p.number)", selected: chosen.contains(p.number)) {
                        if let t = p.thumb { Image(nsImage: t).resizable().aspectRatio(contentMode: .fill) }
                        else { Image(systemName: "person.fill").font(.system(size: 20)) }
                    } tap: {
                        if chosen.contains(p.number) { chosen.remove(p.number) } else { chosen.insert(p.number) }
                        if chosen.count == people.count { chosen = [] }
                    }
                }
            }
            SectionLabel("Select")
            let faceOK = people.contains { $0.hasFace && (chosen.isEmpty || chosen.contains($0.number)) }
            ForEach(PersonPart.allCases) { part in
                Toggle(part.title, isOn: Binding(
                    get: { parts.contains(part) },
                    set: { on in
                        if part == .entire { parts = on ? [.entire] : [] }
                        else { if on { parts.insert(part); parts.remove(.entire) } else { parts.remove(part) } }
                    }))
                .toggleStyle(.checkbox).font(.system(size: 11.5))
                .disabled(part.needsFace && !faceOK)
            }
            if !faceOK {
                Text("No face is visible for the chosen people, so face parts are off.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                SmallButton("Cancel") { state.peoplePicker = nil }
                SmallButton("Create Mask", prominent: true) {
                    state.createPeopleMask(people: Array(chosen), parts: parts)
                }
                .disabled(parts.isEmpty)
            }
        }
    }

    func tile<V: View>(title: String, selected: Bool, @ViewBuilder _ pic: () -> V, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(spacing: 3) {
                pic().frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.fill))
                Text(tr(title)).font(.system(size: 10, weight: selected ? .semibold : .regular)).lineLimit(1)
            }
            .padding(4).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? Theme.accent.opacity(0.28) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 1.5 : 0.7))
        }
        .buttonStyle(.plain)
    }
}

struct MaskEditor: View {
    @EnvironmentObject var state: AppState
    let id: UUID

    var m: Binding<Mask> {
        Binding(get: { state.settings.masks.first { $0.id == id } ?? Mask() },
                set: { nv in if let i = state.settings.masks.firstIndex(where: { $0.id == id }) { state.settings.masks[i] = nv } })
    }
    var body: some View {
        let c: (String) -> Void = { state.commit("Mask: \($0)") }
        VStack(alignment: .leading, spacing: 9) {
            Divider()
            HStack {
                TextField("Name", text: m.name).textFieldStyle(.roundedBorder).font(.system(size: 11)).onSubmit { state.commit("Rename Mask") }
                Toggle("Invert", isOn: m.invert).toggleStyle(.checkbox).font(.system(size: 11))
                    .onChange(of: m.wrappedValue.invert) { _, _ in state.commit("Invert Mask") }
            }
            switch m.wrappedValue.kind {
            case .brush:
                Picker("", selection: $state.brushErase) { Text("Paint").tag(false); Text("Erase (⌥)").tag(true) }.pickerStyle(.segmented).labelsHidden()
                SBHSlider(label: "Brush size", value: Binding(get: { state.brushSize * 1000 }, set: { state.brushSize = $0 / 1000 }), range: 5...300, defaultValue: 40)
                SBHSlider(label: "Flow", value: Binding(get: { state.brushFlow * 100 }, set: { state.brushFlow = $0 / 100 }), range: 5...100, defaultValue: 80)
                SBHSlider(label: "Feather", value: m.feather, range: 0...100, defaultValue: 30, onCommit: c)
                SmallButton("Clear brush strokes") { m.wrappedValue.dabs = []; state.commit("Clear Brush") }
            case .radial:
                SBHSlider(label: "Feather", value: m.feather, range: 0...100, defaultValue: 50, onCommit: c)
                SBHSlider(label: "Angle", value: m.angle, range: -180...180, onCommit: c)
                Text("Drag the centre to move, the edge pins to resize (⇧ rotates).").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
            case .linear:
                Text("Drag the solid line's pin to place where the effect is full, the dashed pin where it fades out.").font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            case .people:
                SBHSlider(label: "Edge softness", value: m.feather, range: 0...100, defaultValue: 10, onCommit: c)
                SmallButton("Pick Other People / Parts…") { state.scanPeople() }
            case .subject, .sky:
                SBHSlider(label: "Edge softness", value: m.feather, range: 0...100, defaultValue: 15, onCommit: c)
            case .luminance, .color:
                EmptyView()
            }
            // range refinement (also for any other mask)
            if m.wrappedValue.kind != .luminance && m.wrappedValue.kind != .color {
                Picker("Refine", selection: m.range.mode) { Text("None").tag(0); Text("Luminance").tag(1); Text("Colour").tag(2) }
                    .controlSize(.small).font(.system(size: 11))
                    .onChange(of: m.wrappedValue.range.mode) { _, _ in state.commit("Refine Mask") }
            }
            let mode = m.wrappedValue.kind == .luminance ? 1 : m.wrappedValue.kind == .color ? 2 : m.wrappedValue.range.mode
            if mode == 1 {
                SBHSlider(label: "Range low", value: m.range.lo, range: 0...100, onCommit: c)
                SBHSlider(label: "Range high", value: m.range.hi, range: 0...100, defaultValue: 100, onCommit: c)
                SBHSlider(label: "Smoothness", value: m.range.smooth, range: 0...100, defaultValue: 30, onCommit: c)
            } else if mode == 2 {
                SBHSlider(label: "Hue", value: m.range.hue, range: 0...360, defaultValue: 210,
                          gradient: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.8, brightness: 0.9) }, onCommit: c)
                SBHSlider(label: "Hue range", value: m.range.hueRange, range: 5...180, defaultValue: 40, onCommit: c)
                SBHSlider(label: "Min. saturation", value: m.range.satMin, range: 0...100, defaultValue: 10, onCommit: c)
                SBHSlider(label: "Smoothness", value: m.range.smooth, range: 0...100, defaultValue: 30, onCommit: c)
            }
            SectionLabel("Adjustments")
            SBHSlider(label: "Exposure", value: m.adj.exposure, range: -4...4, step: 0.01, decimals: 2, onCommit: c)
            SBHSlider(label: "Contrast", value: m.adj.contrast, onCommit: c)
            SBHSlider(label: "Highlights", value: m.adj.highlights, onCommit: c)
            SBHSlider(label: "Shadows", value: m.adj.shadows, onCommit: c)
            SBHSlider(label: "Whites", value: m.adj.whites, onCommit: c)
            SBHSlider(label: "Blacks", value: m.adj.blacks, onCommit: c)
            SBHSlider(label: "Temp", value: m.adj.temp, gradient: [Color(red: 0.3, green: 0.5, blue: 1), Color(red: 1, green: 0.85, blue: 0.3)], onCommit: c)
            SBHSlider(label: "Tint", value: m.adj.tint, gradient: [Color(red: 0.3, green: 0.85, blue: 0.3), Color(red: 0.9, green: 0.35, blue: 0.9)], onCommit: c)
            SBHSlider(label: "Saturation", value: m.adj.saturation, onCommit: c)
            SBHSlider(label: "Clarity", value: m.adj.clarity, onCommit: c)
            SBHSlider(label: "Dehaze", value: m.adj.dehaze, onCommit: c)
            SBHSlider(label: "Sharpness", value: m.adj.sharpness, onCommit: c)
            SBHSlider(label: "Smooth skin", value: m.adj.smooth, range: 0...100, onCommit: c)
            HStack {
                SmallButton("Duplicate") {
                    var d = m.wrappedValue; d.id = UUID(); d.name += " copy"
                    state.settings.masks.append(d); state.selectedMask = d.id; state.commit("Duplicate Mask")
                }
                SmallButton("Reset sliders") { m.wrappedValue.adj = LocalAdjust(); state.commit("Reset Mask") }
                SmallButton("Delete") { state.deleteMask(id) }
            }
        }
    }
}

// MARK: Panels

struct BasicPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel("Basic", key: "basic", isOn: panelSwitch(state, "basic")) {
            HStack {
                Text("Treatment").font(.system(size: 11))
                Picker("", selection: Binding(get: { state.settings.bw }, set: { state.settings.bw = $0; state.commit($0 ? "Black & White" : "Colour") })) {
                    Text("Colour").tag(false); Text("B&W").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            }
            HStack {
                SectionLabel("White balance")
                Spacer()
                Button { state.tool = .wb } label: { Image(systemName: "eyedropper") }.buttonStyle(.plain).help("Pick a neutral grey or white point (W)")
            }
            HStack(spacing: 6) {
                Text("WB").font(.system(size: 11)).foregroundStyle(Theme.dim)
                Picker("", selection: Binding(get: { state.whiteBalanceName }, set: { state.setWhiteBalance($0) })) {
                    Text("As Shot").tag("As Shot")
                    Text("Auto").tag("Auto")
                    Divider()
                    ForEach(WBPreset.all) { p in Text(p.name).tag(p.name) }
                    if state.whiteBalanceName == "Custom" { Divider(); Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small)
                if let k = state.asShotKelvin {
                    Text("\(Int((WBPreset.kelvin(forTemp: state.settings.temp, asShot: k) / 50).rounded() * 50)) K")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Theme.dim)
                        .help("Colour temperature (as shot: \(Int(k)) K)")
                }
            }
            SBHSlider(label: "Temp", value: $state.settings.temp, gradient: [Color(red: 0.3, green: 0.5, blue: 1), Color(red: 1, green: 0.85, blue: 0.3)], onCommit: c)
            SBHSlider(label: "Tint", value: $state.settings.tint, gradient: [Color(red: 0.3, green: 0.85, blue: 0.3), Color(red: 0.9, green: 0.35, blue: 0.9)], onCommit: c)
            HStack {
                SectionLabel("Tone")
                Button("Balance") { state.balanceTone() }.controlSize(.mini)
                    .help("Measure this photo and clean up highlights, shadows, whites, blacks and faces")
                    .disabled(state.balancing > 0)
                Button("Auto") { state.autoTone() }.controlSize(.mini)
            }
            SBHSlider(label: "Exposure", value: $state.settings.exposure, range: -5...5, step: 0.01, decimals: 2, onCommit: c)
            SBHSlider(label: "Contrast", value: $state.settings.contrast, onCommit: c)
            SBHSlider(label: "Highlights", value: $state.settings.highlights, onCommit: c)
            SBHSlider(label: "Shadows", value: $state.settings.shadows, onCommit: c)
            SBHSlider(label: "Whites", value: $state.settings.whites, onCommit: c)
            SBHSlider(label: "Blacks", value: $state.settings.blacks, onCommit: c)
            SBHSlider(label: "Dynamic Range", value: $state.settings.dynamicRange, range: 0...100, onCommit: c)
                .help("Brings back detail in bright and dark parts at the same time")
            HStack {
                SectionLabel("HDR")
                Spacer()
                Toggle("", isOn: Binding(get: { state.settings.hdr }, set: { state.settings.hdr = $0; state.commit($0 ? "HDR On" : "HDR Off") }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if state.settings.hdr {
                SBHSlider(label: "HDR Highlights", value: $state.settings.hdrAmount, range: 0...100, defaultValue: 50, onCommit: c)
                    .help("How much brighter than white the brightest parts get (up to 2 stops)")
                Text(AppState.screenHasHDR
                     ? "Bright parts shine above white on this screen. Export as “HEIC (HDR)” to keep it."
                     : "This screen can't show HDR, so you see the normal version. Export as “HEIC (HDR)” for HDR screens.")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            SectionLabel("Presence")
            SBHSlider(label: "Texture", value: $state.settings.texture, onCommit: c)
            SBHSlider(label: "Clarity", value: $state.settings.clarity, onCommit: c)
            SBHSlider(label: "Dehaze", value: $state.settings.dehaze, onCommit: c)
            SBHSlider(label: "Vibrance", value: $state.settings.vibrance, onCommit: c)
            SBHSlider(label: "Saturation", value: $state.settings.saturation, onCommit: c)
        }
    }
}

struct CurvePanel: View {
    @EnvironmentObject var state: AppState
    @State private var channel = 0
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel("Tone Curve", key: "curve", isOn: panelSwitch(state, "curve")) {
            HStack {
                Picker("", selection: $channel) { Text("RGB").tag(0); Text("Red").tag(1); Text("Green").tag(2); Text("Blue").tag(3) }
                    .pickerStyle(.segmented).labelsHidden()
                Menu {
                    ForEach(Presets.curvePresets.indices, id: \.self) { i in
                        Button(Presets.curvePresets[i].0) { setCurve(Presets.curvePresets[i].1); state.commit("Curve: \(Presets.curvePresets[i].0)") }
                    }
                } label: { Image(systemName: "list.bullet") }.menuStyle(.borderlessButton).frame(width: 34)
            }
            CurveEditor(points: curveBinding, color: [Theme.strong, .red, .green, Color(red: 0.4, green: 0.55, blue: 1)][channel],
                        parametric: channel == 0 ? ColorLUT.parametric(state.settings) : nil,
                        histogram: channel == 0 ? state.histogram.l : channel == 1 ? state.histogram.r : channel == 2 ? state.histogram.g : state.histogram.b,
                        onCommit: { state.commit("Tone Curve") })
            Text("Click to add a point, drag to shape, click a point to remove it.").font(.system(size: 10)).foregroundStyle(Theme.dim)
            if channel == 0 {
                SectionLabel("Region")
                SBHSlider(label: "Highlights", value: $state.settings.pcHighlights, onCommit: c)
                SBHSlider(label: "Lights", value: $state.settings.pcLights, onCommit: c)
                SBHSlider(label: "Darks", value: $state.settings.pcDarks, onCommit: c)
                SBHSlider(label: "Shadows", value: $state.settings.pcShadows, onCommit: c)
            }
        }
    }
    var curveBinding: Binding<[CurvePoint]> {
        switch channel {
        case 1: return $state.settings.curveR
        case 2: return $state.settings.curveG
        case 3: return $state.settings.curveB
        default: return $state.settings.curveRGB
        }
    }
    func setCurve(_ p: [CurvePoint]) { curveBinding.wrappedValue = p }
}

struct MixerPanel: View {
    @EnvironmentObject var state: AppState
    @State private var mode = 0
    static let bands = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]
    static let hues: [Double] = [0, 30, 60, 120, 180, 225, 270, 310]

    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel(state.settings.bw ? "B&W Mix" : "Colour Mixer", key: "hsl", isOn: panelSwitch(state, "hsl")) {
            if state.settings.bw {
                ForEach(0..<8, id: \.self) { i in
                    SBHSlider(label: MixerPanel.bands[i], value: $state.settings.hsl.lum[i], gradient: [Color.black, Color(hue: MixerPanel.hues[i] / 360, saturation: 0.7, brightness: 0.9)], onCommit: c)
                }
                SmallButton("Auto Mix") {
                    state.settings.hsl.lum = [12, 8, 4, -8, -12, -18, -6, 6]; state.commit("Auto B&W Mix")
                }
            } else {
                Picker("", selection: $mode) { Text("Hue").tag(0); Text("Saturation").tag(1); Text("Luminance").tag(2) }
                    .pickerStyle(.segmented).labelsHidden()
                ForEach(0..<8, id: \.self) { i in
                    let h = MixerPanel.hues[i] / 360
                    switch mode {
                    case 0:
                        SBHSlider(label: MixerPanel.bands[i], value: $state.settings.hsl.hue[i],
                                  gradient: [Color(hue: (h - 0.08 + 1).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.9), Color(hue: h, saturation: 0.8, brightness: 0.9), Color(hue: (h + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.9)], onCommit: c)
                    case 1:
                        SBHSlider(label: MixerPanel.bands[i], value: $state.settings.hsl.sat[i], gradient: [Color(white: 0.5), Color(hue: h, saturation: 1, brightness: 0.9)], onCommit: c)
                    default:
                        SBHSlider(label: MixerPanel.bands[i], value: $state.settings.hsl.lum[i], gradient: [Color.black, Color(hue: h, saturation: 0.8, brightness: 0.9), Color.white], onCommit: c)
                    }
                }
            }
        }
    }
}

struct GradingPanel: View {
    @EnvironmentObject var state: AppState
    @State private var region = 0
    var body: some View {
        let c: (String) -> Void = { state.commit("Colour Grading: \($0)") }
        Panel("Colour Grading", key: "grading", isOn: panelSwitch(state, "grading"), startOpen: false) {
            Picker("", selection: $region) { Text("3-Way").tag(0); Text("Shadows").tag(1); Text("Mids").tag(2); Text("Highs").tag(3); Text("Global").tag(4) }
                .pickerStyle(.segmented).labelsHidden()
            if region == 0 {
                HStack(alignment: .top) {
                    wheelBlock("Shadows", $state.settings.grading.shadows, 84)
                    wheelBlock("Highlights", $state.settings.grading.highlights, 84)
                }
                HStack { Spacer(); wheelBlock("Midtones", $state.settings.grading.midtones, 84); Spacer() }
            } else {
                let b: Binding<GradeWheel> = region == 1 ? $state.settings.grading.shadows : region == 2 ? $state.settings.grading.midtones : region == 3 ? $state.settings.grading.highlights : $state.settings.grading.global
                HStack { Spacer(); ColorWheel(wheel: b, size: 170) { state.commit("Colour Grading") }; Spacer() }
                SBHSlider(label: "Hue", value: b.hue, range: 0...360, gradient: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.8, brightness: 0.9) }, onCommit: c)
                SBHSlider(label: "Saturation", value: b.sat, range: 0...100, onCommit: c)
                SBHSlider(label: "Luminance", value: b.lum, onCommit: c)
            }
            SBHSlider(label: "Blending", value: $state.settings.grading.blending, range: 0...100, defaultValue: 50, onCommit: c)
            SBHSlider(label: "Balance", value: $state.settings.grading.balance, onCommit: c)
        }
    }
    func wheelBlock(_ t: String, _ b: Binding<GradeWheel>, _ size: CGFloat) -> some View {
        VStack(spacing: 4) {
            Text(tr(t)).font(.system(size: 10.5)).foregroundStyle(Theme.dim)
            ColorWheel(wheel: b, size: size) { state.commit("Colour Grading") }
            SBHSlider(label: "Lum", value: b.lum, onCommit: { _ in state.commit("Colour Grading") }).frame(width: size + 20)
        }
        .frame(maxWidth: .infinity)
    }
}

struct DetailPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel("Detail", key: "detail", isOn: panelSwitch(state, "detail"), startOpen: false) {
            SectionLabel("Sharpening")
            SBHSlider(label: "Amount", value: $state.settings.sharpenAmount, range: 0...150, defaultValue: 40, onCommit: c)
            SBHSlider(label: "Radius", value: $state.settings.sharpenRadius, range: 0.5...3, defaultValue: 1, step: 0.1, decimals: 1, onCommit: c)
            SBHSlider(label: "Detail", value: $state.settings.sharpenDetail, range: 0...100, defaultValue: 25, onCommit: c)
            SBHSlider(label: "Masking", value: $state.settings.sharpenMasking, range: 0...100, onCommit: c)
            SectionLabel("Denoise")
            HStack {
                Button("Night Mode") { state.nightMode() }.controlSize(.small)
                    .help("Measures the photo's noise and sets noise reduction to match; dark photos also get Auto Tone")
                Text("auto denoise for dark / high-ISO photos").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            SBHSlider(label: "Denoise", value: $state.settings.denoise, range: 0...100, onCommit: c)
                .help("Removes colour speckles and grain from high-ISO photos while keeping edges")
            SectionLabel("Noise reduction")
            SBHSlider(label: "Luminance", value: $state.settings.nrLuminance, range: 0...100, onCommit: c)
            SBHSlider(label: "Colour", value: $state.settings.nrColor, range: 0...100, defaultValue: 25, onCommit: c)
            Text("Zoom to 100 % (Z) to judge sharpening and noise.").font(.system(size: 10)).foregroundStyle(Theme.dim)
        }
    }
}

struct LensPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel("Lens Corrections", key: "lens", isOn: panelSwitch(state, "lens"), startOpen: false) {
            LensPicker()
            SectionLabel("Manual")
            Toggle("Camera's built-in correction (RAW)", isOn: Binding(get: { state.settings.lensProfile }, set: { state.settings.lensProfile = $0; state.commit("Lens Profile") }))
                .font(.system(size: 11))
            SBHSlider(label: "Distortion", value: $state.settings.lensDistortion, onCommit: c)
            SBHSlider(label: "Vignetting", value: $state.settings.lensVignetting, onCommit: c)
            SBHSlider(label: "Remove chromatic aberration", value: $state.settings.caRemoval, range: 0...100, onCommit: c)
        }
    }
}

/// Lightroom-style lens profile: choose the maker and the lens (or detect it from the photo).
struct LensPicker: View {
    @EnvironmentObject var state: AppState
    @State private var make = ""
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        let current = LensDB.find(state.settings.lensID)
        let shownMake = current?.make ?? make
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                SectionLabel("Lens profile")
                Spacer()
                Button("Auto") { state.autoDetectLens() }.controlSize(.mini).help("Find the lens from the photo's information")
            }
            if let l = state.active?.exif.lens, !l.isEmpty {
                Text("This photo: \(l)").font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(2)
            }
            Picker("Make", selection: Binding(get: { shownMake }, set: { m in make = m; if current?.make != m { state.setLens("") } })) {
                Text("None").tag("")
                ForEach(LensDB.makes, id: \.self) { Text($0).tag($0) }
            }
            .controlSize(.small).font(.system(size: 11))
            if !shownMake.isEmpty {
                Picker("Lens", selection: Binding(get: { state.settings.lensID }, set: { state.setLens($0) })) {
                    Text("Choose…").tag("")
                    ForEach(LensDB.all.filter { $0.make == shownMake }) { Text($0.name).tag($0.id) }
                }
                .controlSize(.small).font(.system(size: 11))
            }
            if let lp = current {
                if lp.maxFocal > lp.minFocal {
                    SBHSlider(label: "Focal length (mm)", value: $state.settings.lensFocal, range: lp.minFocal...lp.maxFocal,
                              defaultValue: lp.minFocal, step: 1, onCommit: c)
                }
                SBHSlider(label: "Distortion amount", value: $state.settings.lensDistortionAmount, range: 0...200, defaultValue: 100, onCommit: c)
                SBHSlider(label: "Vignetting amount", value: $state.settings.lensVignettingAmount, range: 0...200, defaultValue: 100, onCommit: c)
                Text("Typical values for this kind of lens; fine-tune with the amounts.")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct TransformPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel("Transform", key: "transform", isOn: panelSwitch(state, "transform"), startOpen: false) {
            SBHSlider(label: "Vertical", value: $state.settings.tVertical, onCommit: c)
            SBHSlider(label: "Horizontal", value: $state.settings.tHorizontal, onCommit: c)
            SBHSlider(label: "Rotate", value: $state.settings.angle, range: -45...45, step: 0.1, decimals: 1, onCommit: c)
            SBHSlider(label: "Scale", value: $state.settings.tScale, range: 50...150, defaultValue: 100, onCommit: c)
            SBHSlider(label: "Offset X", value: $state.settings.tOffsetX, range: -50...50, onCommit: c)
            SBHSlider(label: "Offset Y", value: $state.settings.tOffsetY, range: -50...50, onCommit: c)
        }
    }
}

struct EffectsPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let c: (String) -> Void = { state.commit($0) }
        Panel("Effects", key: "effects", isOn: panelSwitch(state, "effects"), startOpen: false) {
            SectionLabel("Post-crop vignetting")
            SBHSlider(label: "Amount", value: $state.settings.vignetteAmount, onCommit: c)
            SBHSlider(label: "Midpoint", value: $state.settings.vignetteMidpoint, range: 0...100, defaultValue: 50, onCommit: c)
            SBHSlider(label: "Feather", value: $state.settings.vignetteFeather, range: 0...100, defaultValue: 50, onCommit: c)
            SectionLabel("Grain")
            SBHSlider(label: "Amount", value: $state.settings.grainAmount, range: 0...100, onCommit: c)
            SBHSlider(label: "Size", value: $state.settings.grainSize, range: 0...100, defaultValue: 25, onCommit: c)
            SBHSlider(label: "Roughness", value: $state.settings.grainRoughness, range: 0...100, defaultValue: 50, onCommit: c)
            SectionLabel("Glow")
            SBHSlider(label: "Amount", value: $state.settings.glowAmount, range: 0...100, onCommit: c)
            SBHSlider(label: "Size", value: $state.settings.glowSize, range: 0...100, defaultValue: 40, onCommit: c)
            SBHSlider(label: "Threshold", value: $state.settings.glowThreshold, range: 0...100, defaultValue: 60, onCommit: c)
            SBHSlider(label: "Warmth", value: $state.settings.glowWarmth, gradient: [Color(red: 0.4, green: 0.6, blue: 1), Color(red: 1, green: 0.75, blue: 0.35)], onCommit: c)
            SectionLabel("Starburst")
            SBHSlider(label: "Amount", value: $state.settings.starAmount, range: 0...100, onCommit: c)
            SBHSlider(label: "Length", value: $state.settings.starLength, range: 0...100, defaultValue: 40, onCommit: c)
            SBHSlider(label: "Threshold", value: $state.settings.starThreshold, range: 0...100, defaultValue: 80, onCommit: c)
            SBHSlider(label: "Angle", value: $state.settings.starAngle, range: 0...90, defaultValue: 15, onCommit: c)
            HStack {
                Text("Points").font(.system(size: 11.5)).foregroundStyle(Theme.text)
                Spacer()
                Picker("", selection: Binding(get: { Int(state.settings.starPoints) }, set: { state.settings.starPoints = Double($0); c("Starburst Points") })) {
                    Text("4").tag(4); Text("6").tag(6); Text("8").tag(8); Text("12").tag(12)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 150)
            }
        }
    }
}

struct CalibrationPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let c: (String) -> Void = { state.commit("Calibration: \($0)") }
        Panel("Calibration", key: "calibration", isOn: panelSwitch(state, "calibration"), startOpen: false) {
            SBHSlider(label: "Shadows tint", value: $state.settings.calibration.shadowTint, gradient: [.green, .purple], onCommit: c)
            SectionLabel("Red primary")
            SBHSlider(label: "Hue", value: $state.settings.calibration.redHue, gradient: [.purple, .red, .orange], onCommit: c)
            SBHSlider(label: "Saturation", value: $state.settings.calibration.redSat, onCommit: c)
            SectionLabel("Green primary")
            SBHSlider(label: "Hue", value: $state.settings.calibration.greenHue, gradient: [.yellow, .green, .cyan], onCommit: c)
            SBHSlider(label: "Saturation", value: $state.settings.calibration.greenSat, onCommit: c)
            SectionLabel("Blue primary")
            SBHSlider(label: "Hue", value: $state.settings.calibration.blueHue, gradient: [.cyan, .blue, .purple], onCommit: c)
            SBHSlider(label: "Saturation", value: $state.settings.calibration.blueSat, onCommit: c)
        }
    }
}
