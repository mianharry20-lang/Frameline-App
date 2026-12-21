import SwiftUI
import AppKit
import AVFoundation

struct EditPage: View {
    @EnvironmentObject var app: AppState
    @State private var leftTab = 0          // 0 media pool, 1 effects
    @State private var showLeft = true
    @State private var showInspector = true
    var body: some View {
        VSplitView {
            HStack(spacing: 0) {
                if showLeft {
                    VStack(spacing: 0) {
                        Picker("", selection: $leftTab) { Text("Media Pool").tag(0); Text("Effects").tag(1) }
                            .pickerStyle(.segmented).labelsHidden().padding(4).background(FF.header)
                        if leftTab == 0 { MediaPool(compact: true) } else { EffectsLibrary() }
                    }
                    .frame(width: 270).background(FF.panel)
                    Rectangle().fill(FF.line).frame(width: 1)
                }
                SourceViewer()
                Rectangle().fill(FF.line).frame(width: 1)
                ProgramViewer()
                if showInspector {
                    Rectangle().fill(FF.line).frame(width: 1)
                    Inspector().frame(width: 280)
                }
            }
            .frame(minHeight: 260, idealHeight: 430)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 0) {
                    IconButton(icon: "sidebar.left", help: "Show / hide Media Pool", active: showLeft) { showLeft.toggle() }
                }.padding(.top, 34).padding(.leading, 2).opacity(showLeft ? 0 : 1)
            }
            .overlay(alignment: .topTrailing) {
                IconButton(icon: "sidebar.right", help: "Inspector", active: showInspector) { showInspector.toggle() }.padding(2)
            }
            TimelinePanel().frame(minHeight: 200)
        }
    }
}

struct SourceViewer: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Source") {
                if let id = app.sourceMediaID, let m = app.media(id) { Text(m.name).font(FF.small).foregroundStyle(FF.dim).lineLimit(1) }
            }
            ZStack {
                Color.black
                if app.sourceMediaID == nil {
                    Text("Double-click a clip in the Media Pool").foregroundStyle(FF.dim)
                } else { PlayerSurface(player: app.sourcePlayer) }
            }
            HStack(spacing: 4) {
                if let i = app.sourceIn { Text("In \(String(format: "%.2fs", i))").font(FF.small).foregroundStyle(FF.accent) }
                if let o = app.sourceOut { Text("Out \(String(format: "%.2fs", o))").font(FF.small).foregroundStyle(FF.accent) }
                Spacer()
                IconButton(icon: "backward.frame.fill", help: "Back") { app.sourcePlayer.seek(to: CMTimeSubtract(app.sourcePlayer.currentTime(), CMTime(value: 1, timescale: 25)), toleranceBefore: .zero, toleranceAfter: .zero) }
                IconButton(icon: "playpause.fill", help: "Play / pause") { app.sourcePlayer.rate == 0 ? app.sourcePlayer.play() : app.sourcePlayer.pause() }
                IconButton(icon: "forward.frame.fill", help: "Forward") { app.sourcePlayer.seek(to: CMTimeAdd(app.sourcePlayer.currentTime(), CMTime(value: 1, timescale: 25)), toleranceBefore: .zero, toleranceAfter: .zero) }
                IconButton(icon: "chevron.left.to.line", help: "Mark In (I)") { app.markSourceIn() }
                IconButton(icon: "chevron.right.to.line", help: "Mark Out (O)") { app.markSourceOut() }
                Spacer()
                Button("Insert") { app.editFromSource(overwrite: false) }.buttonStyle(FFButtonStyle()).fixedSize()
                Button("Overwrite") { app.editFromSource(overwrite: true) }.buttonStyle(FFButtonStyle()).fixedSize()
            }
            .padding(.horizontal, 6).frame(height: 36).background(FF.header)
        }
        .background(FF.panel)
        .onDrag { NSItemProvider(object: (app.sourceMediaID?.uuidString ?? "") as NSString) }
    }
}

