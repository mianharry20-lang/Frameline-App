import SwiftUI
import AVFoundation

/// Viewer, a touch timeline (pinch to zoom, drag the ruler to scrub) and the edit tools.
struct EditTab: View {
    @EnvironmentObject var app: AppState
    @State private var inspector = false

    var body: some View {
        VStack(spacing: 10) {
            Viewer().padding(.horizontal, 12)
            TouchTimeline().frame(maxHeight: .infinity)
            tools
        }
        .padding(.top, 8)
        .sheet(isPresented: $inspector) { ClipInspector().environmentObject(app).presentationDetents([.medium, .large]) }
    }

    var tools: some View {
        let hasSel = !app.selectedClips.isEmpty
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tool("Split", "scissors") { app.razorAtPlayhead() }
                tool("Delete", "trash", enabled: hasSel) { app.deleteSelected(ripple: true) }
                Menu {
                    ForEach([0.25, 0.5, 0.75, 1, 1.5, 2, 4], id: \.self) { sp in
                        Button(sp == 1 ? "Normal (1×)" : "\(sp.formatted())×") { app.setSpeed(sp) }
                    }
                } label: { toolLabel("Speed", "gauge.with.dots.needle.33percent") }.disabled(!hasSel)
                Menu {
                    ForEach(TransitionKind.allCases) { k in Button(k.name) { app.applyTransition(k) } }
                } label: { toolLabel("Transition", "rectangle.2.swap") }
                tool("Clip", "slider.horizontal.3", enabled: hasSel) { inspector = true }
                tool(app.selectedClip?.enabled == false ? "Enable" : "Disable", "eye.slash", enabled: hasSel) { app.toggleEnabled() }
                tool("Marker", "bookmark") { app.addMarker() }
                tool("Unlink", "link", enabled: hasSel) { app.unlinkSelected() }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 6)
    }

    func tool(_ t: String, _ icon: String, enabled: Bool = true, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { toolLabel(t, icon) }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
    func toolLabel(_ t: String, _ icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 19))
            Text(t).font(.system(size: 10, weight: .medium))
        }
        .frame(width: 62, height: 52)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .foregroundStyle(FF.text)
    }
}

/// Timeline for fingers: one row per used video track plus the audio, clips as blocks with a frame from the shot.
struct TouchTimeline: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var thumbs = Thumbs.shared
    @State private var pps: CGFloat = 0          // points per second (0 = fit to screen on first show)
    @State private var pinchStart: CGFloat? = nil

    var body: some View {
        GeometryReader { geo in
            if let s = app.seq, !s.clips.isEmpty {
                let total = max(1, s.rate.seconds(s.duration))
                let scale = pps > 0 ? pps : max(8, (geo.size.width - 40) / CGFloat(total))
                let width = CGFloat(total) * scale + geo.size.width / 2
                let vTracks = Array(Set(s.clips.filter { $0.kind == .video }.map(\.track))).sorted().reversed()
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 4) {
                                ruler(s, scale: scale, width: width)
                                ForEach(Array(vTracks), id: \.self) { t in row(s, kind: .video, track: t, scale: scale, height: 54) }
                                row(s, kind: .audio, track: nil, scale: scale, height: 26)
                            }
                            Rectangle().fill(FF.playhead).frame(width: 2).frame(maxHeight: .infinity)
                                .offset(x: CGFloat(s.rate.seconds(app.playhead)) * scale - 1)
                                .allowsHitTesting(false)
                                .id("playhead")
                        }
                        .frame(width: width, alignment: .leading)
                        .padding(.horizontal, 12)
                    }
                    .onChange(of: app.isPlaying) { _, p in if !p { withAnimation { proxy.scrollTo("playhead", anchor: .center) } } }
                }
                .simultaneousGesture(MagnificationGesture().onChanged { m in
                    if pinchStart == nil { pinchStart = scale }
                    pps = max(2, min(400, pinchStart! * m))
                }.onEnded { _ in pinchStart = nil })
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "film").font(.system(size: 32)).foregroundStyle(FF.dim)
                    Text("Tap clips on the Media tab, or use AI Cull → “Good parts → timeline”.").font(.footnote).foregroundStyle(FF.dim).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).padding()
            }
        }
    }

    func ruler(_ s: Sequence, scale: CGFloat, width: CGFloat) -> some View {
        let step: Double = scale > 60 ? 1 : (scale > 20 ? 5 : (scale > 6 ? 10 : 30))
        return Canvas { ctx, size in
            var t = 0.0
            while CGFloat(t) * scale < size.width {
                let x = CGFloat(t) * scale
                ctx.fill(Path(CGRect(x: x, y: size.height - 8, width: 1, height: 8)), with: .color(FF.dim))
                ctx.draw(Text(String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)).font(.system(size: 9, design: .monospaced)).foregroundColor(FF.dim),
                         at: CGPoint(x: x + 3, y: 6), anchor: .topLeading)
                t += step
            }
            for m in s.markers {
                let x = CGFloat(s.rate.seconds(m.frame)) * scale
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: size.height - 10, width: 8, height: 8)), with: .color(FF.warn))
            }
        }
        .frame(width: width, height: 24)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            app.player.pause()
            app.seek(s.rate.frame(Double(max(0, g.location.x) / scale)))
        })
    }

    func row(_ s: Sequence, kind: ClipKind, track: Int?, scale: CGFloat, height: CGFloat) -> some View {
        let clips = s.clips.filter { $0.kind == kind && (track == nil || $0.track == track!) }
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.25).frame(height: height)
            ForEach(clips) { c in
                let x = CGFloat(s.rate.seconds(c.start)) * scale, w = max(3, CGFloat(s.rate.seconds(c.duration)) * scale)
                let sel = app.selectedClips.contains(c.id)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 5).fill((kind == .video ? FF.videoClip : FF.audioClip).opacity(c.enabled ? 0.85 : 0.3))
                    if kind == .video, let m = app.media(c.mediaID), w > 30 {
                        CGImageView(image: thumbs.image(m, at: c.sourceIn + 0.3)).aspectRatio(contentMode: .fill)
                            .frame(width: min(w - 2, height * 1.4), height: height - 2).clipped().opacity(0.9).padding(1)
                    }
                    if c.transitionIn != nil {
                        Image(systemName: "rectangle.2.swap").font(.system(size: 10, weight: .bold)).padding(3)
                            .background(.black.opacity(0.55), in: Circle()).offset(x: -6, y: height / 2 - 9)
                    }
                    if c.speed != 1 && w > 40 {
                        Text("\(c.speed.formatted())×").font(.system(size: 9, weight: .bold)).padding(2).background(.black.opacity(0.5)).offset(x: w - 28, y: 2)
                    }
                }
                .frame(width: w, height: height)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(sel ? Color.white : Color.black.opacity(0.4), lineWidth: sel ? 2 : 1))
                .offset(x: x)
                .onTapGesture {
                    let ids = s.linked([c.id])
                    if sel { app.selectedClips.subtract(ids) } else { app.selectedClips = ids }
                }
            }
        }
        .frame(height: height)
    }
}

