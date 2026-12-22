import SwiftUI

/// Colour panel in the style of Premiere Pro's Lumetri Color: one column of folding sections
/// (Basic Correction, Creative, Curves, Color Wheels) instead of a node graph. Shared by the Mac and the phone.
struct LumetriPanel: View {
    @EnvironmentObject var app: AppState
    var compact = false                       // phone layout
    var chooseLUT: () -> Void = {}            // opens a .cube file picker
    @AppStorage("L.basic") private var basicOpen = true
    @AppStorage("L.creative") private var creativeOpen = true
    @AppStorage("L.curves") private var curvesOpen = false
    @AppStorage("L.wheels") private var wheelsOpen = false

    var body: some View {
        if let c = app.colorClip {
            VStack(spacing: compact ? 10 : 8) {
                clipHeader(c)
                LSection(title: "Basic Correction", open: $basicOpen, compact: compact, reset: { resetBasic() }) { basic(c) }
                LSection(title: "Creative", open: $creativeOpen, compact: compact, reset: { app.setLook(nil); app.removeLUT() }) { creative }
                LSection(title: "Curves", open: $curvesOpen, compact: compact, reset: { app.updateMain { $0.curveMaster = []; $0.curveR = []; $0.curveG = []; $0.curveB = [] } }) {
                    CurvesEditor(compact: compact)
                }
                LSection(title: "Color Wheels", open: $wheelsOpen, compact: compact, reset: { app.updateMain { $0.lift = Wheel(); $0.gamma = Wheel(); $0.gain = Wheel() } }) { wheels }
                footer(c)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "circle.lefthalf.filled").font(.system(size: 26)).foregroundStyle(FF.faint)
                Text("Put the playhead over a clip to colour it.").font(compact ? .footnote : FF.font).foregroundStyle(FF.dim)
            }.frame(maxWidth: .infinity).padding(.vertical, 30)
        }
    }

    // MARK: header

    func clipHeader(_ c: Clip) -> some View {
        let m = app.media(c.mediaID)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(m?.name ?? "Clip").font(.system(size: compact ? 13 : 12, weight: .semibold)).foregroundStyle(FF.text).lineLimit(1)
                Text("\(m?.input.label ?? "") · \(m?.bitDepth ?? 8)-bit").font(.system(size: compact ? 11 : 10)).foregroundStyle(FF.dim).lineLimit(1)
            }
            Spacer()
            Button { app.updateGrade { $0.bypass.toggle() } } label: {
                Label(c.grade.bypass ? "Off" : "On", systemImage: c.grade.bypass ? "eye.slash" : "eye")
                    .font(.system(size: compact ? 12 : 11, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(c.grade.bypass ? AnyShapeStyle(Color.white.opacity(0.08)) : FF.accentGradient, in: Capsule())
                    .foregroundStyle(Color.white)
            }
            .buttonStyle(.plain)
            .help("Show the clip with or without colour (compare)")
        }
        .padding(.horizontal, compact ? 2 : 4)
    }

    // MARK: Basic Correction

    @ViewBuilder func basic(_ c: Clip) -> some View {
        let n = app.mainNode
        let m = app.media(c.mediaID)
        Picker("Input", selection: Binding(get: { c.grade.inputOverride }, set: { v in app.updateGrade { $0.inputOverride = v } })) {
            Text("Auto (\(m?.input.short ?? "-"))").tag(ColorInput?.none)
            ForEach(ColorInput.allCases) { Text($0.label).tag(ColorInput?.some($0)) }
        }
        .font(.system(size: compact ? 13 : 11))
        if let m, m.input.isLog, let ev = m.autoEV, ev != 0 {
            Toggle(String(format: "Auto exposure %+.1f (camera shot it bright)", ev), isOn: Binding(get: { m.useAutoEV ?? true }, set: { app.setAutoExposure($0) }))
                .font(.system(size: compact ? 13 : 11)).tint(FF.accent)
                .help("Log and HLG footage is often exposed brighter on purpose. Filmfang brings it back to normal; your Exposure slider works on top.")
        }
        if (c.grade.inputOverride ?? m?.input)?.isLog == true {
            Toggle("Log → normal (Rec.709)", isOn: Binding(get: { c.grade.convertLog }, set: { v in app.updateGrade { $0.convertLog = v } }))
                .font(.system(size: compact ? 13 : 11)).tint(FF.accent)
        }
        LGroup("White Balance", compact)
        LSlider("Temperature", n.temp, -100...100, "%+.0f", compact: compact, track: .temp) { v in app.updateMain { $0.temp = v } }
        LSlider("Tint", n.tint, -100...100, "%+.0f", compact: compact, track: .tint) { v in app.updateMain { $0.tint = v } }
        LGroup("Tone", compact)
        LSlider("Exposure", c.grade.exposure, -3...3, "%+.1f", compact: compact) { v in app.updateGrade { $0.exposure = v } }
        LSlider("Contrast", (n.contrast - 1) * 100, -100...100, "%+.0f", compact: compact) { v in app.updateMain { $0.contrast = 1 + v / 100 } }
        LSlider("Highlights", n.highlights, -100...100, "%+.0f", compact: compact) { v in app.updateMain { $0.highlights = v } }
        LSlider("Shadows", n.shadows, -100...100, "%+.0f", compact: compact) { v in app.updateMain { $0.shadows = v } }
        LSlider("Whites", n.gain.master / 0.3 * 100, -100...100, "%+.0f", compact: compact) { v in app.updateMain { $0.gain.master = v / 100 * 0.3 } }
        LSlider("Blacks", n.lift.master / 0.15 * 100, -100...100, "%+.0f", compact: compact) { v in app.updateMain { $0.lift.master = v / 100 * 0.15 } }
        LSlider("Saturation", n.saturation * 100, 0...200, "%.0f", reset: 100, compact: compact, track: .saturation) { v in app.updateMain { $0.saturation = v / 100 } }
    }
    func resetBasic() {
        app.updateGrade { $0.exposure = 0 }
        app.updateMain { n in n.temp = 0; n.tint = 0; n.contrast = 1; n.highlights = 0; n.shadows = 0; n.gain.master = 0; n.lift.master = 0; n.saturation = 1 }
    }

    // MARK: Creative

    @ViewBuilder var creative: some View {
        let look = app.lookNode
        LGroup("Look", compact)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("None", on: look == nil) { app.setLook(nil) }
                ForEach(Array(Looks.all.enumerated()), id: \.offset) { i, l in
                    chip(l.0, on: look?.name == l.0) { app.setLook(i) }
                }
            }.padding(.vertical, 1)
        }
        LGroup("LUT", compact)
        HStack(spacing: 6) {
            Menu {
                Button("Browse for a .cube file…", action: chooseLUT)
                let saved = app.savedLUTs
                if !saved.isEmpty {
                    Section("Used before") {
                        ForEach(saved, id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { app.addLUT(from: u) } }
                    }
                }
                if app.lutNode != nil { Divider(); Button("No LUT", role: .destructive) { app.removeLUT() } }
            } label: {
                HStack {
                    Image(systemName: "cube")
                    Text(app.lutNode?.name ?? "None").lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                }
                .font(.system(size: compact ? 13 : 11))
                .padding(.horizontal, 10).padding(.vertical, compact ? 8 : 5)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
                .foregroundStyle(FF.text)
            }
            #if os(macOS)
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            #endif
        }
        if let lut = app.lutNode {
            LSlider("Intensity", lut.lutMix * 100, 0...100, "%.0f", reset: 100, compact: compact) { v in app.updateLUT { $0.lutMix = v / 100 } }
            Text("Camera LUTs (e.g. S-Log3 → 709) expect log: switch off “Log → normal” above when you use one.")
                .font(.system(size: compact ? 11 : 10)).foregroundStyle(FF.dim).fixedSize(horizontal: false, vertical: true)
        }
        LGroup("Adjustments", compact)
        LSlider("Hue", app.mainNode.hue, -180...180, "%+.0f°", compact: compact, track: .hue) { v in app.updateMain { $0.hue = v } }
        ForEach(app.extraNodes) { n in
            HStack(spacing: 6) {
                Image(systemName: n.name == "Claude" ? "sparkles" : "slider.horizontal.3").foregroundStyle(FF.accent)
                Text(n.name == "Claude" ? "Claude's colour" : "Extra correction “\(n.name)”").font(.system(size: compact ? 12 : 11)).foregroundStyle(FF.text)
                Spacer()
                Toggle("", isOn: Binding(get: { n.enabled }, set: { v in app.updateGrade { g in if let i = g.nodes.firstIndex(where: { $0.id == n.id }) { g.nodes[i].enabled = v } } }))
                    .labelsHidden().toggleStyle(.switch).tint(FF.accent).controlSize(.mini)
                Button { app.removeNode(n.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(FF.dim)
            }
        }
    }

    func chip(_ t: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.system(size: compact ? 12 : 11, weight: on ? .semibold : .medium)).lineLimit(1)
                .padding(.horizontal, 11).padding(.vertical, compact ? 7 : 5)
                .background(on ? FF.accentGradient : AnyShapeStyle(Color.white.opacity(0.07)), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(on ? 0.35 : 0.12)))
                .foregroundStyle(on ? Color.white : FF.text)
        }.buttonStyle(.plain)
    }

    // MARK: Color Wheels

    var wheels: some View {
        GeometryReader { g in
            let size = max(76, min(compact ? 124 : 104, (g.size.width - 16) / 3))
            HStack(alignment: .top, spacing: 8) {
                ColorWheel(title: "Shadows", wheel: wheel(\.lift), size: size)
                ColorWheel(title: "Midtones", wheel: wheel(\.gamma), size: size)
                ColorWheel(title: "Highlights", wheel: wheel(\.gain), size: size)
            }.frame(maxWidth: .infinity)
        }
        .frame(height: compact ? 200 : 182)
    }
    func wheel(_ k: WritableKeyPath<GradeNode, Wheel>) -> Binding<Wheel> {
        Binding(get: { app.mainNode[keyPath: k] }, set: { w in app.updateMain { $0[keyPath: k] = w } })
    }

    // MARK: footer

    func footer(_ c: Clip) -> some View {
        HStack(spacing: 6) {
            fbutton("Copy", "doc.on.doc") { app.copyGrade() }
            fbutton("Paste", "doc.on.clipboard") { app.pasteGrade() }.disabled(app.project.savedGrade == nil)
            fbutton("To all", "square.stack.3d.up") { app.copyGrade(); app.pasteGrade(toAll: true) }
            fbutton("Reset", "arrow.counterclockwise") { app.resetGrade() }
        }
    }
    func fbutton(_ t: String, _ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 2) { Image(systemName: icon).font(.system(size: compact ? 15 : 12)); Text(t).font(.system(size: compact ? 10 : 9.5, weight: .medium)) }
                .frame(maxWidth: .infinity).padding(.vertical, compact ? 8 : 5)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.12)))
                .foregroundStyle(FF.text)
        }.buttonStyle(.plain)
    }
}

