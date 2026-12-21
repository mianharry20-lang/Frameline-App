import SwiftUI
import CoreImage

/// Develop on the phone: the photo on top (press and hold for Before), filmstrip, and the Mac's panels below.
struct BDevelopTab: View {
    @EnvironmentObject var state: AppState
    @AppStorage("BDevPanel") private var panelRaw = DevPanel.auto.rawValue

    enum DevPanel: String, CaseIterable, Identifiable {
        case auto = "Auto", presets = "Presets", light = "Light", color = "Colour", mix = "Mixer", grade = "Grading",
             effects = "Effects", detail = "Detail", masks = "Masks", geometry = "Geometry", history = "History"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .auto: return "wand.and.rays"
            case .presets: return "square.stack.3d.up"
            case .light: return "sun.max"
            case .color: return "thermometer.sun"
            case .mix: return "paintpalette"
            case .grade: return "circle.lefthalf.filled"
            case .effects: return "sparkles"
            case .detail: return "scope"
            case .masks: return "person.crop.rectangle"
            case .geometry: return "crop.rotate"
            case .history: return "clock.arrow.circlepath"
            }
        }
    }
    var panel: DevPanel { DevPanel(rawValue: panelRaw) ?? .auto }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            if state.active == nil {
                ContentUnavailableView("No photo", systemImage: "photo", description: Text("Add photos in Library, then tap one to edit it."))
                    .foregroundStyle(B.text)
            } else if wide {
                HStack(spacing: 0) {
                    VStack(spacing: 0) { BCanvas(); BFilmstrip().frame(height: 62) }
                    panels.frame(width: min(380, g.size.width * 0.42))
                }
            } else {
                VStack(spacing: 0) {
                    BCanvas().frame(height: max(220, g.size.height * 0.42))
                    BFilmstrip().frame(height: 58)
                    panels
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { state.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(state.historyIndex <= 0)
                Button { state.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(state.historyIndex >= state.history.count - 1)
            }
        }
        .sheet(isPresented: Binding(get: { state.peoplePicker != nil }, set: { if !$0 { state.peoplePicker = nil } })) { BPeoplePicker() }
        .onAppear { state.setModule(.develop) }
    }

    var panels: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DevPanel.allCases) { p in BChip(title: p.rawValue, icon: p.icon, on: p == panel) { panelRaw = p.rawValue } }
                }.padding(.horizontal, 12).padding(.vertical, 8)
            }
            ScrollView {
                VStack(spacing: 12) { content }.padding(.horizontal, 12).padding(.bottom, 24)
            }
        }
        .foregroundStyle(B.text)
        .background(Color.black.opacity(0.2))
    }

    @ViewBuilder var content: some View {
        switch panel {
        case .auto: AutoPanel()
        case .presets: PresetPanel()
        case .light: LightPanel()
        case .color: ColorPanel()
        case .mix: MixerPanel()
        case .grade: GradingPanel()
        case .effects: EffectsPanel()
        case .detail: DetailPanel()
        case .masks: MaskPanel()
        case .geometry: GeometryPanel()
        case .history: HistoryPanel()
        }
    }
}

// MARK: canvas

/// Shows the engine's finished picture. Pinch to zoom, double-tap to fit, press and hold for Before.
struct BCanvas: View {
    @EnvironmentObject var state: AppState
    @State private var shown: UIImage?
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var holding = false

    var body: some View {
        let img = (holding ? state.beforeImage : nil) ?? state.displayImage
        ZStack {
            Color.black.opacity(0.35)
            if let shown {
                Image(uiImage: shown).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .scaleEffect(scale).offset(offset)
            } else { ProgressView() }
            VStack {
                HStack {
                    if holding { Text("Before").font(.caption.bold()).padding(6).background(.ultraThinMaterial, in: Capsule()) }
                    Spacer()
                    if state.loading { ProgressView().padding(6) }
                }
                Spacer()
            }.padding(8)
        }
        .clipped()
        .contentShape(Rectangle())
        .gesture(MagnificationGesture().onChanged { v in scale = max(1, min(8, base * v)) }.onEnded { _ in base = scale; if scale == 1 { offset = .zero; lastOffset = .zero } })
        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { v in
            guard scale > 1 else { return }
            offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
        }.onEnded { _ in lastOffset = offset })
        .onTapGesture(count: 2) { withAnimation(.spring) { scale = scale > 1 ? 1 : 2.5; base = scale; if scale == 1 { offset = .zero; lastOffset = .zero } } }
        .onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { p in holding = p; state.before = p })
        .task(id: img.map { ObjectIdentifier($0) }) {
            guard let img else { shown = nil; return }
            let out = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                let e = img.extent
                guard e.width.isFinite, e.height.isFinite, e.width > 0,
                      let cg = Engine.shared.context.createCGImage(img, from: e, format: .RGBA8, colorSpace: Engine.shared.srgb) else { return nil }
                return UIImage(cgImage: cg)
            }.value
            if let out { shown = out }
        }
        .onChange(of: state.activeID) { _, _ in scale = 1; base = 1; offset = .zero; lastOffset = .zero }
    }
}