/// Settings for the selected clip: speed, volume, fades, size / position, trim.
struct ClipInspector: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        NavigationStack {
            Form {
                if let s = app.seq, let v = app.selectedClip {
                    let audio = s.clips.filter { s.linked([v.id]).contains($0.id) && $0.kind == .audio }
                    Section("Trim") {
                        trimRow("Start", head: true, v)
                        trimRow("End", head: false, v)
                        Text(String(format: "Length %.2f s", s.rate.seconds(v.duration))).font(.caption).foregroundStyle(FF.dim)
                    }
                    if v.kind == .video {
                        Section("Picture") {
                            slider("Size", v.motion.scale, 10...400, "%.0f %%") { x in app.updateClip(v.id, name: "Motion") { $0.motion.scale = x } }
                            slider("Left / right", v.motion.x, -Double(s.width)...Double(s.width), "%.0f") { x in app.updateClip(v.id, name: "Motion") { $0.motion.x = x } }
                            slider("Up / down", v.motion.y, -Double(s.height)...Double(s.height), "%.0f") { x in app.updateClip(v.id, name: "Motion") { $0.motion.y = x } }
                            slider("Rotate", v.motion.rotation, -180...180, "%.0f°") { x in app.updateClip(v.id, name: "Motion") { $0.motion.rotation = x } }
                            slider("Opacity", v.motion.opacity, 0...100, "%.0f %%") { x in app.updateClip(v.id, name: "Motion") { $0.motion.opacity = x } }
                            Button("Reset size and position") { app.updateClip(v.id, name: "Motion") { $0.motion = Motion() } }
                        }
                    }
                    if let a = audio.first ?? (v.kind == .audio ? v : nil) {
                        Section("Sound") {
                            slider("Volume", a.gainDB, -40...12, "%.1f dB") { x in for c in audio.isEmpty ? [a] : audio { app.updateClip(c.id, name: "Volume", rebuild: true) { $0.gainDB = x } } }
                            slider("Fade in", s.rate.seconds(a.fadeInFrames), 0...5, "%.1f s") { x in app.updateClip(a.id, name: "Fade", rebuild: true) { $0.fadeInFrames = s.rate.frame(x) } }
                            slider("Fade out", s.rate.seconds(a.fadeOutFrames), 0...5, "%.1f s") { x in app.updateClip(a.id, name: "Fade", rebuild: true) { $0.fadeOutFrames = s.rate.frame(x) } }
                        }
                    }
                    if let t = v.transitionIn {
                        Section("Transition into this clip") {
                            Text(t.kind.name)
                            slider("Length", s.rate.seconds(t.frames), 0.1...3, "%.1f s") { x in app.updateClip(v.id, name: "Transition", rebuild: true) { $0.transitionIn?.frames = max(2, s.rate.frame(x)) } }
                            Button("Remove transition", role: .destructive) { app.removeTransition(v.id) }
                        }
                    }
                } else {
                    Text("Select a clip on the timeline first.").foregroundStyle(FF.dim)
                }
            }
            .navigationTitle("Clip").navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    func trimRow(_ label: String, head: Bool, _ c: Clip) -> some View {
        let fps = Int(app.rate.fps.rounded())
        return HStack {
            Text(label)
            Spacer()
            ForEach([-fps, -1, 1, fps], id: \.self) { d in
                Button(d == -fps ? "−1s" : d == -1 ? "−1f" : d == 1 ? "+1f" : "+1s") { app.trim(c.id, head: head, by: d) }
                    .buttonStyle(.bordered).font(.system(size: 12, weight: .semibold))
            }
        }
    }

    func slider(_ label: String, _ v: Double, _ r: ClosedRange<Double>, _ f: String, _ set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(label); Spacer(); Text(String(format: f, v)).font(.system(size: 13, design: .monospaced)).foregroundStyle(FF.dim) }
            Slider(value: Binding(get: { min(r.upperBound, max(r.lowerBound, v)) }, set: set), in: r)
        }
    }
}