/// A folding section with a title bar, like Lumetri's.
struct LSection<Content: View>: View {
    var title: String
    @Binding var open: Bool
    var compact: Bool
    var reset: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(FF.dim)
                Text(title).font(.system(size: compact ? 14 : 12, weight: .semibold)).foregroundStyle(FF.text)
                Spacer()
                if let reset, open {
                    Button(action: reset) { Image(systemName: "arrow.counterclockwise").font(.system(size: compact ? 12 : 10)) }
                        .buttonStyle(.plain).foregroundStyle(FF.dim).help("Reset \(title)")
                }
            }
            .padding(.horizontal, 12).frame(height: compact ? 44 : 32)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }
            if open {
                VStack(alignment: .leading, spacing: compact ? 8 : 6) { content() }
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: compact ? 16 : 12, style: .continuous).fill(FF.panel))
        .background(RoundedRectangle(cornerRadius: compact ? 16 : 12, style: .continuous).fill(FF.safeUI ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.ultraThinMaterial)))
        .overlay(RoundedRectangle(cornerRadius: compact ? 16 : 12, style: .continuous).stroke(FF.glassEdge, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: compact ? 16 : 12, style: .continuous))
    }
}

/// Small group label inside a section ("White Balance", "Tone"…).
struct LGroup: View {
    var text: String
    var compact: Bool
    init(_ text: String, _ compact: Bool) { self.text = text; self.compact = compact }
    var body: some View {
        Text(text.uppercased()).font(.system(size: compact ? 10.5 : 9.5, weight: .bold)).tracking(0.6).foregroundStyle(FF.faint).padding(.top, 4)
    }
}

