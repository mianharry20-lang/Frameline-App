import SwiftUI

/// Audio page for the phone: the track mixer (volume, mute, solo per track and the main volume) and
/// the sound of the chosen audio clip (volume and fades), with the timeline to pick clips.
struct AudioTab: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Viewer()
                if let s = app.seq {
                    mixer(s)
                    clipCard(s)
                    clipList(s)
                } else {
                    Text("Open a project to mix its sound.").foregroundStyle(FF.dim).padding(.top, 30)
                }
            }
            .padding(12)
        }
    }

    // MARK: mixer

    func mixer(_ s: Sequence) -> some View {
        Card(title: "Track Mixer") {
            ForEach(0..<s.audioTracks.count, id: \.self) { t in
                let tr = s.audioTracks[t]
                trackRow(tr.name, db: tr.volumeDB, muted: tr.muted, solo: tr.solo,
                         set: { v in app.editSeq("Volume", coalesce: true) { $0.audioTracks[t].volumeDB = v } },
                         mute: { app.editSeq("Mute") { $0.audioTracks[t].muted.toggle() } },
                         soloAction: { app.editSeq("Solo") { $0.audioTracks[t].solo.toggle() } })
            }
            Divider().overlay(FF.line)
            trackRow("Main", db: s.masterDB, muted: false, solo: false,
                     set: { v in app.editSeq("Main volume", coalesce: true) { $0.masterDB = v } }, mute: nil, soloAction: nil)
        }
    }

    func trackRow(_ name: String, db: Double, muted: Bool, solo: Bool, set: @escaping (Double) -> Void, mute: (() -> Void)?, soloAction: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(FF.text).frame(width: 40, alignment: .leading)
            VStack(spacing: 2) {
                Slider(value: Binding(get: { min(12, max(-40, db)) }, set: set), in: -40...12).tint(FF.accent)
                LevelBar(db: muted ? -60 : db)
            }
            Text(String(format: "%+.1f", db)).font(.system(size: 12, design: .monospaced)).foregroundStyle(FF.dim).frame(width: 44, alignment: .trailing)
                .onTapGesture(count: 2) { set(0) }
            if let mute { toggle("M", on: muted, color: FF.bad, mute) }
            if let soloAction { toggle("S", on: solo, color: FF.warn, soloAction) }
        }
    }

    func toggle(_ t: String, on: Bool, color: Color, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30)
                .background(on ? AnyShapeStyle(color.opacity(0.85)) : AnyShapeStyle(Color.white.opacity(0.08)), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(on ? 0.4 : 0.14)))
                .foregroundStyle(on ? Color.black : FF.text)
        }.buttonStyle(.plain)
    }

    // MARK: chosen clip

    var audioClip: Clip? {
        guard let s = app.seq, let c = app.selectedClip else { return nil }
        if c.kind == .audio { return c }
        return s.clips.first { s.linked([c.id]).contains($0.id) && $0.kind == .audio }
    }

    @ViewBuilder func clipCard(_ s: Sequence) -> some View {
        if let a = audioClip {
            Card(title: "Clip Sound · \(app.media(a.mediaID)?.name ?? a.name)") {
                LSlider("Volume", a.gainDB, -40...12, "%+.1f dB", compact: true) { x in app.updateClip(a.id, name: "Volume", rebuild: true) { $0.gainDB = x } }
                LSlider("Fade in", s.rate.seconds(a.fadeInFrames), 0...5, "%.1f s", compact: true) { x in app.updateClip(a.id, name: "Fade", rebuild: true) { $0.fadeInFrames = s.rate.frame(x) } }
                LSlider("Fade out", s.rate.seconds(a.fadeOutFrames), 0...5, "%.1f s", compact: true) { x in app.updateClip(a.id, name: "Fade", rebuild: true) { $0.fadeOutFrames = s.rate.frame(x) } }
                HStack(spacing: 8) {
                    Button { app.updateClip(a.id, name: "Mute clip", rebuild: true) { $0.gainDB = $0.gainDB <= -40 ? 0 : -40 } } label: {
                        Label(a.gainDB <= -40 ? "Unmute clip" : "Mute clip", systemImage: a.gainDB <= -40 ? "speaker.wave.2" : "speaker.slash")
                    }.buttonStyle(PillButtonStyle())
                    Button { app.updateClip(a.id, name: "Reset sound", rebuild: true) { $0.gainDB = 0; $0.fadeInFrames = 0; $0.fadeOutFrames = 0 } } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                    }.buttonStyle(PillButtonStyle())
                }
            }
        } else {
            Card(title: "Clip Sound") {
                Text("Choose a clip below (or on the Edit timeline) to change its volume and fades.").font(.footnote).foregroundStyle(FF.dim)
            }
        }
    }

    // MARK: audio clips on the timeline

    func clipList(_ s: Sequence) -> some View {
        let clips = s.clips.filter { $0.kind == .audio }.sorted { ($0.track, $0.start) < ($1.track, $1.start) }
        return Card(title: "Audio on the timeline") {
            if clips.isEmpty {
                Text("No sound on the timeline yet.").font(.footnote).foregroundStyle(FF.dim)
            }
            ForEach(clips) { c in
                let on = audioClip?.id == c.id
                Button {
                    app.selectedClips = [c.id]; app.player.pause(); app.seek(c.start)
                } label: {
                    HStack(spacing: 10) {
                        Text(s.audioTracks.indices.contains(c.track) ? s.audioTracks[c.track].name : "A\(c.track + 1)")
                            .font(.system(size: 11, weight: .bold, design: .rounded)).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(FF.audioClip.opacity(0.8), in: Capsule())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.media(c.mediaID)?.name ?? c.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(s.rate.timecode(c.start)) · \(String(format: "%.1f s", s.rate.seconds(c.duration)))\(c.gainDB != 0 ? String(format: " · %+.1f dB", c.gainDB) : "")")
                                .font(.system(size: 11, design: .monospaced)).foregroundStyle(FF.dim)
                        }
                        Spacer()
                        if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(FF.accent) }
                    }
                    .padding(8)
                    .background(on ? AnyShapeStyle(FF.accent.opacity(0.18)) : AnyShapeStyle(Color.white.opacity(0.04)), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? FF.accent.opacity(0.7) : Color.white.opacity(0.08)))
                    .foregroundStyle(FF.text)
                }.buttonStyle(.plain)
            }
        }
    }
}

/// Simple level bar for a fader value (green → amber → red near the top).
struct LevelBar: View {
    var db: Double
    var body: some View {
        GeometryReader { g in
            let f = max(0, min(1, (db + 40) / 52))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule().fill(LinearGradient(colors: [FF.mint, FF.warn, FF.bad], startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) { Rectangle().frame(width: g.size.width * f) }
            }
        }.frame(height: 4)
    }
}
