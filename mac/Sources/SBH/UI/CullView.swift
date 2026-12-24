import SwiftUI
import AppKit

/// The AI Culling module: run the on-device culler, sort through its results and decide pick / reject.
struct CullView: View {
    @EnvironmentObject var state: AppState
    let hideLeft: Bool
    let hideRight: Bool

    var body: some View {
        AdaptiveColumns(hideLeft: hideLeft, hideRight: hideRight,
                        leftWidth: 240, rightWidth: 320, leftBreak: 960, rightBreak: 1180,
                        left: { CullSidebar() },
                        center: { VStack(spacing: 0) { CullHeader(); FilterBar(); PhotoGrid() } },
                        right: { CullDetail() })
        .onAppear {
            // Library-only views (collections, keywords) don't belong here: start from all photos.
            if !CullSidebar.keys.contains(state.filter.source) { state.filter.source = "all" }
        }
    }
}

// MARK: - Left: run and result lists

struct CullSidebar: View {
    @EnvironmentObject var state: AppState
    static let keys: Set<String> = ["all", "cull-none", "cull-best", "picks", "rejects", "cull-groups", "cull-blur", "cull-shake", "cull-eyes", "cull-exposure"]

    var body: some View {
        let n = state.counts
        ScrollView {
            VStack(spacing: 0) {
                LibrariesPanel()
                Panel("AI Cull") {
                    SmallButton(state.cullProgress == nil ? "Cull Photos…" : "Culling…", prominent: true) { state.showCull = true }
                        .disabled(state.cullProgress != nil)
                    SmallButton("Import to Lightroom Classic", prominent: true) { state.sendToLightroom(classic: true) }
                    SmallButton("Import to Lightroom") { state.sendToLightroom(classic: false) }
                    Toggle("Move them into a “Selected” folder first", isOn: Binding(
                        get: { UserDefaults.standard.object(forKey: "lr.moveSelected") as? Bool ?? true },
                        set: { UserDefaults.standard.set($0, forKey: "lr.moveSelected"); state.objectWillChange.send() }))
                        .font(.system(size: 10.5)).toggleStyle(.checkbox)
                        .help("The selected photos (or all picks when none is selected) go into Lightroom Classic in one click: the original files, no copy, with their pick flags and stars.")
                    Text("Finds blurry and shaken shots, closed eyes, exposure problems and the best of each burst. Runs on this Mac: free and private.")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    if n.culled > 0 {
                        let pct = n.all > 0 ? Int((Double(n.culled) / Double(n.all) * 100).rounded()) : 0
                        Text("\(n.culled) of \(n.all) photos culled (\(pct) %)").font(.system(size: 11)).foregroundStyle(Theme.text)
                    }
                }
                Panel("Results") {
                    row("All Photographs", "photo.on.rectangle", "all", n.all)
                    row("Not Culled Yet", "circle.dashed", "cull-none", n.all - n.culled)
                    Divider().padding(.vertical, 3)
                    row("Best Shots", "crown", "cull-best", n.keepers)
                    row("Picks", "flag.fill", "picks", n.picks)
                    row("Rejected", "xmark.circle", "rejects", n.rejects)
                    Divider().padding(.vertical, 3)
                    row("Similar Groups", "square.stack.3d.up", "cull-groups", n.grouped)
                    if n.grouped > 0 { SmallButton("Compare Groups Side by Side") { state.startGroupSurvey() } }
                }
                Panel("Problems") {
                    row("Out of Focus", "camera.metering.unknown", "cull-blur", n.blur)
                    row("Camera Shake", "hand.raised.slash", "cull-shake", n.shake)
                    row("Closed Eyes", "eye.slash", "cull-eyes", n.eyes)
                    row("Exposure Problems", "sun.max", "cull-exposure", n.exposure)
                }
            }
        }
        .background(Theme.panel)
    }

    func row(_ title: String, _ icon: String, _ key: String, _ count: Int) -> some View {
        let on = state.filter.source == key
        return HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 11)).frame(width: 16)
            Text(title).font(.system(size: 12)).lineLimit(1)
            Spacer()
            Text("\(count)").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Theme.dim)
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Theme.accent.opacity(0.22) : .clear))
        .foregroundStyle(on ? Theme.strong : Theme.text)
        .contentShape(Rectangle())
        .onTapGesture { state.filter.source = key }
    }
}

// MARK: - Top of the grid: what is shown and quick decisions

struct CullHeader: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let n = state.counts
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Theme.accentGradient)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text("\(state.visible.count) photos").font(.system(size: 11)).foregroundStyle(Theme.dim)
            Spacer()
            if n.culled > 0 {
                stat("\(n.picks)", "picks", .green)
                stat("\(n.rejects)", "rejects", .red)
            }
            Button { state.setFlag(1) } label: { Label("Pick", systemImage: "flag.fill") }.help("Pick the selected photos (P)")
            Button { state.setFlag(-1) } label: { Label("Reject", systemImage: "xmark") }.help("Reject the selected photos (X)")
            Button { state.setFlag(0) } label: { Image(systemName: "flag.slash") }.help("Remove the flag (U)")
        }
        .buttonStyle(.bordered).controlSize(.small)
        .padding(.horizontal, 12).frame(height: 40)
        .background(Theme.panelHeader).background(.ultraThinMaterial)
    }
    var title: String {
        switch state.filter.source {
        case "cull-none": return "Not culled yet"
        case "cull-best": return "Best shots"
        case "picks": return "Picks"
        case "rejects": return "Rejected"
        case "cull-groups": return "Similar groups"
        case "cull-blur": return "Out of focus"
        case "cull-shake": return "Camera shake"
        case "cull-eyes": return "Closed eyes"
        case "cull-exposure": return "Exposure problems"
        default: return "All photographs"
        }
    }
    func stat(_ v: String, _ t: String, _ c: Color) -> some View {
        HStack(spacing: 3) {
            Text(v).font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(c)
            Text(t).font(.system(size: 10.5)).foregroundStyle(Theme.dim)
        }
    }
}

