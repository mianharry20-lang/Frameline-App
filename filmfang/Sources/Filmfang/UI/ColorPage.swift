import SwiftUI
import AppKit

struct ColorPage: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VSplitView {
            HStack(spacing: 0) {
                LookBrowser().frame(width: 220)
                Rectangle().fill(FF.line).frame(width: 1)
                ProgramViewer(title: "Viewer")
                Rectangle().fill(FF.line).frame(width: 1)
                NodeChain().frame(width: 300)
            }
            .frame(minHeight: 240, idealHeight: 400)
            VStack(spacing: 0) {
                ClipStrip().frame(height: 86)
                HStack(spacing: 0) {
                    ColorPalette()
                    Rectangle().fill(FF.line).frame(width: 1)
                    ScopePanel().frame(width: 430)
                }
            }
            .frame(minHeight: 300)
        }
        .onChange(of: app.playhead) { _, _ in if !app.isPlaying { app.updateScopes() } }
    }
}

/// Built-in looks and the user's LUT folder.
struct LookBrowser: View {
    @EnvironmentObject var app: AppState
    @State private var luts: [URL] = []
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Looks & LUTs")
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LOOKS").font(.system(size: 9, weight: .bold)).foregroundStyle(FF.dim)
                    ForEach(Array(Looks.all.enumerated()), id: \.offset) { i, l in
                        Button { app.applyLook(i) } label: { HStack { Image(systemName: "paintpalette"); Text(l.0); Spacer() } }
                            .buttonStyle(FFButtonStyle())
                    }
                    Text("LUTS").font(.system(size: 9, weight: .bold)).foregroundStyle(FF.dim).padding(.top, 6)
                    Button { app.loadLUT(); refresh() } label: { Label("Add .cube LUT…", systemImage: "plus") }.buttonStyle(FFButtonStyle())
                    ForEach(luts, id: \.self) { u in
                        Button { addLUT(u) } label: { HStack { Image(systemName: "cube"); Text(u.deletingPathExtension().lastPathComponent).lineLimit(1); Spacer() } }
                            .buttonStyle(FFButtonStyle())
                    }
                    Text("A LUT is added as its own node after your corrections. Camera LUTs (e.g. S-Log3 → 709) expect log input: switch off “Convert log” on the Input tab when you use one.")
                        .font(FF.small).foregroundStyle(FF.dim).padding(.top, 4)
                }.padding(8)
            }
        }
        .background(FF.panel)
        .onAppear(perform: refresh)
    }
    func refresh() {
        let dir = ProjectStore.folder.appendingPathComponent("LUTs")
        luts = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension.lowercased() == "cube" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func addLUT(_ u: URL) {
        var n = GradeNode(name: u.deletingPathExtension().lastPathComponent)
        n.kind = .lut; n.lutPath = u.path
        app.updateGrade { $0.nodes.append(n) }
        app.selectedNode = n.id
    }
}

