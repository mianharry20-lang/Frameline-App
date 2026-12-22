import SwiftUI
import AppKit
import AVFoundation

struct CullPage: View {
    @EnvironmentObject var app: AppState
    var standalone = false              // inside the Shotfang app
    var onSend: () -> Void = {}
    @ObservedObject var thumbs = Thumbs.shared
    @State private var current: UUID? = nil
    @State private var player = AVPlayer()
    @State private var stopAt: Double? = nil
    @State private var timer: Timer? = nil

    var clips: [Media] { app.project.media.filter(\.hasVideo) }
    var cur: Media? { current.flatMap { app.media($0) } ?? clips.first }

    var body: some View {
        HStack(spacing: 0) {
            // clip list
            VStack(spacing: 0) {
                PanelHeader(title: "Clips (\(clips.count))") {
                    Button("Analyse all") { app.analyze(clips.map(\.id)) }.buttonStyle(FFButtonStyle()).disabled(clips.isEmpty)
                }
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(clips) { m in row(m) }
                    }.padding(6)
                }
                VStack(alignment: .leading, spacing: 6) {
                    let analysed = clips.filter { $0.cull != nil }
                    let keep = analysed.reduce(0) { $0 + ($1.cull?.keepSeconds ?? 0) }
                    let total = analysed.reduce(0) { $0 + $1.duration }
                    Text(String(format: "%d analysed · keep %.0f s of %.0f s", analysed.count, keep, total)).font(FF.small).foregroundStyle(FF.dim)
                    if standalone {
                        Button(action: onSend) { Label("Send timeline to Premiere Pro / Filmfang…", systemImage: "arrow.up.forward.app") }
                            .buttonStyle(FFButtonStyle(active: true)).disabled(analysed.isEmpty)
                    } else {
                        Button { app.sendGoodParts(analysed.map(\.id), newSequence: true) } label: { Label("Good parts → new timeline", systemImage: "film.stack") }
                            .buttonStyle(FFButtonStyle(active: true)).disabled(analysed.isEmpty)
                        Button { app.sendGoodParts(analysed.map(\.id), newSequence: false) } label: { Label("Add to end of current timeline", systemImage: "plus") }
                            .buttonStyle(FFButtonStyle()).disabled(analysed.isEmpty || app.seq == nil)
                    }
                }.padding(8).background(FF.header)
            }
            .frame(width: 320).background(FF.panel)
            Rectangle().fill(FF.line).frame(width: 1)
            // viewer + analysis
            VStack(spacing: 0) {
                PanelHeader(title: cur?.name ?? "No clip") {
                    if let m = cur { Text("\(String(format: "%.1f s", m.duration)) · \(m.input.short)\(m.isPortrait ? " · portrait" : "")").font(FF.small).foregroundStyle(FF.dim) }
                }
                ZStack { Color.black; PlayerSurface(player: player) }
                if let m = cur {
                    CullBar(media: m, player: player).frame(height: 64)
                    segmentList(m)
                } else {
                    Spacer()
                }
            }
            Rectangle().fill(FF.line).frame(width: 1)
            settings.frame(width: 260)
        }
        .onAppear { if let m = cur { load(m) } }
        .onChange(of: current) { _, _ in if let m = cur { load(m) } }
        .onChange(of: clips.count) { _, _ in if player.currentItem == nil, let m = cur { load(m) } }   // first import: show a clip right away
        .onDisappear { player.pause(); timer?.invalidate() }
    }

    func load(_ m: Media) {
        player.pause()
        // log footage is shown converted, like everywhere else
        Task {
            var s = Sequence.make(from: m, name: "cull")
            s.clips = [Clip(mediaID: m.id, kind: .video, track: 0, start: 0, duration: max(1, s.rate.frame(m.duration)), sourceIn: 0)]
            if m.hasAudio { s.clips.append(Clip(mediaID: m.id, kind: .audio, track: 0, start: 0, duration: max(1, s.rate.frame(m.duration)), sourceIn: 0)) }
            let b = await TimelineBuilder.build(s, media: [m.id: m], renderSize: CGSize(width: max(64, s.width / 4 * 2 / 2 * 2), height: max(64, s.height / 4 * 2 / 2 * 2)))
            let item = AVPlayerItem(asset: b.composition)
            item.videoComposition = b.videoComposition
            item.audioMix = b.audioMix
            player.replaceCurrentItem(with: item)
        }
    }
    func playRange(_ a: Double, _ b: Double) {
        player.seek(to: CMTime(seconds: a, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in
            if player.currentTime().seconds >= b { player.pause(); t.invalidate() }
        }
    }

    func row(_ m: Media) -> some View {
        let running = app.cullRunning.contains(m.id)
        return HStack(spacing: 6) {
            CGImageView(image: thumbs.image(m)).frame(width: 64, height: 36).clipped()
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(FF.small).lineLimit(1)
                if running { ProgressView().controlSize(.mini) }
                else if let c = m.cull {
                    MiniBar(result: c, duration: m.duration).frame(height: 6)
                    HStack(spacing: 4) {
                        Text("\(c.segments.filter(\.good).count) shot(s) · \(Int(c.keepSeconds)) s").font(.system(size: 9)).foregroundStyle(FF.dim)
                        Text(c.scene == "shoot" ? "couple shoot" : "event").font(.system(size: 9, weight: .semibold)).foregroundStyle(c.scene == "shoot" ? FF.mint : FF.dim)
                        if c.keptWhole { Text("kept whole").font(.system(size: 9, weight: .semibold)).foregroundStyle(FF.warn) }
                    }
                } else { Text("not analysed").font(.system(size: 9)).foregroundStyle(FF.faint) }
            }
            Spacer()
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 4).fill(cur?.id == m.id ? FF.accentDim : FF.panel2))
        .onTapGesture { current = m.id }
        .contextMenu {
            Button("Analyse") { app.analyze([m.id]) }
            Button("Keep whole (talking, nikah, dua…)") { app.setKeepWhole(m.id, true) }
            Button("Allow cutting inside") { app.setKeepWhole(m.id, false) }
            Button("Decide automatically") { app.setKeepWhole(m.id, nil) }
            Button("Clear analysis") { app.resetCull(m.id) }
        }
    }

    func segmentList(_ m: Media) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Parts").font(.system(size: 11, weight: .semibold))
                Spacer()
                Picker("", selection: Binding(get: { m.keepWhole.map { $0 ? 1 : 2 } ?? 0 }, set: { v in app.setKeepWhole(m.id, v == 0 ? nil : v == 1) })) {
                    Text("Auto").tag(0); Text("Keep whole").tag(1); Text("Cut").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
                .help("Auto: shaky, soft and dark parts are cut, also while people talk. Keep whole: you decide this clip stays in one piece.")
                Button(m.cull == nil ? "Analyse" : "Analyse again") { app.analyze([m.id]) }.buttonStyle(FFButtonStyle())
            }.padding(6).background(FF.header)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array((m.cull?.segments ?? []).enumerated()), id: \.offset) { i, s in
                        HStack(spacing: 8) {
                            Image(systemName: s.good ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(s.good ? FF.good : FF.bad)
                            Text(String(format: "%6.2f – %6.2f s", s.start, s.end)).font(FF.mono)
                            Text(String(format: "%.1f s", s.duration)).font(FF.mono).foregroundStyle(FF.dim).frame(width: 50, alignment: .trailing)
                            Text(s.good ? (s.reasons.first ?? "good shot") : s.reasons.joined(separator: ", ")).foregroundStyle(s.good ? FF.text : FF.dim).lineLimit(1)
                            Spacer()
                            IconButton(icon: "play.fill", help: "Play this part") { playRange(s.start, s.end) }
                            Button(s.good ? "Drop" : "Keep") { app.toggleSegment(m.id, i) }.buttonStyle(FFButtonStyle())
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(i % 2 == 0 ? FF.panel : FF.panel2)
                    }
                }
            }
        }.frame(height: 190)
    }

    var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader("AI Cull settings")
            VStack(alignment: .leading, spacing: 8) {
                Picker("Strictness", selection: $app.cullSettings.strictness) {
                    Text("Lenient").tag(CullSettings.Strictness.lenient); Text("Normal").tag(CullSettings.Strictness.normal); Text("Strict").tag(CullSettings.Strictness.strict)
                }.pickerStyle(.segmented)
                Picker("Scene", selection: $app.cullSettings.mode) {
                    Text("Auto (from folder name)").tag(CullSettings.Mode.auto)
                    Text("Couple shoot").tag(CullSettings.Mode.shoot)
                    Text("Event / stage").tag(CullSettings.Mode.event)
                }
                .help("Couple shoot: talking to the camera man or to someone else is cut. Event / stage: talking is fine, only shake and blur count. Auto reads folder names like 'Pre Wedding Shoot' or 'Mehndi Stage'.")
                Toggle("Cut shaky parts", isOn: $app.cullSettings.shake)
                Toggle("Cut out-of-focus parts", isOn: $app.cullSettings.blur)
                Toggle("Cut too dark / too bright parts", isOn: $app.cullSettings.exposure)
                Toggle("Trim junk at start and end", isOn: $app.cullSettings.headTail)
                HStack {
                    Text("Shortest shot")
                    Stepper(String(format: "%.1f s", app.cullSettings.minKeep), value: $app.cullSettings.minKeep, in: 0.5...5, step: 0.5)
                }
                Text("Rules v\(CullResult.currentEngine): every frame is checked. Cut: any shake (limit 0.0050), sudden jerks, blur and focus hunting, flashes, gimbal settling at the start, the camera going down at the end, and in couple shoots people talking (seen in their faces; sound is ignored). 0.3 s margin around every cut, shots of 2 s or more.")
                    .font(FF.small).foregroundStyle(FF.dim)
                Text("Every frame is checked at the clip's own frame rate. Nothing is deleted: only the timeline uses the good parts. Click Keep/Drop to change any decision.")
                    .font(FF.small).foregroundStyle(FF.dim)
            }.padding(.horizontal, 10)
            Spacer()
        }.background(FF.panel)
    }
}