struct BFilmstrip: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if let lib = state.library {
            ScrollViewReader { sv in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        ForEach(state.visible) { p in
                            BThumb(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 200)
                                .frame(width: 52, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.id == state.activeID ? B.accent : .clear, lineWidth: 2))
                                .id(p.id)
                                .onTapGesture { state.setActive(p.id) }
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 5)
                }
                .onAppear { if let a = state.activeID { sv.scrollTo(a, anchor: .center) } }
            }
        }
    }
}

// MARK: helpers

extension AppState {
    func bind(_ kp: WritableKeyPath<DevelopSettings, Double>) -> Binding<Double> {
        Binding(get: { self.settings[keyPath: kp] }, set: { self.settings[keyPath: kp] = $0 })
    }
    func bindBool(_ kp: WritableKeyPath<DevelopSettings, Bool>, _ label: String) -> Binding<Bool> {
        Binding(get: { self.settings[keyPath: kp] }, set: { self.settings[keyPath: kp] = $0; self.commit(label) })
    }
}

/// One slider bound to a develop setting; the change becomes an undo step when the finger lifts.
struct S: View {
    @EnvironmentObject var state: AppState
    var label: String
    var kp: WritableKeyPath<DevelopSettings, Double>
    var range: ClosedRange<Double> = -100...100
    var format = "%+.0f"
    var reset: Double = 0
    init(_ label: String, _ kp: WritableKeyPath<DevelopSettings, Double>, _ range: ClosedRange<Double> = -100...100, format: String = "%+.0f", reset: Double = 0) {
        self.label = label; self.kp = kp; self.range = range; self.format = format; self.reset = reset
    }
    var body: some View {
        BSlider(label: label, value: state.bind(kp), range: range, format: format, reset: reset) { state.commit(label) }
    }
}

// MARK: panels

struct AutoPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        BCard(title: "One tap") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                Button { state.autoTone() } label: { Label("Auto", systemImage: "wand.and.rays") }.buttonStyle(BPill(prominent: true))
                Button { state.balanceTone() } label: { Label("Balance Tone", systemImage: "circle.lefthalf.filled") }.buttonStyle(BPill())
                Button { state.setWhiteBalance("Auto") } label: { Label("Auto WB", systemImage: "eyedropper") }.buttonStyle(BPill())
                Button { state.nightMode() } label: { Label("Night", systemImage: "moon.stars") }.buttonStyle(BPill())
                Button { state.portraitRetouch(state.targets, skin: 40, eyes: 30, teeth: 30) } label: { Label("Retouch", systemImage: "face.smiling") }.buttonStyle(BPill())
                Button { state.autoDetectLens() } label: { Label("Lens fix", systemImage: "camera.aperture") }.buttonStyle(BPill())
            }
        }
        BCard(title: "White balance") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(["As Shot", "Auto"] + WBPreset.all.map(\.name), id: \.self) { n in BChip(title: n) { state.setWhiteBalance(n) } }
                }
            }
        }
        BCard(title: "Copy & paste") {
            HStack {
                Button("Copy") { state.copySettings(SettingGroups.defaultSelection) }.buttonStyle(BPill())
                Button("Paste") { state.pasteSettings() }.buttonStyle(BPill())
                Button("Reset", role: .destructive) { state.resetSettings() }.buttonStyle(BPill())
            }
            Toggle("Black & White", isOn: state.bindBool(\.bw, "Black & White")).font(.subheadline).tint(B.accent)
        }
    }
}