/// Serial node chain: Input → 01 → 02 → … → Output.
struct NodeChain: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Nodes") {
                IconButton(icon: "plus.square", help: "Add serial node (⌥S)") { app.addNode() }
                IconButton(icon: "cube", help: "Add LUT node") { app.addNode(lut: true) }
            }
            if let c = app.colorClip {
                let g = c.grade
                let sel = app.selectedNode ?? g.nodes.first?.id
                ScrollView {
                    VStack(spacing: 0) {
                        endpoint("Input · \(inputLabel(c))", icon: "arrow.right.circle")
                        ForEach(Array(g.nodes.enumerated()), id: \.element.id) { i, n in
                            connector()
                            HStack(spacing: 6) {
                                Text(String(format: "%02d", i + 1)).font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .frame(width: 22, height: 22).background(Circle().fill(n.kind == .lut ? FF.warn.opacity(0.6) : FF.accentDim))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(n.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                    Text(n.kind == .lut ? (n.lutPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "no LUT") : (n.isIdentity ? "no change" : "corrector"))
                                        .font(FF.small).foregroundStyle(FF.dim).lineLimit(1)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(get: { n.enabled }, set: { v in app.updateGrade { g in if let k = g.nodes.firstIndex(where: { $0.id == n.id }) { g.nodes[k].enabled = v } } }))
                                    .toggleStyle(.switch).controlSize(.mini).labelsHidden().help("Enable node")
                                IconButton(icon: "trash", help: "Delete node") { app.deleteNode(n.id) }
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(n.id == sel ? FF.accentDim.opacity(0.7) : FF.panel2))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(n.id == sel ? FF.accent : FF.line))
                            .opacity(n.enabled ? 1 : 0.5)
                            .contentShape(Rectangle())
                            .onTapGesture { app.selectedNode = n.id }
                        }
                        connector()
                        endpoint("Output · Rec.709", icon: "checkmark.circle")
                    }.padding(10)
                }
                HStack {
                    Button("Copy grade") { app.copyGrade() }
                    Button("Paste") { app.pasteGrade() }.disabled(app.project.savedGrade == nil)
                    Menu("More") {
                        Button("Paste to all clips") { app.pasteGrade(toAll: true) }.disabled(app.project.savedGrade == nil)
                        Button("Paste to clips from the same camera") { app.pasteGrade(sameCamera: true) }.disabled(app.project.savedGrade == nil)
                        Divider()
                        Button(g.bypass ? "Turn grade on" : "Bypass grade") { app.updateGrade { $0.bypass.toggle() } }
                        Button("Reset grade") { app.resetGrade() }
                    }.menuStyle(.borderlessButton).fixedSize()
                }.buttonStyle(FFButtonStyle()).padding(6)
            } else {
                Spacer(); Text("Put the playhead over a clip").foregroundStyle(FF.dim); Spacer()
            }
        }.background(FF.panel)
    }
    func inputLabel(_ c: Clip) -> String {
        guard let m = app.media(c.mediaID) else { return "" }
        let i = c.grade.inputOverride ?? m.input
        return i.isLog && c.grade.convertLog ? "\(i.short) → 709" : i.short
    }
    func endpoint(_ t: String, icon: String) -> some View {
        HStack { Image(systemName: icon).foregroundStyle(FF.dim); Text(t).font(FF.small).foregroundStyle(FF.dim); Spacer() }
            .padding(6).background(RoundedRectangle(cornerRadius: 6).stroke(FF.line, style: StrokeStyle(lineWidth: 1, dash: [3])))
    }
    func connector() -> some View { Rectangle().fill(FF.accent.opacity(0.6)).frame(width: 2, height: 12) }
}

/// Thumbnails of the timeline's video clips; click to grade one.
struct ClipStrip: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var thumbs = Thumbs.shared
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                if let s = app.seq {
                    let clips = s.clips.filter { $0.kind == .video }.sorted { ($0.start, $0.track) < ($1.start, $1.track) }
                    ForEach(Array(clips.enumerated()), id: \.element.id) { i, c in
                        let m = app.media(c.mediaID)
                        let cur = app.colorClip?.id == c.id
                        VStack(spacing: 1) {
                            ZStack(alignment: .topTrailing) {
                                CGImageView(image: m.flatMap { thumbs.image($0, at: c.sourceIn + 0.1) }).frame(width: 96, height: 54).clipped()
                                if !c.grade.isIdentity(for: .rec709) || (m?.input.isLog ?? false) {
                                    Circle().fill(c.grade.nodes.allSatisfy(\.isIdentity) ? FF.dim : FF.accent).frame(width: 7, height: 7).padding(3)
                                }
                            }
                            Text("\(String(format: "%02d", i + 1))  \(s.rate.timecode(c.start))").font(.system(size: 9, design: .monospaced)).foregroundStyle(cur ? FF.accent : FF.dim)
                        }
                        .padding(3)
                        .background(RoundedRectangle(cornerRadius: 3).stroke(cur ? FF.accent : Color.clear, lineWidth: 2))
                        .onTapGesture { app.selectedClips = [c.id]; app.selectedNode = c.grade.nodes.first?.id; app.player.pause(); app.seek(c.start + min(c.duration / 2, 12)) }
                    }
                }
            }.padding(.horizontal, 6)
        }
        .background(FF.header)
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}

