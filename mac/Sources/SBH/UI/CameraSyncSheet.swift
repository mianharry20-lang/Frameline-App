import SwiftUI

/// Multi-Camera Sync: line up the clocks of several cameras and match their colours to one of them.
struct CameraSyncSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var reference = ""
    @State private var texts: [String: String] = [:]
    @State private var matchColour = true
    @State private var error = ""

    private var ids: [UUID] { state.selection.count > 1 ? Array(state.selection) : state.visible.map(\.id) }
    private var groups: [CameraSync.Group] { CameraSync.groups(ids.compactMap { state.library?.photo($0) }) }
    private var pair: [Photo] { state.selection.count == 2 ? state.selection.compactMap { state.library?.photo($0) } : [] }

    var body: some View {
        let gs = groups
        VStack(alignment: .leading, spacing: 12) {
            Text("Multi-Camera Sync").font(.title2.bold())
            if gs.count < 2 {
                Text(gs.isEmpty ? "Choose the photos of the shoot first." : "All these photos come from one camera (\(gs[0].camera)). Select photos from two or more cameras.")
                    .foregroundStyle(.secondary)
                HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
            } else {
                Text("\(gs.reduce(0) { $0 + $1.photos.count }) photos from \(gs.count) cameras. Fix each camera's clock so the photos sort in the right order, and match the colours to one camera.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Reference camera and clock offsets").font(.caption).foregroundStyle(.secondary)
                ForEach(gs) { g in
                    HStack {
                        Button { reference = g.camera } label: {
                            Image(systemName: reference == g.camera ? "largecircle.fill.circle" : "circle")
                        }.buttonStyle(.plain)
                        Text("\(g.camera)  ·  \(g.photos.count) photos  ·  \(g.first.formatted(date: .omitted, time: .shortened))–\(g.last.formatted(date: .omitted, time: .shortened))")
                            .lineLimit(1).frame(width: 330, alignment: .leading)
                        if g.camera == reference {
                            Text("reference").foregroundStyle(.secondary)
                        } else {
                            TextField("+0:00:00", text: Binding(get: { texts[g.camera] ?? "" }, set: { texts[g.camera] = $0 })).frame(width: 90)
                                .help("Time to add to this camera's clock (h:mm:ss, or e.g. -5m, 90)")
                            if let a = pair.first(where: { CameraSync.camera($0) == reference }), let b = pair.first(where: { CameraSync.camera($0) == g.camera }) {
                                Button("Use the 2 selected photos") { texts[g.camera] = CameraSync.format(CameraSync.shiftFromPair(reference: a, other: b)) }
                            }
                        }
                    }
                }
                Text("Tip: select exactly two photos of the same moment (one from each camera) before opening this, then press “Use the 2 selected photos”.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Match colours to the reference camera (white balance, brightness, saturation)", isOn: $matchColour)
                if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Apply") { apply(gs) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22).frame(width: 660)
        .onAppear {
            let gs = groups
            reference = gs.first?.camera ?? ""
            for g in gs {
                let common = Dictionary(grouping: g.photos, by: \.timeShift).max { $0.value.count < $1.value.count }?.key ?? 0
                texts[g.camera] = CameraSync.format(common)
            }
        }
    }

    private func apply(_ gs: [CameraSync.Group]) {
        var shifts: [String: Double] = [:]
        for g in gs where g.camera != reference {
            guard let v = CameraSync.parse(texts[g.camera] ?? "") else { error = "Can't read the time for \(g.camera) – use h:mm:ss, like +0:05:30"; return }
            shifts[g.camera] = v
        }
        state.cameraSyncApply(ids, reference: reference, shifts: shifts, matchColour: matchColour)
        dismiss()
    }
}