/// All footage of the project in bins, with thumbnails.
struct MediaPool: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var thumbs = Thumbs.shared
    var compact = false
    @State private var bin: String? = nil
    @State private var search = ""
    var items: [Media] {
        app.project.media.filter { (bin == nil || $0.bin == bin) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Menu {
                    Button("All clips") { bin = nil }
                    ForEach(app.project.bins, id: \.self) { b in Button(b) { bin = b } }
                    Divider()
                    Button("New bin…") {
                        let a = NSAlert(); a.messageText = "New bin"
                        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 22)); a.accessoryView = f
                        a.addButton(withTitle: "Add"); a.addButton(withTitle: "Cancel")
                        if a.runModal() == .alertFirstButtonReturn, !f.stringValue.isEmpty { app.edit("New bin") { $0.bins.append(f.stringValue) } }
                    }
                } label: { Label(bin ?? "All clips", systemImage: "folder") }.menuStyle(.borderlessButton).fixedSize()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).controlSize(.small)
                IconButton(icon: "plus", help: "Import media (⌘I)") { app.importPanel() }
            }.padding(4).background(FF.header)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 118 : 150), spacing: 6)], spacing: 6) {
                    ForEach(items) { m in tile(m) }
                }.padding(6)
            }
            .dropDestination(for: URL.self) { urls, _ in app.importURLs(urls, bin: bin); return true }
        }
    }
    func tile(_ m: Media) -> some View {
        let sel = app.selectedMedia.contains(m.id)
        return VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .bottomTrailing) {
                CGImageView(image: thumbs.image(m)).aspectRatio(16 / 9, contentMode: .fit).clipped()
                    .overlay { if !m.isAvailable { Text("OFFLINE").font(.system(size: 9, weight: .bold)).padding(3).background(FF.bad) } }
                HStack(spacing: 3) {
                    if m.input.isLog { Text(m.input.short).padding(.horizontal, 3).background(FF.accentDim) }
                    if m.isPortrait { Image(systemName: "rectangle.portrait") }
                    if let c = m.cull { Text("\(Int(c.keepSeconds))s ok").padding(.horizontal, 3).background(FF.good.opacity(0.6)) }
                    Text(String(format: "%.0fs", m.duration)).padding(.horizontal, 3).background(Color.black.opacity(0.6))
                }.font(.system(size: 8, weight: .semibold)).padding(2)
            }
            Text(m.name).font(FF.small).lineLimit(1)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 4).fill(sel ? FF.accentDim : FF.panel2))
        .onTapGesture(count: 2) { app.loadSource(m.id) }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) { if sel { app.selectedMedia.remove(m.id) } else { app.selectedMedia.insert(m.id) } }
            else { app.selectedMedia = [m.id] }
        }
        .draggable(m.id.uuidString)
        .contextMenu {
            Button("Open in Source viewer") { app.loadSource(m.id) }
            Button("Append to timeline") { app.appendToTimeline(Array(app.selectedMedia.isEmpty ? [m.id] : app.selectedMedia)) }
            Button("New timeline from this clip") { app.newSequence(from: m) }
            Button("Analyse (AI cull)") { app.analyze([m.id]); app.page = .cut }
            Menu("Move to bin") { ForEach(app.project.bins, id: \.self) { b in Button(b) { app.edit("Bin") { p in if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].bin = b } } } } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.url]) }
            if !m.isAvailable { Button("Relink…") { app.relink(m.id) } }
            Divider()
            Button("Remove from project") { app.removeMedia(app.selectedMedia.contains(m.id) ? app.selectedMedia : [m.id]) }
        }
    }
}

/// Transitions, looks and generators that can be dragged onto the timeline.
struct EffectsLibrary: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Default length").foregroundStyle(FF.dim)
                    Stepper(value: $app.defaultTransition.frames, in: 2...200) {
                        Text(String(format: "%.1f s", app.rate.seconds(app.defaultTransition.frames))).font(FF.mono)
                    }.controlSize(.small)
                }
                ForEach(TransitionKind.categories, id: \.self) { cat in
                    Text(cat.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(FF.dim).padding(.top, 4)
                    ForEach(TransitionKind.allCases.filter { $0.category == cat }) { k in
                        HStack {
                            Image(systemName: "rectangle.righthalf.inset.filled").foregroundStyle(FF.accent)
                            Text(k.name)
                            Spacer()
                            if app.defaultTransition.kind == k { Text("default").font(FF.small).foregroundStyle(FF.accent) }
                        }
                        .padding(.vertical, 3).padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 3).fill(FF.panel2))
                        .draggable("transition:\(k.rawValue)")
                        .onTapGesture(count: 2) { app.applyTransition(k) }
                        .contextMenu {
                            Button("Apply at nearest cut") { app.applyTransition(k) }
                            Button("Set as default (⌘T)") { app.defaultTransition.kind = k }
                        }
                    }
                }
                Text("LOOKS").font(.system(size: 9, weight: .bold)).foregroundStyle(FF.dim).padding(.top, 6)
                ForEach(Array(Looks.all.enumerated()), id: \.offset) { i, l in
                    HStack { Image(systemName: "paintpalette").foregroundStyle(FF.warn); Text(l.0); Spacer() }
                        .padding(.vertical, 3).padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 3).fill(FF.panel2))
                        .draggable("look:\(i)")
                        .onTapGesture(count: 2) { app.applyLook(i) }
                }
                Text("Drag onto a cut (transitions) or a clip (looks). Double-click applies at the playhead.").font(FF.small).foregroundStyle(FF.dim)
            }.padding(8)
        }
    }
}