/// Primaries wheels, adjustments, curves and input colour of the selected node/clip.
struct ColorPalette: View {
    @EnvironmentObject var app: AppState
    @State private var tab = 0
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $tab) {
                    Text("Primaries").tag(0); Text("Curves").tag(1); Text("Input").tag(2); Text("LUT").tag(3)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 330)
                Spacer()
                if let n = node { Text("Node: \(n.name)").font(FF.small).foregroundStyle(FF.dim) }
                IconButton(icon: "arrow.counterclockwise", help: "Reset this node") { app.updateNode { n in let id = n.id, name = n.name, kind = n.kind, lut = n.lutPath; n = GradeNode(); n.id = id; n.name = name; n.kind = kind; n.lutPath = lut } }
            }.padding(6).background(FF.header)
            if app.colorClip == nil {
                Spacer(); Text("No clip under the playhead").foregroundStyle(FF.dim); Spacer()
            } else {
                switch tab {
                case 0: primaries
                case 1: CurvesEditor()
                case 2: inputTab
                default: lutTab
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FF.panel)
    }

    var node: GradeNode? {
        guard let c = app.colorClip else { return nil }
        return c.grade.nodes.first { $0.id == app.selectedNode } ?? c.grade.nodes.first
    }
    func nb<T>(_ kp: WritableKeyPath<GradeNode, T>, _ def: T) -> Binding<T> {
        Binding(get: { node?[keyPath: kp] ?? def }, set: { v in app.updateNode { $0[keyPath: kp] = v } })
    }

    var primaries: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 18) {
                    ColorWheel(title: "Lift", wheel: nb(\.lift, Wheel()))
                    ColorWheel(title: "Gamma", wheel: nb(\.gamma, Wheel()))
                    ColorWheel(title: "Gain", wheel: nb(\.gain, Wheel()))
                    ColorWheel(title: "Offset", wheel: nb(\.offset, Wheel()))
                }.padding(.top, 6)
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        ValueSlider(label: "Contrast", value: nb(\.contrast, 1), range: 0...2, defaultValue: 1, format: "%.3f")
                        ValueSlider(label: "Pivot", value: nb(\.pivot, 0.435), range: 0.05...0.95, defaultValue: 0.435, format: "%.3f")
                        ValueSlider(label: "Saturation", value: Binding(get: { (node?.saturation ?? 1) * 50 }, set: { v in app.updateNode { $0.saturation = v / 50 } }), range: 0...100, defaultValue: 50, format: "%.1f")
                        ValueSlider(label: "Hue", value: Binding(get: { (node?.hue ?? 0) / 3.6 + 50 }, set: { v in app.updateNode { $0.hue = (v - 50) * 3.6 } }), range: 0...100, defaultValue: 50, format: "%.1f")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ValueSlider(label: "Temp", value: nb(\.temp, 0), range: -100...100, format: "%.0f")
                        ValueSlider(label: "Tint", value: nb(\.tint, 0), range: -100...100, format: "%.0f")
                        ValueSlider(label: "Shadows", value: nb(\.shadows, 0), range: -100...100, format: "%.0f")
                        ValueSlider(label: "Highlights", value: nb(\.highlights, 0), range: -100...100, format: "%.0f")
                    }
                }
                Text("Drag a wheel's dot for colour, the strip under it for brightness. Hold ⌥ for fine moves. Double-click resets.")
                    .font(FF.small).foregroundStyle(FF.dim)
            }.padding(8)
        }
    }

    var inputTab: some View {
        let c = app.colorClip!
        let m = app.media(c.mediaID)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Camera colour").font(.system(size: 12, weight: .semibold))
            Text("Detected: \(m?.detectedInput.label ?? "-")\(m?.camera.isEmpty == false ? " · \(m!.camera)" : "")").foregroundStyle(FF.dim)
            Picker("This clip is", selection: Binding(get: { c.grade.inputOverride }, set: { v in app.updateGrade { $0.inputOverride = v } })) {
                Text("Automatic (\(m?.input.short ?? ""))").tag(ColorInput?.none)
                ForEach(ColorInput.allCases) { Text($0.label).tag(ColorInput?.some($0)) }
            }.frame(width: 380)
            Toggle("Convert log to normal Rec.709 (turn off if you use a camera LUT instead)", isOn: Binding(get: { c.grade.convertLog }, set: { v in app.updateGrade { $0.convertLog = v } }))
            ValueSlider(label: "Exposure", value: Binding(get: { c.grade.exposure }, set: { v in app.updateGrade { $0.exposure = v } }), range: -3...3, format: "%+.2f EV", width: 220)
            Text("Log footage (S-Log3, Apple Log, HLG) is converted with the cameras' published formulas in 16-bit float, with a soft highlight roll-off, before your nodes. Exposure works in scene light, like opening the lens.")
                .font(FF.small).foregroundStyle(FF.dim).frame(maxWidth: 560, alignment: .leading)
            Spacer()
        }.padding(12)
    }

    var lutTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let n = node, n.kind == .lut {
                Text("LUT node: \(n.lutPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "none")").font(.system(size: 12, weight: .semibold))
                ValueSlider(label: "Mix", value: Binding(get: { (node?.lutMix ?? 1) * 100 }, set: { v in app.updateNode { $0.lutMix = v / 100 } }), range: 0...100, defaultValue: 100, format: "%.0f%%", width: 220)
                Button("Choose another .cube…") { app.loadLUT() }.buttonStyle(FFButtonStyle())
            } else {
                Text("Select a LUT node, or add one:").foregroundStyle(FF.dim)
                Button("Add .cube LUT…") { app.loadLUT() }.buttonStyle(FFButtonStyle())
            }
            Spacer()
        }.padding(12)
    }
}