struct PresetPanel: View {
    @EnvironmentObject var state: AppState
    @State private var folder = "Wedding"
    @State private var newName = ""
    @State private var naming = false
    var body: some View {
        let user = state.library?.presets ?? []
        let folders = Presets.sortTops(Array(Set(Presets.builtin.map { Presets.split($0.folder).top } + user.map { Presets.split($0.folder).top })))
        BCard {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(folders, id: \.self) { f in BChip(title: f, on: f == folder) { folder = f } } }
            }
            let items: [(String, String, [String: Any])] = Presets.builtin.filter { Presets.split($0.folder).top == folder }.map { ($0.id, $0.name, $0.dict) }
                + user.filter { Presets.split($0.folder).top == folder }.map { ($0.id.uuidString, $0.name, $0.dict) }
            if items.isEmpty { Text("No presets here yet").font(.footnote).foregroundStyle(B.dim) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(items, id: \.0) { it in
                    Button { state.applyPreset(it.2, name: it.1, look: true) } label: {
                        Text(it.1).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 44).padding(6)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }
            Toggle("Fit presets to each photo", isOn: Binding(get: { state.adaptPresets }, set: { state.adaptPresets = $0 })).font(.subheadline).tint(B.accent)
            Button { naming = true } label: { Label("Save current look as preset", systemImage: "plus") }.buttonStyle(BPill())
        }
        .alert("New preset", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") { if !newName.isEmpty { state.savePreset(name: newName, folder: "My Presets", groups: SettingGroups.defaultSelection); folder = "My Presets"; newName = "" } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct LightPanel: View {
    var body: some View {
        BCard(title: "Light") {
            S("Exposure", \.exposure, -5...5, format: "%+.2f")
            S("Contrast", \.contrast)
            S("Highlights", \.highlights)
            S("Shadows", \.shadows)
            S("Whites", \.whites)
            S("Blacks", \.blacks)
            S("Dynamic range", \.dynamicRange)
        }
        BCard(title: "Tone curve") {
            S("Highlights", \.pcHighlights)
            S("Lights", \.pcLights)
            S("Darks", \.pcDarks)
            S("Shadows", \.pcShadows)
        }
    }
}

struct ColorPanel: View {
    var body: some View {
        BCard(title: "White balance") {
            S("Temp", \.temp)
            S("Tint", \.tint)
        }
        BCard(title: "Presence") {
            S("Texture", \.texture)
            S("Clarity", \.clarity)
            S("Dehaze", \.dehaze)
            S("Vibrance", \.vibrance)
            S("Saturation", \.saturation)
        }
    }
}

struct MixerPanel: View {
    @EnvironmentObject var state: AppState
    @State private var mode = 0
    static let names = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]
    static let colors: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink]
    var body: some View {
        BCard(title: "Colour mixer") {
            Picker("", selection: $mode) { Text("Hue").tag(0); Text("Saturation").tag(1); Text("Luminance").tag(2) }.pickerStyle(.segmented)
            ForEach(0..<8, id: \.self) { i in
                HStack(spacing: 8) {
                    Circle().fill(Self.colors[i]).frame(width: 10, height: 10)
                    BSlider(label: Self.names[i], value: band(i), range: -100...100) { state.commit("Colour mixer") }
                }
            }
        }
    }
    func band(_ i: Int) -> Binding<Double> {
        let kp: WritableKeyPath<HSLBands, [Double]> = mode == 0 ? \.hue : (mode == 1 ? \.sat : \.lum)
        return Binding(get: { state.settings.hsl[keyPath: kp][i] }, set: { state.settings.hsl[keyPath: kp][i] = $0 })
    }
}

struct GradingPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        wheel("Shadows", \.shadows)
        wheel("Midtones", \.midtones)
        wheel("Highlights", \.highlights)
    }
    func wheel(_ title: String, _ kp: WritableKeyPath<ColorGrading, GradeWheel>) -> some View {
        BCard(title: title) {
            let w = state.settings.grading[keyPath: kp]
            HStack {
                Circle().fill(Color(hue: w.hue / 360, saturation: min(1, w.sat / 100 + 0.15), brightness: 0.9)).frame(width: 22, height: 22)
                Text(String(format: "%.0f° · %.0f", w.hue, w.sat)).font(.caption.monospaced()).foregroundStyle(B.dim)
            }
            BSlider(label: "Hue", value: Binding(get: { state.settings.grading[keyPath: kp].hue }, set: { state.settings.grading[keyPath: kp].hue = $0 }), range: 0...360, format: "%.0f°") { state.commit("Grading") }
            BSlider(label: "Saturation", value: Binding(get: { state.settings.grading[keyPath: kp].sat }, set: { state.settings.grading[keyPath: kp].sat = $0 }), range: 0...100, format: "%.0f") { state.commit("Grading") }
            BSlider(label: "Luminance", value: Binding(get: { state.settings.grading[keyPath: kp].lum }, set: { state.settings.grading[keyPath: kp].lum = $0 }), range: -100...100) { state.commit("Grading") }
        }
    }
}

