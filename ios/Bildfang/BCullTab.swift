import SwiftUI

/// AI Cull on the phone: the same on-device culler as the Mac (focus, closed eyes, exposure, similar shots).
struct BCullTab: View {
    @EnvironmentObject var state: AppState
    @AppStorage("BTab") private var tabRaw = BTab.cull.rawValue
    @State private var o = CullOptions()
    @State private var onlySelection = false

    var body: some View {
        let n = state.counts
        ScrollView {
            VStack(spacing: 12) {
                BCard(title: "AI Cull") {
                    Text("Bildfang looks at every photo on this iPhone: sharp focus, open eyes, good exposure and the best shot of each burst. Nothing leaves the phone.")
                        .font(.footnote).foregroundStyle(B.dim)
                    if let p = state.cullProgress {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1))) { Text("\(p.stage) \(p.done) of \(p.total)").font(.caption) }
                        Button("Cancel") { state.cancelCull() }.buttonStyle(BPill())
                    } else {
                        if !state.selection.isEmpty {
                            Toggle("Only the \(state.selection.count) selected photos", isOn: $onlySelection).font(.subheadline)
                        }
                        Button { run() } label: { Label("Cull \(ids.count) photos", systemImage: "wand.and.stars") }
                            .buttonStyle(BPill(prominent: true)).disabled(ids.isEmpty)
                    }
                }
                BCard(title: "What to do") {
                    Toggle("Pick the best shot of each burst", isOn: $o.pickBest)
                    Toggle("Pick good single photos", isOn: $o.pickGoodSingles)
                    Toggle("Reject blurry photos", isOn: $o.rejectBlur)
                    Toggle("Reject closed eyes", isOn: $o.rejectEyes)
                    Toggle("Reject near-duplicates", isOn: $o.rejectDupes)
                    Toggle("Reject too dark / too bright", isOn: $o.rejectExposure)
                    Toggle("Stars from the AI score", isOn: $o.starsFromScore)
                    Toggle("Keep my own flags", isOn: $o.keepManual)
                    Picker("Strictness", selection: $o.strictness) {
                        Text("Relaxed").tag(0); Text("Normal").tag(1); Text("Strict").tag(2)
                    }.pickerStyle(.segmented)
                }
                .font(.subheadline).tint(B.accent)
                if n.culled > 0 {
                    BCard(title: "Results · \(n.culled) looked at") {
                        let rows: [(String, String, Int, Color)] = [
                            ("Keepers", "cull-best", n.keepers, B.good), ("Similar shots", "cull-groups", n.grouped, B.accent),
                            ("Blurry", "cull-blur", n.blur, B.bad), ("Camera shake", "cull-shake", n.shake, B.bad),
                            ("Closed eyes", "cull-eyes", n.eyes, B.warn), ("Exposure", "cull-exposure", n.exposure, B.warn),
                            ("Picks", "picks", n.picks, B.good), ("Rejects", "rejects", n.rejects, B.bad)]
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                            ForEach(rows, id: \.1) { r in
                                Button { show(r.1) } label: {
                                    HStack { Circle().fill(r.3).frame(width: 8, height: 8); Text(r.0); Spacer(); Text("\(r.2)").monospacedDigit().foregroundStyle(B.dim) }
                                        .font(.subheadline).padding(10).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }
                        HStack {
                            Button("Review bursts") { show("cull-groups") }.buttonStyle(BPill())
                            Button("Clear AI results", role: .destructive) { state.clearCull(ids) }.buttonStyle(BPill())
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(B.text)
    }

    var ids: [UUID] { onlySelection && !state.selection.isEmpty ? Array(state.selection) : state.photos.map(\.id) }
    func run() { state.runCull(ids: ids, options: o) }
    func show(_ source: String) {
        state.filter = LibraryFilter(); state.filter.source = source
        tabRaw = BTab.library.rawValue
    }
}
