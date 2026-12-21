import SwiftUI
import AVFoundation

/// AI Cull on the phone: one card per clip with its keep / drop strip; tap a part to change the decision.
struct CullTab: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var thumbs = Thumbs.shared
    @State private var preview: Media? = nil
    @State private var showSettings = false

    var clips: [Media] { app.project.media.filter(\.hasVideo) }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                summary
                ForEach(clips) { m in clipCard(m) }
                if clips.isEmpty {
                    Text("Add videos on the Media tab first.").foregroundStyle(FF.dim).padding(.top, 40)
                }
            }
            .padding(12)
        }
        .sheet(item: $preview) { m in CullPreview(media: m).environmentObject(app).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showSettings) { CullSettingsSheet().environmentObject(app).presentationDetents([.medium, .large]) }
    }

    var summary: some View {
        let analysed = clips.filter { $0.cull != nil }
        let keep = analysed.reduce(0) { $0 + ($1.cull?.keepSeconds ?? 0) }
        let total = analysed.reduce(0) { $0 + $1.duration }
        return Card {
            HStack(spacing: 8) {
                Button { app.analyze(clips.map(\.id)) } label: {
                    Label(app.cullRunning.isEmpty ? "Analyse all" : "Analysing \(app.cullRunning.count)…", systemImage: "wand.and.stars")
                }
                .buttonStyle(PillButtonStyle(prominent: true, color: FF.tint(.cut))).disabled(clips.isEmpty || !app.cullRunning.isEmpty)
                Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 18)) }
                    .buttonStyle(PillButtonStyle()).frame(width: 60)
            }
            if !analysed.isEmpty {
                Text(String(format: "%d analysed · keeping %.0f s of %.0f s (%.0f%%)", analysed.count, keep, total, total > 0 ? keep / total * 100 : 0))
                    .font(.caption).foregroundStyle(FF.dim)
                HStack(spacing: 8) {
                    Button { app.sendGoodParts(analysed.map(\.id), newSequence: true) } label: { Label("Good parts → timeline", systemImage: "film.stack") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                    Button { app.sendGoodParts(analysed.map(\.id), newSequence: false) } label: { Image(systemName: "text.append") }
                        .buttonStyle(PillButtonStyle()).frame(width: 60).disabled(app.seq == nil).accessibilityLabel("Add to end of current timeline")
                }
            }
        }
    }

    func clipCard(_ m: Media) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                CGImageView(image: thumbs.image(m)).aspectRatio(m.isPortrait ? 9 / 16 : 16 / 9, contentMode: .fill)
                    .frame(width: m.isPortrait ? 44 : 78, height: m.isPortrait ? 78 : 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .onTapGesture { preview = m }
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(info(m)).font(.caption).foregroundStyle(FF.dim).lineLimit(2)
                    keepWholeMenu(m)
                }
                Spacer(minLength: 0)
                if app.cullRunning.contains(m.id) { ProgressView() }
            }
            SegmentStrip(media: m).frame(height: 34)
            if let c = m.cull, !c.segments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(c.segments.enumerated()), id: \.offset) { i, s in
                            Button { app.toggleSegment(m.id, i) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(String(format: "%.1f–%.1f s", s.start, min(s.end, m.duration))).font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    Text(s.good ? "Keep" : (s.reasons.first ?? "Drop")).font(.system(size: 10)).lineLimit(1)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 5)
                                .background((s.good ? FF.good : FF.bad).opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke((s.good ? FF.good : FF.bad).opacity(0.7), lineWidth: 1))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else if !app.cullRunning.contains(m.id) {
                Button("Analyse this clip") { app.analyze([m.id]) }.font(.footnote)
            }
        }
    }

    func info(_ m: Media) -> String {
        var s = String(format: "%.1f s · %@ · %.0f fps", m.duration, m.resolutionLabel, m.fps)
        if let c = m.cull {
            s += String(format: " · keep %.1f s", c.keepSeconds)
            if c.speechDetected { s += " · talking" }
        }
        return s
    }

    func keepWholeMenu(_ m: Media) -> some View {
        Menu {
            Button { app.setKeepWhole(m.id, nil) } label: { Label("Automatic (talking → whole)", systemImage: m.keepWhole == nil ? "checkmark" : "") }
            Button { app.setKeepWhole(m.id, true) } label: { Label("Keep whole (nikah, dua, speech)", systemImage: m.keepWhole == true ? "checkmark" : "") }
            Button { app.setKeepWhole(m.id, false) } label: { Label("Allow cuts", systemImage: m.keepWhole == false ? "checkmark" : "") }
        } label: {
            let t = m.keepWhole == true ? "Keep whole" : (m.keepWhole == false ? "Cuts allowed" : (m.cull?.keptWhole == true ? "Auto: kept whole" : "Auto"))
            Label(t, systemImage: "lock.shield").font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8).padding(.vertical, 3).background(Color.white.opacity(0.08), in: Capsule())
        }
    }
}