/// Coloured strip: green = good parts, red = dropped (with the reason on hover); click to jump.
struct CullBar: View {
    @EnvironmentObject var app: AppState
    var media: Media
    var player: AVPlayer
    var body: some View {
        GeometryReader { g in
            let d = max(0.01, media.duration)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(FF.well)
                if let c = media.cull {
                    ForEach(Array(c.segments.enumerated()), id: \.offset) { _, s in
                        Rectangle().fill(s.good ? FF.accentGradient : AnyShapeStyle(FF.bad.opacity(0.55)))
                            .frame(width: max(1, g.size.width * CGFloat(s.duration / d)), height: 26)
                            .offset(x: g.size.width * CGFloat(s.start / d), y: 4)
                            .help(s.good ? "Good: \(String(format: "%.1f", s.duration)) s" : s.reasons.joined(separator: ", "))
                    }
                    // shake and sharpness traces
                    Path { p in
                        for (i, t) in c.times.enumerated() {
                            let x = g.size.width * CGFloat(Double(t) / d), y = 60 - CGFloat(min(1, Double(c.shake[i]) / 0.03)) * 26
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }.stroke(FF.warn.opacity(0.8), lineWidth: 1)
                    Path { p in
                        for (i, t) in c.times.enumerated() {
                            let x = g.size.width * CGFloat(Double(t) / d), y = 60 - CGFloat(min(1, Double(c.sharp[i]))) * 26
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }.stroke(FF.accent.opacity(0.8), lineWidth: 1)
                } else {
                    Text("Not analysed yet").font(FF.small).foregroundStyle(FF.dim).padding(8)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { }
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                player.pause()
                player.seek(to: CMTime(seconds: Double(v.location.x / g.size.width) * d, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            })
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                Label("sharpness", systemImage: "line.diagonal").foregroundStyle(FF.accent)
                Label("shake", systemImage: "line.diagonal").foregroundStyle(FF.warn)
            }.font(.system(size: 9)).padding(3)
        }
    }
}

struct MiniBar: View {
    var result: CullResult
    var duration: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(FF.well)
                ForEach(Array(result.segments.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(s.good ? FF.accentGradient : AnyShapeStyle(FF.bad.opacity(0.6)))
                        .frame(width: max(1, g.size.width * CGFloat(s.duration / max(0.01, duration))))
                        .offset(x: g.size.width * CGFloat(s.start / max(0.01, duration)))
                }
            }
        }
    }
}
