import SwiftUI
import AppKit

/// Colour page, Premiere-style: the viewer, the timeline's shots and scopes on the left, and one
/// Lumetri Color panel on the right (Basic Correction, Creative, Curves, Color Wheels). No nodes.
struct ColorPage: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 0) {
            VSplitView {
                ProgramViewer(title: "Program")
                    .frame(minHeight: 240, idealHeight: 460)
                VStack(spacing: 0) {
                    ClipStrip().frame(height: 86)
                    ScopePanel()
                }
                .frame(minHeight: 200, idealHeight: 260)
            }
            Rectangle().fill(FF.line).frame(width: 1)
            VStack(spacing: 0) {
                PanelHeader("Lumetri Color")
                ScrollView {
                    LumetriPanel(chooseLUT: { app.loadLUT() }).padding(8)
                }
            }
            .frame(width: 360)
            .background(FF.panel.opacity(0.6))
        }
        .onChange(of: app.playhead) { _, _ in if !app.isPlaying { app.updateScopes() } }
    }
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
                                    Circle().fill(c.grade.nodes.allSatisfy(\.isIdentity) ? FF.dim : FF.accent2).frame(width: 7, height: 7).padding(3)
                                }
                            }
                            Text("\(String(format: "%02d", i + 1))  \(s.rate.timecode(c.start))").font(.system(size: 9, design: .monospaced)).foregroundStyle(cur ? FF.accent : FF.dim)
                        }
                        .padding(3)
                        .background(RoundedRectangle(cornerRadius: 3).stroke(cur ? FF.accent : Color.clear, lineWidth: 2))
                        .onTapGesture { app.selectedClips = [c.id]; app.player.pause(); app.seek(c.start + min(c.duration / 2, 12)) }
                    }
                }
            }.padding(.horizontal, 6)
        }
        .background(FF.header)
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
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