enum LTrack { case plain, temp, tint, saturation, hue }

/// Lumetri-style slider: name on the left, value on the right, slider below; double-click/tap the value to reset.
/// White balance, saturation and hue get a coloured track so you can see which way is which.
struct LSlider: View {
    var label: String
    var value: Double
    var range: ClosedRange<Double>
    var format: String
    var reset: Double = 0
    var compact = false
    var track: LTrack = .plain
    var set: (Double) -> Void
    init(_ label: String, _ value: Double, _ range: ClosedRange<Double>, _ format: String, reset: Double = 0, compact: Bool = false, track: LTrack = .plain, set: @escaping (Double) -> Void) {
        self.label = label; self.value = value; self.range = range; self.format = format; self.reset = reset; self.compact = compact; self.track = track; self.set = set
    }
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 0) {
            HStack {
                Text(label).font(.system(size: compact ? 13 : 11)).foregroundStyle(FF.text)
                Spacer()
                Text(String(format: format, value)).font(.system(size: compact ? 12 : 10.5, design: .monospaced))
                    .foregroundStyle(abs(value - reset) > 0.001 ? FF.accent2 : FF.dim)
                    .onTapGesture(count: 2) { set(reset) }
                    .help("Double-click to reset")
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: set), in: range)
                .tint(FF.accent)
                .controlSize(compact ? .regular : .small)
                .background(alignment: .bottom) { trackBar.frame(height: 3).offset(y: compact ? 2 : 1) }
        }
    }
    @ViewBuilder var trackBar: some View {
        switch track {
        case .plain: EmptyView()
        case .temp: gradient([Color(red: 0.35, green: 0.55, blue: 1), Color(white: 0.85), Color(red: 1, green: 0.75, blue: 0.3)])
        case .tint: gradient([Color(red: 0.35, green: 0.85, blue: 0.4), Color(white: 0.85), Color(red: 0.9, green: 0.4, blue: 0.85)])
        case .saturation: gradient([Color(white: 0.5), Color(red: 1, green: 0.35, blue: 0.35)])
        case .hue: gradient((0...6).map { Color(hue: Double($0) / 6, saturation: 0.8, brightness: 0.95) })
        }
    }
    func gradient(_ c: [Color]) -> some View {
        Capsule().fill(FF.safeUI ? AnyShapeStyle(c[c.count / 2]) : AnyShapeStyle(LinearGradient(colors: c, startPoint: .leading, endPoint: .trailing))).opacity(0.55).padding(.horizontal, 2)
    }
}