// MARK: - Right: the photo in focus, why the AI decided so, and its similar shots

struct CullDetail: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let p = state.active, let lib = state.library {
                    Panel("Photo") {
                        ThumbView(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 640)
                            .frame(height: 210).frame(maxWidth: .infinity)
                            .onTapGesture(count: 2) { state.setModule(.develop) }
                        Text(p.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        HStack {
                            StarsView(rating: p.rating, size: 11) { state.setRating($0) }
                            Spacer()
                            FlagView(flag: p.flag).font(.system(size: 12))
                        }
                        HStack {
                            SmallButton("Pick (P)", prominent: p.flag == 1) { state.setFlag(1) }
                            SmallButton("Reject (X)") { state.setFlag(-1) }
                            SmallButton("Edit") { state.setModule(.develop) }
                        }
                    }
                    if let c = p.cull {
                        Panel("AI verdict") {
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(Int(c.score))").font(.system(size: 30, weight: .bold).monospacedDigit())
                                    .foregroundStyle(c.score >= 70 ? Color.green : c.score >= 45 ? Theme.gold : Color.red)
                                Text("/ 100").font(.system(size: 12)).foregroundStyle(Theme.dim)
                                Spacer()
                                Text(verdict(c)).font(.system(size: 12, weight: .semibold))
                            }
                            ForEach(reasons(c), id: \.self) { r in
                                Label(r.text, systemImage: r.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(r.ok ? Color.green : Color.orange)
                            }
                        }
                        if c.group > 0 { GroupStrip(group: c.group) }
                    } else {
                        Panel("AI verdict") {
                            Text("Not culled yet. Click Cull Photos… to let the AI look at it.")
                                .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Text("Click a photo to see what the AI found.").font(.system(size: 12)).foregroundStyle(Theme.dim).padding(16)
                }
            }
        }
        .background(Theme.panel)
    }

    func verdict(_ c: CullInfo) -> String {
        if c.issues.contains("blur") || c.issues.contains("eyes") { return "Reject" }
        if c.group > 0, c.best, c.keptFor == "framing" { return "Kept: other framing" }
        if c.group > 0, c.best, c.keptFor == "emotion" { return "Kept: more emotion" }
        if c.group > 0 { return c.best ? "Best of \(c.groupSize)" : "Not the best of \(c.groupSize)" }
        return c.keeper ? "Keeper" : "Check it"
    }

    struct Reason: Hashable { let text: String; let ok: Bool }
    func reasons(_ c: CullInfo) -> [Reason] {
        var r: [Reason] = []
        r.append(c.issues.contains("blur") ? .init(text: "Out of focus", ok: false) : .init(text: "In focus", ok: true))
        if c.issues.contains("shake") { r.append(.init(text: "Camera shake or motion blur", ok: false)) }
        if c.faces > 0 {
            r.append(.init(text: "\(c.faces) face\(c.faces == 1 ? "" : "s")", ok: true))
            r.append(c.eyesClosed > 0 ? .init(text: "\(c.eyesClosed) with closed eyes", ok: false) : .init(text: "Eyes open", ok: true))
            if c.edgeFaces > 0 { r.append(.init(text: "Face cut off at the edge", ok: false)) }
        }
        if !c.shot.isEmpty { r.append(.init(text: "Framing: \(shotName(c.shot))", ok: true)) }
        if c.emotion >= 0.55 { r.append(.init(text: "Emotion: smile, laughter or closeness", ok: true)) }
        if c.issues.contains("dark") { r.append(.init(text: "Too dark", ok: false)) }
        else if c.issues.contains("bright") { r.append(.init(text: "Too bright", ok: false)) }
        else { r.append(.init(text: "Exposure fine", ok: true)) }
        if c.group > 0 { r.append(.init(text: c.best ? "Best of \(c.groupSize) similar shots" : "\(c.groupSize - 1) similar shots, another is better", ok: c.best)) }
        return r
    }
}

/// Small thumbnails of the other photos in the same similar-shot group.
struct GroupStrip: View {
    @EnvironmentObject var state: AppState
    let group: Int
    var body: some View {
        let members = state.photos.filter { $0.cull?.group == group }
        Panel("Similar shots (\(members.count))") {
            if let lib = state.library {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(members) { m in
                        ZStack(alignment: .topTrailing) {
                            ThumbView(photo: m, url: lib.url(for: m), maskDir: lib.masksDir, size: 240)
                                .frame(height: 64).frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(m.id == state.activeID ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), lineWidth: 2))
                                .opacity(m.flag == -1 ? 0.45 : 1)
                            if m.cull?.best == true {
                                Image(systemName: "crown.fill").font(.system(size: 9)).foregroundStyle(Theme.gold).padding(3)
                            }
                        }
                        .onTapGesture { state.setActive(m.id) }
                    }
                }
                SmallButton("Compare Side by Side") { state.startGroupSurvey(group) }
            }
        }
    }
}