struct EffectsPanel: View {
    var body: some View {
        BCard(title: "Vignette") { S("Amount", \.vignetteAmount); S("Midpoint", \.vignetteMidpoint, 0...100, format: "%.0f", reset: 50); S("Feather", \.vignetteFeather, 0...100, format: "%.0f", reset: 50) }
        BCard(title: "Grain") { S("Amount", \.grainAmount, 0...100, format: "%.0f"); S("Size", \.grainSize, 0...100, format: "%.0f", reset: 25); S("Roughness", \.grainRoughness, 0...100, format: "%.0f", reset: 50) }
        BCard(title: "Glow") { S("Amount", \.glowAmount, 0...100, format: "%.0f"); S("Size", \.glowSize, 0...100, format: "%.0f", reset: 40); S("Threshold", \.glowThreshold, 0...100, format: "%.0f", reset: 60); S("Warmth", \.glowWarmth) }
        BCard(title: "Starburst") { S("Amount", \.starAmount, 0...100, format: "%.0f"); S("Length", \.starLength, 0...100, format: "%.0f", reset: 40); S("Points", \.starPoints, 4...12, format: "%.0f", reset: 6); S("Angle", \.starAngle, 0...90, format: "%.0f°", reset: 15) }
    }
}

struct DetailPanel: View {
    var body: some View {
        BCard(title: "Sharpening") {
            S("Amount", \.sharpenAmount, 0...150, format: "%.0f", reset: 40)
            S("Radius", \.sharpenRadius, 0.5...3, format: "%.1f", reset: 1)
            S("Detail", \.sharpenDetail, 0...100, format: "%.0f", reset: 25)
            S("Masking", \.sharpenMasking, 0...100, format: "%.0f")
        }
        BCard(title: "Noise reduction") {
            S("Luminance", \.nrLuminance, 0...100, format: "%.0f")
            S("Colour", \.nrColor, 0...100, format: "%.0f", reset: 25)
        }
    }
}

struct GeometryPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        BCard(title: "Straighten") {
            S("Angle", \.angle, -45...45, format: "%+.1f°")
            Toggle("Flip horizontally", isOn: state.bindBool(\.flipH, "Flip")).font(.subheadline).tint(B.accent)
        }
        BCard(title: "Aspect") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AppState.aspects.indices, id: \.self) { i in
                        let a = AppState.aspects[i]
                        BChip(title: a.1, on: state.settings.aspect == a.0) { state.setAspect(a.0) }
                    }
                }
            }
        }
        BCard(title: "Lens & perspective") {
            Button { state.autoDetectLens() } label: { Label("Find lens profile", systemImage: "camera.aperture") }.buttonStyle(BPill())
            S("Distortion", \.lensDistortion)
            S("Vignetting", \.lensVignetting)
            S("Vertical", \.tVertical)
            S("Horizontal", \.tHorizontal)
        }
    }
}

