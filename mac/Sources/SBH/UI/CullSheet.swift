import SwiftUI

/// "AI Cull" sheet: choose which photos and what the culler may do, then run it.
struct CullSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cull.scope") private var scope = "view"
    @AppStorage("cull.pickBest") private var pickBest = true
    @AppStorage("cull.pickGood") private var pickGood = true
    @AppStorage("cull.rejectBlur") private var rejectBlur = true
    @AppStorage("cull.rejectEyes") private var rejectEyes = true
    @AppStorage("cull.rejectDupes") private var rejectDupes = true
    @AppStorage("cull.rejectExposure") private var rejectExposure = false
    @AppStorage("cull.stars") private var stars = false
    @AppStorage("cull.keepManual") private var keepManual = true
    @AppStorage("cull.strict") private var strict = 1

    var body: some View {
        let selected = state.selection.count
        let inView = state.visible.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.accentGradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI Cull").font(.system(size: 16, weight: .semibold))
                    Text("Runs on this Mac with Apple's Vision: no internet, no cost, no limit.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
            }
            Picker("Photos", selection: $scope) {
                Text("All photos in view (\(inView))").tag("view")
                Text("Selected photos (\(selected))").tag("selected")
            }
            .pickerStyle(.radioGroup)

            GroupBox("Choose keepers") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Pick the best shot of each group of similar photos", isOn: $pickBest)
                    Toggle("Pick other sharp, well-exposed photos with eyes open", isOn: $pickGood)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            GroupBox("Reject") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Out of focus or shaken photos", isOn: $rejectBlur)
                    Toggle("Closed eyes", isOn: $rejectEyes)
                    Toggle("Similar shots that are not the best of their group", isOn: $rejectDupes)
                    Toggle("Badly under- or over-exposed photos", isOn: $rejectExposure)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Also give star ratings (1–5) from the AI score", isOn: $stars)
                Toggle("Keep flags and stars I already set myself", isOn: $keepManual)
                HStack {
                    Text("Strictness")
                    Picker("", selection: $strict) {
                        Text("Relaxed").tag(0); Text("Normal").tag(1); Text("Strict").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
            }
            Text("Results show up in the left panel under AI Culling. Nothing is deleted: rejected photos are only flagged, and you can change any decision.")
                .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start Culling") {
                    let ids = scope == "selected" && selected > 0 ? Array(state.selection) : state.visible.map(\.id)
                    let o = CullOptions(pickBest: pickBest, pickGoodSingles: pickGood, rejectBlur: rejectBlur, rejectEyes: rejectEyes,
                                        rejectDupes: rejectDupes, rejectExposure: rejectExposure, starsFromScore: stars,
                                        keepManual: keepManual, strictness: strict)
                    dismiss()
                    state.runCull(ids: ids, options: o)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(scope == "selected" ? selected == 0 : inView == 0)
            }
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 12))
        .padding(22)
        .frame(width: 470)
    }
}

/// Progress card shown while culling runs.
struct CullProgressCard: View {
    @EnvironmentObject var state: AppState
    let p: CullProgress
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Theme.accentGradient)
                Text("AI Cull · \(p.stage) \(min(p.done + 1, p.total)) of \(p.total)…").font(.system(size: 12))
            }
            ProgressView(value: Double(p.done), total: Double(max(p.total, 1))).frame(width: 260)
            Button("Cancel") { state.cancelCull() }.controlSize(.small)
        }
        .padding(22).glassCard(cornerRadius: 16)
    }
}

/// Small markers on a grid cell: best-of-group crown, score and problems.
func shotName(_ s: String) -> String { ["close": "close-up", "medium": "medium shot", "full": "full shot", "detail": "detail / scene"][s] ?? s }
func shotShort(_ s: String) -> String { ["close": "CU", "medium": "MS", "full": "FULL", "detail": "DTL"][s] ?? s.uppercased() }

struct CullBadges: View {
    let cull: CullInfo
    var body: some View {
        HStack(spacing: 3) {
            if cull.best && cull.groupSize > 1 {
                if cull.keptFor.isEmpty {
                    Image(systemName: "crown.fill").font(.system(size: 9)).foregroundStyle(Theme.gold)
                        .help("Best of \(cull.groupSize) similar shots")
                } else {
                    Image(systemName: cull.keptFor == "emotion" ? "heart.fill" : "rectangle.on.rectangle").font(.system(size: 9)).foregroundStyle(Theme.gold)
                        .help(cull.keptFor == "emotion" ? "Also kept: a more emotional moment of this group" : "Also kept: a different framing (\(shotName(cull.shot))) of this group")
                }
            }
            if cull.emotion >= 0.55 { Image(systemName: "heart.fill").font(.system(size: 8)).foregroundStyle(.pink).help("Emotion: smile, laughter or closeness") }
            if !cull.shot.isEmpty { tag(shotShort(cull.shot), "Framing: \(shotName(cull.shot))") }
            if cull.issues.contains("blur") { tag("BLUR", "Looks out of focus or shaken") }
            if cull.issues.contains("shake") { tag("SHAKE", "Camera shake or motion blur") }
            if cull.issues.contains("eyes") { tag("EYES", "Closed eyes") }
            if cull.issues.contains("dark") { tag("DARK", "Very under-exposed") }
            if cull.issues.contains("bright") { tag("BRIGHT", "Very over-exposed") }
            Text("\(Int(cull.score))")
                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Capsule().fill(scoreColor.opacity(0.22)))
                .foregroundStyle(scoreColor)
                .help("AI score \(Int(cull.score)) of 100")
        }
    }

    var scoreColor: Color { cull.score >= 70 ? .green : cull.score >= 45 ? Theme.gold : .red }

    func tag(_ t: String, _ help: String) -> some View {
        Text(t).font(.system(size: 7.5, weight: .heavy))
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.red.opacity(0.2)))
            .foregroundStyle(.red)
            .help(help)
    }
}