/// Clip settings: transform, speed, audio, info.
struct Inspector: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Inspector")
            if let c = app.selectedClip, let m = app.media(c.mediaID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(m.name).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                        Text("\(MediaProbe.codecLabel(m.codec)) · \(m.bitDepth)-bit · \(m.resolutionLabel) · \(String(format: "%.3g", m.fps)) fps · \(m.input.short)")
                            .font(FF.small).foregroundStyle(FF.dim)
                        if c.kind == .video {
                            section("Transform")
                            ValueSlider(label: "Zoom", value: mb(c, \.scale), range: 10...400, defaultValue: 100, format: "%.0f%%", width: 110)
                            ValueSlider(label: "Position X", value: mb(c, \.x), range: -4000...4000, format: "%.0f", width: 110)
                            ValueSlider(label: "Position Y", value: mb(c, \.y), range: -4000...4000, format: "%.0f", width: 110)
                            ValueSlider(label: "Rotation", value: mb(c, \.rotation), range: -180...180, format: "%.1f°", width: 110)
                            ValueSlider(label: "Opacity", value: mb(c, \.opacity), range: 0...100, defaultValue: 100, format: "%.0f%%", width: 110)
                            Button("Reset transform") { app.updateClip(c.id) { $0.motion = Motion() } }.buttonStyle(FFButtonStyle())
                        }
                        section("Speed")
                        HStack {
                            ForEach([0.5, 1.0, 2.0], id: \.self) { s in Button(String(format: "%.0f%%", s * 100)) { app.setSpeed(s) }.buttonStyle(FFButtonStyle(active: c.speed == s)) }
                        }
                        Text(String(format: "Speed %.0f%% · %@ on timeline", c.speed * 100, app.rate.timecode(c.duration))).font(FF.small).foregroundStyle(FF.dim)
                        if c.kind == .audio || m.hasAudio {
                            section("Audio")
                            let aud = app.seq?.clips.first { $0.kind == .audio && ($0.id == c.id || ($0.link != nil && $0.link == c.link)) }
                            if let a = aud {
                                ValueSlider(label: "Volume dB", value: Binding(get: { a.gainDB }, set: { v in app.updateClip(a.id, name: "Volume", rebuild: true) { $0.gainDB = v } }), range: -40...12, format: "%.1f", width: 110)
                                Stepper("Fade in \(String(format: "%.1fs", app.rate.seconds(a.fadeInFrames)))", value: Binding(get: { a.fadeInFrames }, set: { v in app.updateClip(a.id, name: "Fade", rebuild: true) { $0.fadeInFrames = max(0, v) } }), step: 6)
                                Stepper("Fade out \(String(format: "%.1fs", app.rate.seconds(a.fadeOutFrames)))", value: Binding(get: { a.fadeOutFrames }, set: { v in app.updateClip(a.id, name: "Fade", rebuild: true) { $0.fadeOutFrames = max(0, v) } }), step: 6)
                            }
                        }
                        if let t = c.transitionIn {
                            section("Transition in")
                            Picker("Type", selection: Binding(get: { t.kind }, set: { k in app.updateClip(c.id, name: "Transition", rebuild: true) { $0.transitionIn?.kind = k } })) {
                                ForEach(TransitionKind.allCases) { Text($0.name).tag($0) }
                            }
                            Stepper("Length \(String(format: "%.2fs", app.rate.seconds(t.frames)))", value: Binding(get: { t.frames }, set: { v in app.updateClip(c.id, name: "Transition", rebuild: true) { $0.transitionIn?.frames = max(2, v) } }), step: 2)
                            Button("Remove transition") { app.removeTransition(c.id) }.buttonStyle(FFButtonStyle())
                        }
                    }.padding(10)
                }
            } else {
                Spacer()
                Text("Select a clip on the timeline").foregroundStyle(FF.dim)
                Spacer()
            }
        }.background(FF.panel)
    }
    func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(FF.dim).padding(.top, 4)
    }
    func mb(_ c: Clip, _ kp: WritableKeyPath<Motion, Double>) -> Binding<Double> {
        Binding(get: { app.seq?.clips.first { $0.id == c.id }?.motion[keyPath: kp] ?? 0 },
                set: { v in app.updateClip(c.id, name: "Transform") { $0.motion[keyPath: kp] = v } })
    }
}