struct HistoryPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        BCard(title: "History") {
            if state.history.isEmpty { Text("No edits yet").font(.footnote).foregroundStyle(B.dim) }
            ForEach(Array(state.history.enumerated()).reversed(), id: \.offset) { i, h in
                Button { state.gotoHistory(i) } label: {
                    HStack { Text(h.label).lineLimit(1); Spacer(); if i == state.historyIndex { Image(systemName: "checkmark").foregroundStyle(B.accent) } }
                        .font(.subheadline).padding(.vertical, 4)
                }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: masks

struct MaskPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        BCard(title: "Add a mask") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                Button { state.createAIMask(.subject) } label: { Label("Subject", systemImage: "person.fill") }.buttonStyle(BPill())
                Button { state.createAIMask(.sky) } label: { Label("Sky", systemImage: "cloud.sun") }.buttonStyle(BPill())
                Button { state.scanPeople() } label: { Label("People", systemImage: "person.2") }.buttonStyle(BPill())
                Button { state.addShapeMask(.radial) } label: { Label("Radial", systemImage: "circle.dashed") }.buttonStyle(BPill())
                Button { state.addShapeMask(.linear) } label: { Label("Linear", systemImage: "rectangle.tophalf.inset.filled") }.buttonStyle(BPill())
            }
        }
        if !state.settings.masks.isEmpty {
            BCard(title: "Masks") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.settings.masks) { m in BChip(title: m.name, on: m.id == state.selectedMask) { state.selectedMask = m.id } }
                    }
                }
                Toggle("Show mask overlay", isOn: $state.showMaskOverlay).font(.subheadline).tint(B.accent)
            }
        }
        if let id = state.selectedMask, let m = state.settings.masks.first(where: { $0.id == id }) {
            BCard(title: m.name) {
                HStack {
                    Toggle("Invert", isOn: Binding(get: { m.invert }, set: { v in state.updateMask(id) { $0.invert = v }; state.commit("Invert mask") })).tint(B.accent)
                    Button(role: .destructive) { state.deleteMask(id) } label: { Image(systemName: "trash") }
                }.font(.subheadline)
                if m.kind == .radial || m.kind == .linear {
                    if m.kind == .radial {
                        mslider("Centre X", id, \.cx, 0...1, "%.2f"); mslider("Centre Y", id, \.cy, 0...1, "%.2f")
                        mslider("Width", id, \.rx, 0.02...1, "%.2f"); mslider("Height", id, \.ry, 0.02...1, "%.2f")
                    } else {
                        mslider("Start", id, \.y0, 0...1, "%.2f"); mslider("End", id, \.y1, 0...1, "%.2f")
                    }
                    mslider("Feather", id, \.feather, 0...100, "%.0f")
                }
                adj("Exposure", id, \.exposure, -4...4, "%+.2f")
                adj("Contrast", id, \.contrast); adj("Highlights", id, \.highlights); adj("Shadows", id, \.shadows)
                adj("Whites", id, \.whites); adj("Blacks", id, \.blacks)
                adj("Temp", id, \.temp); adj("Tint", id, \.tint); adj("Saturation", id, \.saturation)
                adj("Clarity", id, \.clarity); adj("Dehaze", id, \.dehaze); adj("Sharpness", id, \.sharpness)
                adj("Smooth skin", id, \.smooth, 0...100, "%.0f")
            }
        }
    }
    func adj(_ l: String, _ id: UUID, _ kp: WritableKeyPath<LocalAdjust, Double>, _ r: ClosedRange<Double> = -100...100, _ f: String = "%+.0f") -> some View {
        BSlider(label: l, value: Binding(get: { state.settings.masks.first { $0.id == id }?.adj[keyPath: kp] ?? 0 },
                                         set: { v in state.updateMask(id) { $0.adj[keyPath: kp] = v } }), range: r, format: f) { state.commit("Mask \(l)") }
    }
    func mslider(_ l: String, _ id: UUID, _ kp: WritableKeyPath<Mask, Double>, _ r: ClosedRange<Double>, _ f: String) -> some View {
        BSlider(label: l, value: Binding(get: { state.settings.masks.first { $0.id == id }?[keyPath: kp] ?? 0 },
                                         set: { v in state.updateMask(id) { $0[keyPath: kp] = v } }), range: r, format: f, reset: Mask()[keyPath: kp]) { state.commit("Mask \(l)") }
    }
}

struct BPeoplePicker: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<Int> = []
    @State private var parts: Set<PersonPart> = [.entire]
    var body: some View {
        NavigationStack {
            List {
                Section("People (none chosen = everyone)") {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(state.peoplePicker ?? []) { p in
                                VStack {
                                    Group {
                                        if let t = p.thumb { Image(uiImage: t).resizable().scaledToFill() } else { Image(systemName: "person.fill").resizable().scaledToFit().padding(14) }
                                    }
                                    .frame(width: 64, height: 64).clipShape(Circle())
                                    .overlay(Circle().stroke(chosen.contains(p.number) ? B.accent : .clear, lineWidth: 3))
                                    Text("Person \(p.number)").font(.caption)
                                }
                                .onTapGesture { if chosen.contains(p.number) { chosen.remove(p.number) } else { chosen.insert(p.number) } }
                            }
                        }
                    }
                }
                Section("Parts") {
                    ForEach(PersonPart.allCases) { part in
                        Toggle(part.title, isOn: Binding(get: { parts.contains(part) }, set: { if $0 { parts.insert(part) } else { parts.remove(part) } }))
                    }
                }
            }
            .navigationTitle("People mask").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { state.peoplePicker = nil; dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { state.createPeopleMask(people: chosen.sorted(), parts: parts); state.peoplePicker = nil; dismiss() }.disabled(parts.isEmpty)
                }
            }
        }
    }
}