/// Custom curves: Y (master), R, G, B. Click to add a point, drag to move, double-click a point to remove.
struct CurvesEditor: View {
    @EnvironmentObject var app: AppState
    @State private var ch = 0
    @State private var dragIndex: Int? = nil
    var kp: WritableKeyPath<GradeNode, [CurvePoint]> { [\GradeNode.curveMaster, \.curveR, \.curveG, \.curveB][ch] }
    var color: Color { [Color.white, Color(red: 1, green: 0.4, blue: 0.4), Color(red: 0.4, green: 1, blue: 0.45), Color(red: 0.45, green: 0.6, blue: 1)][ch] }
    var node: GradeNode? { app.colorClip.flatMap { c in c.grade.nodes.first { $0.id == app.selectedNode } ?? c.grade.nodes.first } }
    var pts: [CurvePoint] { let p = node?[keyPath: kp] ?? []; return p.count < 2 ? [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)] : p.sorted { $0.x < $1.x } }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 6) {
                ForEach(0..<4) { i in
                    Button(["Y", "R", "G", "B"][i]) { ch = i }.buttonStyle(FFButtonStyle(active: ch == i)).frame(width: 34)
                }
                Button("Reset") { app.updateNode { $0[keyPath: kp] = [] } }.buttonStyle(FFButtonStyle())
            }
            GeometryReader { g in
                let s = min(g.size.width, g.size.height)
                ZStack {
                    Rectangle().fill(FF.well)
                    Path { p in for q in 1..<4 { let v = s * CGFloat(q) / 4; p.move(to: CGPoint(x: v, y: 0)); p.addLine(to: CGPoint(x: v, y: s)); p.move(to: CGPoint(x: 0, y: v)); p.addLine(to: CGPoint(x: s, y: v)) } }
                        .stroke(FF.line, lineWidth: 0.5)
                    Path { p in p.move(to: CGPoint(x: 0, y: s)); p.addLine(to: CGPoint(x: s, y: 0)) }.stroke(FF.faint, style: StrokeStyle(lineWidth: 0.5, dash: [3]))
                    Path { p in
                        let f = ColorEngine.monotone(pts) ?? { $0 }
                        for i in 0...100 {
                            let x = Double(i) / 100, y = min(1, max(0, f(x)))
                            let pt = CGPoint(x: CGFloat(x) * s, y: s - CGFloat(y) * s)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }.stroke(color, lineWidth: 1.5)
                    ForEach(Array(pts.enumerated()), id: \.offset) { i, pt in
                        Circle().fill(color).frame(width: 9, height: 9).position(x: CGFloat(pt.x) * s, y: s - CGFloat(pt.y) * s)
                            .onTapGesture(count: 2) { remove(i) }
                    }
                }
                .frame(width: s, height: s)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let x = min(1, max(0, Double(v.location.x / s))), y = min(1, max(0, Double(1 - v.location.y / s)))
                    var p = pts
                    if dragIndex == nil {
                        if let near = p.indices.min(by: { hypot(p[$0].x - x, p[$0].y - y) < hypot(p[$1].x - x, p[$1].y - y) }), hypot(p[near].x - x, p[near].y - y) < 0.05 {
                            dragIndex = near
                        } else { p.append(CurvePoint(x: x, y: y)); p.sort { $0.x < $1.x }; dragIndex = p.firstIndex { $0.x == x && $0.y == y } }
                    }
                    guard let di = dragIndex, p.indices.contains(di) else { return }
                    let lo = di > 0 ? p[di - 1].x + 0.01 : 0, hi = di < p.count - 1 ? p[di + 1].x - 0.01 : 1
                    p[di] = CurvePoint(x: (di == 0 ? 0 : (di == p.count - 1 ? 1 : min(hi, max(lo, x)))), y: y)
                    app.updateNode { $0[keyPath: kp] = p }
                }.onEnded { _ in dragIndex = nil })
            }
            .frame(minWidth: 200, minHeight: 200)
            .padding(.vertical, 8)
            Spacer()
        }.padding(8)
    }
    func remove(_ i: Int) {
        var p = pts
        guard p.count > 2, i > 0, i < p.count - 1 else { return }
        p.remove(at: i)
        app.updateNode { $0[keyPath: kp] = p }
    }
}

struct ScopePanel: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Scopes") {
                Picker("", selection: $app.scopeKind) { ForEach(ScopeKind.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 130).controlSize(.small)
                    .onChange(of: app.scopeKind) { _, _ in app.updateScopes() }
            }
            ZStack {
                Color.black
                CGImageView(image: app.scopeImage).aspectRatio(2, contentMode: .fit)
                if app.isPlaying { Text("Scopes update when paused").font(FF.small).foregroundStyle(FF.dim).padding(4).frame(maxHeight: .infinity, alignment: .top) }
            }
        }.background(FF.panel)
    }
}
