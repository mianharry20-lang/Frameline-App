import SwiftUI
import AppKit

@MainActor
final class WaveStore: ObservableObject {
    static let shared = WaveStore()
    @Published private(set) var peaks: [String: [Float]] = [:]
    private var pending: Set<String> = []
    func get(_ m: Media) -> [Float]? {
        if let p = peaks[m.path] { return p }
        if !pending.contains(m.path) {
            pending.insert(m.path)
            Task { let p = await Waveform.peaks(m); peaks[m.path] = p }
        }
        return nil
    }
}

/// Layout of the timeline rows (video tracks on top, highest first; then audio tracks).
struct TimelineLayout {
    let videoCount: Int
    let audioCount: Int
    static let ruler: CGFloat = 26
    static let vH: CGFloat = 58
    static let aH: CGFloat = 46
    static let gap: CGFloat = 8
    func videoY(_ t: Int) -> CGFloat { Self.ruler + CGFloat(videoCount - 1 - t) * Self.vH }
    var audioTop: CGFloat { Self.ruler + CGFloat(videoCount) * Self.vH + Self.gap }
    func audioY(_ t: Int) -> CGFloat { audioTop + CGFloat(t) * Self.aH }
    var height: CGFloat { audioTop + CGFloat(audioCount) * Self.aH + 10 }
    func rect(_ c: Clip, zoom: Double) -> CGRect {
        let y = c.kind == .video ? videoY(c.track) : audioY(c.track)
        let h = (c.kind == .video ? Self.vH : Self.aH) - 4
        return CGRect(x: CGFloat(Double(c.start) * zoom), y: y + 2, width: max(2, CGFloat(Double(c.duration) * zoom)), height: h)
    }
    /// (kind, track) under a y position.
    func track(at y: CGFloat) -> (ClipKind, Int)? {
        if y >= Self.ruler && y < Self.ruler + CGFloat(videoCount) * Self.vH {
            return (.video, videoCount - 1 - Int((y - Self.ruler) / Self.vH))
        }
        if y >= audioTop && y < audioTop + CGFloat(audioCount) * Self.aH { return (.audio, Int((y - audioTop) / Self.aH)) }
        return nil
    }
}

struct TimelinePanel: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 0) {
            TimelineToolbar()
            if let s = app.seq {
                let L = TimelineLayout(videoCount: s.videoTracks.count, audioCount: s.audioTracks.count)
                HStack(spacing: 0) {
                    TrackHeaders(seq: s, layout: L).frame(width: 104)
                    TimelineCanvas(seq: s, layout: L)
                }
                .background(FF.well)
            } else {
                ZStack {
                    FF.well
                    Text("No timeline yet. Import footage, then drag a clip here.").foregroundStyle(FF.dim)
                }
                .dropDestination(for: String.self) { items, _ in
                    for i in items { if let id = UUID(uuidString: i) { app.appendToTimeline([id]) } }
                    return true
                }
            }
        }
    }
}

struct TimelineToolbar: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 2) {
            IconButton(icon: "cursorarrow", help: "Selection (A)", active: app.tool == .select) { app.tool = .select }
            IconButton(icon: "scissors", help: "Blade (B)", active: app.tool == .razor) { app.tool = .razor }
            Divider().frame(height: 16).padding(.horizontal, 4)
            IconButton(icon: "rectangle.split.2x1", help: "Split at playhead (⌘B)") { app.razorAtPlayhead() }
            IconButton(icon: "square.and.arrow.down.on.square", help: "Insert from Source (F9)") { app.editFromSource(overwrite: false) }
            IconButton(icon: "square.on.square.dashed", help: "Overwrite from Source (F10)") { app.editFromSource(overwrite: true) }
            IconButton(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Add transition at the nearest cut (⌘T)") { app.applyTransition() }
            IconButton(icon: "bookmark", help: "Add marker (M)") { app.addMarker() }
            Divider().frame(height: 16).padding(.horizontal, 4)
            IconButton(icon: "magnet", help: "Snapping (N)", active: app.snapping) { app.snapping.toggle() }
            IconButton(icon: "link", help: "Unlink video/audio of the selected clips") { app.unlinkSelected() }
            IconButton(icon: "eye.slash", help: "Disable / enable clip (D)") { app.toggleEnabled() }
            Spacer()
            if !app.warnings.isEmpty {
                Label(app.warnings[0], systemImage: "exclamationmark.triangle.fill").foregroundStyle(FF.warn).font(FF.small).lineLimit(1)
            }
            Spacer()
            Image(systemName: "minus.magnifyingglass").foregroundStyle(FF.dim)
            Slider(value: Binding(get: { log2(app.zoom) }, set: { app.zoom = pow(2, $0) }), in: -4...5).frame(width: 120).controlSize(.mini)
            Image(systemName: "plus.magnifyingglass").foregroundStyle(FF.dim)
        }
        .padding(.horizontal, 6).frame(height: 30).background(FF.header)
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}

