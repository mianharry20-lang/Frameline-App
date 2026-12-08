import SwiftUI

/// Portrait Retouch: smooth skin, brighter eyes, whiter teeth — for one photo or many.
struct RetouchSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @AppStorage("retouch.skin") private var skin = 45.0
    @AppStorage("retouch.eyes") private var eyes = 30.0
    @AppStorage("retouch.teeth") private var teeth = 30.0

    var body: some View {
        let ids = state.targets
        VStack(alignment: .leading, spacing: 12) {
            Text("Portrait Retouch").font(.title2.bold())
            Text("On-device AI finds each face and makes three masks you can still fine-tune. " + (ids.count == 1 ? "This photo." : "\(ids.count) selected photos."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            row("Smooth skin", $skin)
            row("Brighten eyes", $eyes)
            row("Whiten teeth", $teeth)
            Text("Running it again replaces the earlier retouch masks.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ids.count == 1 ? "Retouch" : "Retouch \(ids.count) Photos") {
                    state.portraitRetouch(ids, skin: skin, eyes: eyes, teeth: teeth); dismiss()
                }.keyboardShortcut(.defaultAction).disabled(ids.isEmpty)
            }
        }
        .padding(22).frame(width: 440)
    }

    private func row(_ title: String, _ v: Binding<Double>) -> some View {
        HStack { Text(tr(title)).frame(width: 110, alignment: .leading); Slider(value: v, in: 0...100); Text("\(Int(v.wrappedValue))").monospacedDigit().frame(width: 32) }
    }
}