/// Custom curves on the Basic correction: Y (master), R, G, B. Tap/click to add a point, drag to move,
/// double-tap a point to remove it.
struct CurvesEditor: View {
    @EnvironmentObject var app: AppState
    var compact = false
    @State private var ch = 0
    @State private var dragIndex: Int? = nil
    var kp: WritableKeyPath<GradeNode, [CurvePoint]> { [\GradeNode.curveMaster, \.curveR, \.curveG, \.curveB][ch] }
    var color: Color { [Color.white, Color(red: 1, green: 0.4, blue: 0.4), Color(red: 0.4, green: 1, blue: 0.45), Color(red: 0.45, green: 0.6, blue: 1)][ch] }
    var pts: [CurvePoint] { let p = app.mainNode[keyPath: kp]; return p.count < 2 ? [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)] : p.sorted { $0.x < $1.x } }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(0..<4) { i in
                    Button { ch = i } label: {
                        Circle().fill(i == 0 ? Color.white : [Color.clear, Color(red: 1, green: 0.4, blue: 0.4), Color(red: 0.4, green: 1, blue: 0.45), Color(red: 0.45, green: 0.6, blue: 1)][i])
                            .frame(width: compact ? 22 : 16, height: compact ? 22 : 16)
                            .overlay(Circle().stroke(ch == i ? FF.accent : Color.white.opacity(0.2), lineWidth: ch == i ? 2.5 : 1).padding(-3))
                    }.buttonStyle(.plain).padding(4)
                }
                Spacer()
                Button("Reset curve") { app.updateMain { $0[keyPath: kp] = [] } }.buttonStyle(.plain).font(.system(size: compact ? 12 : 10.5)).foregroundStyle(FF.dim)
            }
            GeometryReader { g in
                let s = min(g.size.width, g.size.height)
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(FF.well)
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
                        Circle().fill(color).frame(width: compact ? 13 : 9, height: compact ? 13 : 9).position(x: CGFloat(pt.x) * s, y: s - CGFloat(pt.y) * s)
                            .onTapGesture(count: 2) { remove(i) }
                    }
                }
                .frame(width: s, height: s)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let x = min(1, max(0, Double(v.location.x / s))), y = min(1, max(0, Double(1 - v.location.y / s)))
                    var p = pts
                    if dragIndex == nil {
                        if let near = p.indices.min(by: { hypot(p[$0].x - x, p[$0].y - y) < hypot(p[$1].x - x, p[$1].y - y) }), hypot(p[near].x - x, p[near].y - y) < (compact ? 0.08 : 0.05) {
                            dragIndex = near
                        } else { p.append(CurvePoint(x: x, y: y)); p.sort { $0.x < $1.x }; dragIndex = p.firstIndex { $0.x == x && $0.y == y } }
                    }
                    guard let di = dragIndex, p.indices.contains(di) else { return }
                    let lo = di > 0 ? p[di - 1].x + 0.01 : 0, hi = di < p.count - 1 ? p[di + 1].x - 0.01 : 1
                    p[di] = CurvePoint(x: (di == 0 ? 0 : (di == p.count - 1 ? 1 : min(hi, max(lo, x)))), y: y)
                    app.updateMain { $0[keyPath: kp] = p }
                }.onEnded { _ in dragIndex = nil })
                .frame(maxWidth: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: compact ? .infinity : 300)
        }
    }
    func remove(_ i: Int) {
        var p = pts
        guard p.count > 2, i > 0, i < p.count - 1 else { return }
        p.remove(at: i)
        app.updateMain { $0[keyPath: kp] = p }
    }
}