/// Green = kept parts, red = dropped. Tapping a part flips it.
struct SegmentStrip: View {
    @EnvironmentObject var app: AppState
    var media: Media
    var body: some View {
        GeometryReader { g in
            let d = max(0.01, media.duration)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(FF.well)
                if let c = media.cull {
                    ForEach(Array(c.segments.enumerated()), id: \.offset) { i, s in
                        let w = max(2, g.size.width * CGFloat((min(s.end, d) - s.start) / d))
                        Rectangle().fill(s.good ? FF.good.opacity(0.8) : FF.bad.opacity(0.55))
                            .frame(width: w).offset(x: g.size.width * CGFloat(s.start / d))
                            .onTapGesture { app.toggleSegment(media.id, i) }
                    }
                    Path { p in
                        for (i, t) in c.times.enumerated() where i < c.shake.count {
                            let x = g.size.width * CGFloat(Double(t) / d), y = g.size.height - CGFloat(min(1, Double(c.shake[i]) / 0.03)) * g.size.height * 0.8
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }.stroke(FF.warn.opacity(0.9), lineWidth: 1).allowsHitTesting(false)
                } else {
                    Text("Not analysed yet").font(.caption2).foregroundStyle(FF.dim).padding(.leading, 8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Plays one clip; good parts play straight through, dropped parts are skipped.
struct CullPreview: View {
    @EnvironmentObject var app: AppState
    var media: Media
    @State private var player = AVPlayer()
    @State private var onlyGood = true
    @State private var observer: Any? = nil
    var body: some View {
        VStack(spacing: 12) {
            Text(media.name).font(.headline).lineLimit(1).padding(.top, 14)
            ZStack { Color.black; PlayerSurface(player: player) }
                .aspectRatio(media.isPortrait ? 9 / 16 : 16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            SegmentStrip(media: app.media(media.id) ?? media).frame(height: 34)
            Toggle("Play only the kept parts", isOn: $onlyGood)
            HStack {
                Button { player.seek(to: .zero); player.play() } label: { Label("Play", systemImage: "play.fill") }.buttonStyle(PillButtonStyle(prominent: true))
                Button { player.pause() } label: { Label("Pause", systemImage: "pause.fill") }.buttonStyle(PillButtonStyle())
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .preferredColorScheme(.dark)
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(asset: AssetCache.shared.asset(media.path)))
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { t in
                MainActor.assumeIsolated {
                    guard onlyGood, let c = app.media(media.id)?.cull else { return }
                    let s = t.seconds
                    if let bad = c.segments.first(where: { !$0.good && s >= $0.start && s < $0.end - 0.05 }) {
                        if let next = c.segments.first(where: { $0.good && $0.start >= bad.end - 0.01 }) {
                            player.seek(to: CMTime(seconds: next.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                        } else { player.pause() }
                    }
                }
            }
        }
        .onDisappear { player.pause(); if let o = observer { player.removeTimeObserver(o) } }
    }
}

struct CullSettingsSheet: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        NavigationStack {
            Form {
                Section("Strictness") {
                    Picker("Strictness", selection: $app.cullSettings.strictness) {
                        Text("Lenient").tag(CullSettings.Strictness.lenient); Text("Normal").tag(CullSettings.Strictness.normal); Text("Strict").tag(CullSettings.Strictness.strict)
                    }.pickerStyle(.segmented)
                }
                Section("Cut out") {
                    Toggle("Shaky parts and camera moves", isOn: $app.cullSettings.shake)
                    Toggle("Out-of-focus parts", isOn: $app.cullSettings.blur)
                    Toggle("Too dark / too bright parts", isOn: $app.cullSettings.exposure)
                    Toggle("Junk at start and end", isOn: $app.cullSettings.headTail)
                }
                Section {
                    Toggle("Keep talking clips whole", isOn: $app.cullSettings.protectSpeech)
                    Stepper(String(format: "Shortest shot: %.1f s", app.cullSettings.minKeep), value: $app.cullSettings.minKeep, in: 0.5...5, step: 0.5)
                } footer: {
                    Text("Nikah, dua, doodh pilai and speeches stay in one piece so the audio is never cut. Nothing is deleted: Filmfang only decides which parts go onto the timeline.")
                }
            }
            .navigationTitle("AI Cull settings").navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

