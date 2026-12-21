import SwiftUI
import UniformTypeIdentifiers

/// Colour page for the phone: viewer, nodes, looks, three wheels and the main sliders.
struct ColorTab: View {
    @EnvironmentObject var app: AppState
    @State private var showLUT = false
    @State private var showScope = false

    var clip: Clip? { app.colorClip }
    var node: GradeNode? {
        guard let c = clip else { return nil }
        return c.grade.nodes.first { $0.id == app.selectedNode } ?? c.grade.nodes.first
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Viewer()
                if showScope, let img = app.scopeImage {
                    CGImageView(image: img).aspectRatio(CGFloat(img.width) / CGFloat(max(1, img.height)), contentMode: .fit)
                        .frame(maxHeight: 130).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if let c = clip {
                    inputCard(c)
                    nodesCard(c)
                    looksCard
                    if let n = node, n.kind == .correct { wheelsCard(n); slidersCard(n) }
                    else if let n = node { lutCard(n) }
                    actionsCard
                } else {
                    Text("Put a clip on the timeline to grade it.").foregroundStyle(FF.dim).padding(.top, 30)
                }
            }
            .padding(12)
        }
        .fileImporter(isPresented: $showLUT, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            app.addLUT(from: u)
        }
        .onAppear { if app.selectedClip == nil, let c = app.clipAtPlayhead { app.selectedClips = [c.id] } }
    }

    func inputCard(_ c: Clip) -> some View {
        let m = app.media(c.mediaID)
        return Card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m?.name ?? "Clip").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(m?.input.label ?? "") · \(m?.bitDepth ?? 8)-bit").font(.caption).foregroundStyle(FF.dim).lineLimit(1)
                }
                Spacer()
                Toggle("Scope", isOn: $showScope).labelsHidden().onChange(of: showScope) { _, _ in app.updateScopes() }
                Image(systemName: "waveform.path.ecg").foregroundStyle(FF.dim)
            }
            if m?.input.isLog == true {
                Toggle("Show log as normal (Rec.709)", isOn: Binding(get: { c.grade.convertLog }, set: { v in app.updateGrade { $0.convertLog = v } }))
            }
            Row(label: "Exposure", value: c.grade.exposure, range: -3...3, format: "%+.2f st") { v in app.updateGrade { $0.exposure = v } }
            Toggle("Bypass grade (compare)", isOn: Binding(get: { c.grade.bypass }, set: { v in app.updateGrade { $0.bypass = v } }))
        }
    }

    func nodesCard(_ c: Clip) -> some View {
        Card(title: "Nodes") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(c.grade.nodes) { n in
                        let on = n.id == (node?.id)
                        Button { app.selectedNode = n.id } label: {
                            HStack(spacing: 4) {
                                Image(systemName: n.kind == .lut ? "cube" : "circle.hexagongrid")
                                Text(n.name).lineLimit(1)
                            }
                            .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 7)
                            .background((on ? FF.tint(.color) : Color.white).opacity(on ? 0.35 : 0.08), in: Capsule())
                            .overlay(Capsule().stroke(on ? FF.tint(.color) : Color.white.opacity(0.15), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { app.updateGrade { g in if let i = g.nodes.firstIndex(where: { $0.id == n.id }) { g.nodes[i].enabled.toggle() } } } label: { Label(n.enabled ? "Turn off" : "Turn on", systemImage: "power") }
                            Button(role: .destructive) { app.deleteNode(n.id) } label: { Label("Delete node", systemImage: "trash") }
                        }
                    }
                    Button { app.addNode() } label: { Image(systemName: "plus").padding(8).background(Color.white.opacity(0.08), in: Circle()) }.buttonStyle(.plain)
                    Button { showLUT = true } label: { Label("LUT", systemImage: "cube").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 7).background(Color.white.opacity(0.08), in: Capsule()) }.buttonStyle(.plain)
                }
            }
        }
    }

    var looksCard: some View {
        Card(title: "Looks") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(Looks.all.enumerated()), id: \.offset) { i, l in
                        Button(l.0) { app.applyLook(i) }
                            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(0.08), in: Capsule()).buttonStyle(.plain)
                    }
                }
            }
        }
    }

    func wheelsCard(_ n: GradeNode) -> some View {
        Card(title: "Wheels") {
            GeometryReader { g in
                let size = max(78, min(124, (g.size.width - 16) / 3))
                HStack(alignment: .top, spacing: 8) {
                    ColorWheel(title: "Lift", wheel: wheel(\.lift), size: size)
                    ColorWheel(title: "Gamma", wheel: wheel(\.gamma), size: size)
                    ColorWheel(title: "Gain", wheel: wheel(\.gain), size: size)
                }.frame(maxWidth: .infinity)
            }
            .frame(height: 200)
        }
    }

    func slidersCard(_ n: GradeNode) -> some View {
        Card(title: "Adjust") {
            Row(label: "Contrast", value: n.contrast, range: 0...2, format: "%.2f", reset: 1) { v in app.updateNode { $0.contrast = v } }
            Row(label: "Saturation", value: n.saturation, range: 0...2, format: "%.2f", reset: 1) { v in app.updateNode { $0.saturation = v } }
            Row(label: "Warmth", value: n.temp, range: -100...100, format: "%+.0f") { v in app.updateNode { $0.temp = v } }
            Row(label: "Tint", value: n.tint, range: -100...100, format: "%+.0f") { v in app.updateNode { $0.tint = v } }
            Row(label: "Shadows", value: n.shadows, range: -100...100, format: "%+.0f") { v in app.updateNode { $0.shadows = v } }
            Row(label: "Highlights", value: n.highlights, range: -100...100, format: "%+.0f") { v in app.updateNode { $0.highlights = v } }
            Row(label: "Hue", value: n.hue, range: -180...180, format: "%+.0f°") { v in app.updateNode { $0.hue = v } }
            Row(label: "Pivot", value: n.pivot, range: 0...1, format: "%.2f", reset: 0.435) { v in app.updateNode { $0.pivot = v } }
            Button("Reset this node") { app.updateNode { n in let keep = (n.id, n.name); n = GradeNode(); n.id = keep.0; n.name = keep.1 } }.font(.footnote)
        }
    }

    func lutCard(_ n: GradeNode) -> some View {
        Card(title: "LUT: \(n.name)") {
            if n.lutPath == nil { Button("Choose .cube file") { showLUT = true } }
            Row(label: "Mix", value: n.lutMix, range: 0...1, format: "%.0f%%", scale: 100, reset: 1) { v in app.updateNode { $0.lutMix = v } }
        }
    }

    var actionsCard: some View {
        Card {
            HStack(spacing: 8) {
                Button { app.copyGrade() } label: { Label("Copy", systemImage: "doc.on.doc") }.buttonStyle(PillButtonStyle())
                Button { app.pasteGrade() } label: { Label("Paste", systemImage: "doc.on.clipboard") }.buttonStyle(PillButtonStyle())
            }
            HStack(spacing: 8) {
                Button { app.copyGrade(); app.pasteGrade(toAll: true) } label: { Label("To all clips", systemImage: "square.stack.3d.up") }.buttonStyle(PillButtonStyle())
                Button(role: .destructive) { app.resetGrade() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }.buttonStyle(PillButtonStyle())
            }
        }
    }

    func wheel(_ k: WritableKeyPath<GradeNode, Wheel>) -> Binding<Wheel> {
        Binding(get: { node?[keyPath: k] ?? Wheel() }, set: { w in app.updateNode { $0[keyPath: k] = w } })
    }
}

/// Label, value and a full-width slider; double-tap the value to reset.
struct Row: View {
    var label: String
    var value: Double
    var range: ClosedRange<Double>
    var format: String
    var scale: Double = 1
    var reset: Double = 0
    var set: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(label).font(.system(size: 13))
                Spacer()
                Text(String(format: format, value * scale)).font(.system(size: 12, design: .monospaced)).foregroundStyle(FF.dim)
                    .onTapGesture(count: 2) { set(reset) }
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: set), in: range)
        }
    }
}