struct TrackHeaders: View {
    @EnvironmentObject var app: AppState
    var seq: Sequence
    var layout: TimelineLayout
    var body: some View {
        VStack(spacing: 0) {
            Text(app.rate.timecode(app.playhead)).font(FF.mono).foregroundStyle(FF.accent).frame(height: TimelineLayout.ruler)
            ForEach((0..<seq.videoTracks.count).reversed(), id: \.self) { t in
                header(name: seq.videoTracks[t].name, kind: .video, t: t).frame(height: TimelineLayout.vH)
            }
            Rectangle().fill(FF.bg).frame(height: TimelineLayout.gap)
            ForEach(0..<seq.audioTracks.count, id: \.self) { t in
                header(name: seq.audioTracks[t].name, kind: .audio, t: t).frame(height: TimelineLayout.aH)
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Button("+V") { app.editSeq("Add track") { $0.videoTracks.append(Track(name: "V\($0.videoTracks.count + 1)")) } }
                Button("+A") { app.editSeq("Add track") { $0.audioTracks.append(Track(name: "A\($0.audioTracks.count + 1)")) } }
            }.buttonStyle(FFButtonStyle()).padding(4)
        }
        .background(FF.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(FF.line).frame(width: 1) }
    }
    func header(name: String, kind: ClipKind, t: Int) -> some View {
        let tr = kind == .video ? seq.videoTracks[t] : seq.audioTracks[t]
        return HStack(spacing: 2) {
            Text(name).font(.system(size: 11, weight: .semibold)).frame(width: 26)
            if kind == .video {
                IconButton(icon: tr.hidden ? "eye.slash" : "eye", help: "Show / hide track") { app.editSeq("Track") { $0.videoTracks[t].hidden.toggle() } }
            } else {
                IconButton(icon: tr.muted ? "speaker.slash.fill" : "speaker.wave.2", help: "Mute", active: tr.muted) { app.editSeq("Track") { $0.audioTracks[t].muted.toggle() } }
                IconButton(icon: "s.circle", help: "Solo", active: tr.solo) { app.editSeq("Track") { $0.audioTracks[t].solo.toggle() } }
            }
            IconButton(icon: tr.locked ? "lock.fill" : "lock.open", help: "Lock track", active: tr.locked) {
                app.editSeq("Track", rebuild: false) { s in if kind == .video { s.videoTracks[t].locked.toggle() } else { s.audioTracks[t].locked.toggle() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(kind == .video ? FF.videoClip.opacity(0.12) : FF.audioClip.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line.opacity(0.6)).frame(height: 1) }
    }
}

struct TimelineCanvas: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var thumbs = Thumbs.shared
    @ObservedObject var waves = WaveStore.shared
    var seq: Sequence
    var layout: TimelineLayout

    enum DragMode { case none, scrub, move(UUID), trimHead(UUID), trimTail(UUID) }
    @State private var mode: DragMode = .none
    @State private var dragFrames = 0
    @State private var dragTracks = 0
    @State private var hoverFrame: Int? = nil

    var zoom: Double { app.zoom }
    var width: CGFloat { CGFloat(Double(seq.duration + Int(seq.rate.fps * 30)) * zoom) }

    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in draw(&ctx, size) }
                        .frame(width: max(width, geo.size.width), height: max(layout.height, geo.size.height))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged(changed).onEnded(ended))
                .onContinuousHover { p in
                    if case .active(let pt) = p { hoverFrame = frame(at: pt.x) } else { hoverFrame = nil }
                }
                .dropDestination(for: String.self) { items, loc in drop(items, loc) }
                .contextMenu { contextMenu() }
            }
        }
    }

    // MARK: drawing

    func frame(at x: CGFloat) -> Int { max(0, Int((Double(x) / zoom).rounded())) }

    func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let r = seq.rate
        // track backgrounds
        for t in 0..<seq.videoTracks.count {
            let y = layout.videoY(t)
            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: TimelineLayout.vH)), with: .color(t % 2 == 0 ? Color.black.opacity(0.30) : Color.black.opacity(0.22)))
        }
        for t in 0..<seq.audioTracks.count {
            let y = layout.audioY(t)
            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: TimelineLayout.aH)), with: .color(t % 2 == 0 ? Color.black.opacity(0.30) : Color.black.opacity(0.22)))
        }
        ctx.fill(Path(CGRect(x: 0, y: layout.audioTop - TimelineLayout.gap, width: size.width, height: TimelineLayout.gap)), with: .color(FF.bg))
        // in/out range
        if let a = seq.inPoint, let b = seq.outPoint, b > a {
            ctx.fill(Path(CGRect(x: CGFloat(Double(a) * zoom), y: 0, width: CGFloat(Double(b - a) * zoom), height: size.height)), with: .color(FF.accent.opacity(0.07)))
        }
        // ruler
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: TimelineLayout.ruler)), with: .color(FF.header))
        let secPx = r.fps * zoom
        let stepSec: Double = [1, 2, 5, 10, 15, 30, 60, 120, 300].first { Double($0) * secPx >= 70 } ?? 600
        var s = 0.0
        while s * secPx < Double(size.width) {
            let x = CGFloat(s * secPx)
            ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: 14)); p.addLine(to: CGPoint(x: x, y: TimelineLayout.ruler)) }, with: .color(FF.faint), lineWidth: 1)
            ctx.draw(Text(r.timecode(r.frame(s))).font(.system(size: 9, design: .monospaced)).foregroundColor(FF.dim), at: CGPoint(x: x + 3, y: 7), anchor: .leading)
            for k in 1..<5 {
                let xx = CGFloat((s + stepSec * Double(k) / 5) * secPx)
                ctx.stroke(Path { p in p.move(to: CGPoint(x: xx, y: 20)); p.addLine(to: CGPoint(x: xx, y: TimelineLayout.ruler)) }, with: .color(FF.line), lineWidth: 1)
            }
            s += stepSec
        }
        // clips
        let mm = app.mediaMap
        for c in seq.clips {
            var rect = layout.rect(c, zoom: zoom)
            let sel = app.selectedClips.contains(c.id)
            if sel { rect = preview(rect, c) }
            let base = c.label == "orange" ? Color.orange : (c.kind == .video ? FF.videoClip : FF.audioClip)
            let m = mm[c.mediaID]
            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(c.enabled ? base : base.opacity(0.35)))
            if c.kind == .video, let m, rect.width > 30, let img = thumbs.image(m, at: c.sourceIn + 0.1) {
                let th = rect.height - 16
                let tw = min(rect.width - 2, th * CGFloat(img.width) / CGFloat(max(1, img.height)))
                var inner = ctx
                inner.clip(to: Path(roundedRect: rect, cornerRadius: 3))
                inner.draw(Image(decorative: img, scale: 1), in: CGRect(x: rect.minX + 1, y: rect.minY + 15, width: tw, height: th))
                if rect.width > tw * 2.4 {
                    if let img2 = thumbs.image(m, at: max(0, c.sourceOut(r) - 0.2)) {
                        inner.draw(Image(decorative: img2, scale: 1), in: CGRect(x: rect.maxX - tw - 1, y: rect.minY + 15, width: tw, height: th))
                    }
                }
            }
            if c.kind == .audio, let m, let pk = waves.get(m), !pk.isEmpty {
                var p = Path()
                let mid = rect.midY + 5, amp = (rect.height - 14) / 2
                let step: CGFloat = 2
                var x = rect.minX
                while x < rect.maxX {
                    let f = Double(x - rect.minX) / zoom
                    let srcT = c.sourceIn + r.seconds(Int(f)) * c.speed + (f - Double(Int(f))) / r.fps
                    let i = min(pk.count - 1, max(0, Int(srcT * 100)))
                    let a = CGFloat(pk[i]) * amp * CGFloat(pow(10, c.gainDB / 20))
                    p.move(to: CGPoint(x: x, y: mid - a)); p.addLine(to: CGPoint(x: x, y: mid + a))
                    x += step
                }
                ctx.stroke(p, with: .color(Color(red: 0.6, green: 0.95, blue: 0.7).opacity(0.8)), lineWidth: 1)
            }
            // title bar
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 14)), with: .color(Color.black.opacity(0.35)))
            if rect.width > 24 {
                var label = m?.name ?? "offline"
                if c.speed != 1 { label += String(format: "  %.0f%%", c.speed * 100) }
                var t = ctx
                t.clip(to: Path(rect))
                t.draw(Text(label).font(.system(size: 9, weight: .medium)).foregroundColor(.white), at: CGPoint(x: rect.minX + 4, y: rect.minY + 7), anchor: .leading)
            }
            if m.map({ !$0.isAvailable }) ?? true {
                ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(FF.bad.opacity(0.45)))
            }
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(sel ? Color.white : Color.black.opacity(0.5)), lineWidth: sel ? 2 : 1)
            // transition at the head of the clip
            if let tr = c.transitionIn {
                let w = CGFloat(Double(tr.frames) * zoom)
                let tRect = CGRect(x: rect.minX - w / 2, y: rect.minY + 14, width: w, height: rect.height - 14)
                ctx.fill(Path(roundedRect: tRect, cornerRadius: 3), with: .color(Color(white: 0.85).opacity(0.85)))
                ctx.stroke(Path { p in p.move(to: CGPoint(x: tRect.minX, y: tRect.maxY)); p.addLine(to: CGPoint(x: tRect.maxX, y: tRect.minY)) }, with: .color(.black.opacity(0.5)), lineWidth: 1)
                if w > 40, c.kind == .video {
                    ctx.draw(Text(tr.kind.name).font(.system(size: 8, weight: .semibold)).foregroundColor(.black), at: CGPoint(x: tRect.midX, y: tRect.minY + 8))
                }
            }
        }
        // markers
        for mk in seq.markers {
            let x = CGFloat(Double(mk.frame) * zoom)
            ctx.fill(Path { p in p.move(to: CGPoint(x: x - 5, y: 2)); p.addLine(to: CGPoint(x: x + 5, y: 2)); p.addLine(to: CGPoint(x: x, y: 12)); p.closeSubpath() }, with: .color(FF.warn))
        }
        // blade guide
        if app.tool == .razor, let h = hoverFrame {
            let x = CGFloat(Double(h) * zoom)
            ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: TimelineLayout.ruler)); p.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(FF.warn), lineWidth: 1)
        }
        // playhead
        let px = CGFloat(Double(app.playhead) * zoom)
        ctx.stroke(Path { p in p.move(to: CGPoint(x: px, y: 0)); p.addLine(to: CGPoint(x: px, y: size.height)) }, with: .color(FF.playhead), lineWidth: 1.5)
        ctx.fill(Path { p in p.move(to: CGPoint(x: px - 6, y: 0)); p.addLine(to: CGPoint(x: px + 6, y: 0)); p.addLine(to: CGPoint(x: px, y: 9)); p.closeSubpath() }, with: .color(FF.playhead))
    }

    /// Where a selected clip is drawn while it is being dragged/trimmed.
    func preview(_ rect: CGRect, _ c: Clip) -> CGRect {
        var r = rect
        let dx = CGFloat(Double(dragFrames) * zoom)
        switch mode {
        case .move:
            r.origin.x += dx
            if dragTracks != 0 {
                let moved = c.kind == .video ? min(seq.videoTracks.count - 1, max(0, c.track + dragTracks)) : c.track
                if c.kind == .video { r.origin.y = layout.videoY(moved) + 2 }
            }
        case .trimHead(let id) where id == c.id || seq.linked([id]).contains(c.id):
            r.origin.x += dx; r.size.width = max(2, r.size.width - dx)
        case .trimTail(let id) where id == c.id || seq.linked([id]).contains(c.id):
            r.size.width = max(2, r.size.width + dx)
        default: break
        }
        return r
    }

    // MARK: interaction

    func hit(_ p: CGPoint) -> Clip? {
        seq.clips.reversed().first { layout.rect($0, zoom: zoom).contains(p) }
    }

    func changed(_ g: DragGesture.Value) {
        if case .none = mode {
            let p = g.startLocation
            if p.y < TimelineLayout.ruler { mode = .scrub }
            else if let c = hit(p) {
                if app.tool == .razor {
                    app.razor(clip: c.id, at: frame(at: p.x)); mode = .scrub; return
                }
                let rect = layout.rect(c, zoom: zoom)
                let shift = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command)
                if shift { if app.selectedClips.contains(c.id) { app.selectedClips.remove(c.id) } else { app.selectedClips.insert(c.id) } }
                else if !app.selectedClips.contains(c.id) {
                    app.selectedClips = NSEvent.modifierFlags.contains(.option) ? [c.id] : (seq.linked([c.id]))
                }
                if p.x - rect.minX < 7 { mode = .trimHead(c.id) }
                else if rect.maxX - p.x < 7 { mode = .trimTail(c.id) }
                else { mode = .move(c.id) }
                if let m = app.media(c.mediaID) { app.sourceMediaID = m.id }
            } else {
                app.selectedClips = []
                mode = .scrub
            }
        }
        switch mode {
        case .scrub:
            app.player.pause()
            var f = frame(at: g.location.x)
            if app.snapping { f = seq.snap(f, threshold: Int(8 / zoom) + 1) }
            app.seek(f)
        case .move(let id):
            var d = Int((Double(g.translation.width) / zoom).rounded())
            if app.snapping, let c = seq.clips.first(where: { $0.id == id }) {
                let thr = Int(8 / zoom) + 1
                let moving = seq.linked(app.selectedClips)
                let s1 = seq.snap(c.start + d, threshold: thr, extra: [app.playhead], excluding: moving) - c.start
                let s2 = seq.snap(c.end + d, threshold: thr, extra: [app.playhead], excluding: moving) - c.end
                d = abs(s1 - d) <= abs(s2 - d) ? s1 : s2
            }
            dragFrames = d
            if let c = seq.clips.first(where: { $0.id == id }), c.kind == .video {
                dragTracks = -Int((g.translation.height / TimelineLayout.vH).rounded())
            }
        case .trimHead(let id), .trimTail(let id):
            var d = Int((Double(g.translation.width) / zoom).rounded())
            if app.snapping, let c = seq.clips.first(where: { $0.id == id }) {
                let edge: Int
                if case .trimHead = mode { edge = c.start } else { edge = c.end }
                d = seq.snap(edge + d, threshold: Int(8 / zoom) + 1, extra: [app.playhead], excluding: seq.linked([id])) - edge
            }
            dragFrames = d
        case .none: break
        }
    }

    func ended(_ g: DragGesture.Value) {
        switch mode {
        case .move(let id):
            if dragFrames != 0 || dragTracks != 0 {
                let kind = seq.clips.first { $0.id == id }?.kind
                app.moveSelected(by: dragFrames, tracks: dragTracks, kind: kind)
            }
        case .trimHead(let id): if dragFrames != 0 { app.trim(id, head: true, by: dragFrames) }
        case .trimTail(let id): if dragFrames != 0 { app.trim(id, head: false, by: dragFrames) }
        default: break
        }
        mode = .none; dragFrames = 0; dragTracks = 0
    }

    func drop(_ items: [String], _ loc: CGPoint) -> Bool {
        let f = frame(at: loc.x)
        let target = layout.track(at: loc.y)
        for item in items {
            if item.hasPrefix("transition:"), let k = TransitionKind(rawValue: String(item.dropFirst(11))) {
                app.addTransition(k, near: f, track: target?.0 == .video ? target!.1 : 0)
            } else if item.hasPrefix("look:"), let i = Int(item.dropFirst(5)), let c = hit(loc) {
                app.selectedClips = [c.id]; app.applyLook(i)
            } else if let id = UUID(uuidString: item) {
                let vt = target?.0 == .video ? target!.1 : 0
                let snapped = app.snapping ? seq.snap(f, threshold: Int(10 / zoom) + 1, extra: [app.playhead]) : f
                app.dropMedia(id, at: snapped, vTrack: vt, insert: NSEvent.modifierFlags.contains(.command))
            }
        }
        return true
    }

    @ViewBuilder func contextMenu() -> some View {
        if !app.selectedClips.isEmpty {
            Button("Split at playhead  ⌘B") { app.razorAtPlayhead() }
            Button("Ripple delete  ⌫") { app.deleteSelected(ripple: true) }
            Button("Delete (leave gap)  ⇧⌫") { app.deleteSelected(ripple: false) }
            Button("Enable / disable  D") { app.toggleEnabled() }
            Menu("Speed") {
                ForEach([0.25, 0.5, 0.75, 1, 1.5, 2, 4], id: \.self) { s in Button(String(format: "%.0f%%", s * 100)) { app.setSpeed(s) } }
            }
            Button("Unlink") { app.unlinkSelected() }
            if let c = app.selectedClip, c.transitionIn != nil { Button("Remove transition") { app.removeTransition(c.id) } }
            Button("Grade this clip") { app.page = .color }
        } else {
            Button("Close gap at playhead") { app.editSeq("Close gap") { $0.closeGap(at: app.playhead) } }
            Button("Add marker  M") { app.addMarker() }
        }
    }
}
