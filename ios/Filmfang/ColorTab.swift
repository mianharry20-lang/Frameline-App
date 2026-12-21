import SwiftUI
import UniformTypeIdentifiers

/// Colour page for the phone, Premiere-style: viewer, then the Lumetri Color sections
/// (Basic Correction, Creative, Curves, Color Wheels). No nodes.
struct ColorTab: View {
    @EnvironmentObject var app: AppState
    @State private var showLUT = false
    @State private var showScope = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Viewer()
                if app.colorClip != nil {
                    HStack {
                        Text("Lumetri Color").font(.system(size: 15, weight: .bold)).foregroundStyle(FF.text)
                        Spacer()
                        Button { showScope.toggle(); if showScope { app.updateScopes() } } label: {
                            Label("Scope", systemImage: "waveform.path.ecg").font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(showScope ? FF.accentGradient : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                                .foregroundStyle(showScope ? Color.white : FF.text)
                        }.buttonStyle(.plain)
                    }
                    if showScope, let img = app.scopeImage {
                        CGImageView(image: img).aspectRatio(CGFloat(img.width) / CGFloat(max(1, img.height)), contentMode: .fit)
                            .frame(maxHeight: 130).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                LumetriPanel(compact: true, chooseLUT: { showLUT = true })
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
        .onChange(of: app.playhead) { _, _ in if showScope && !app.isPlaying { app.updateScopes() } }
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
