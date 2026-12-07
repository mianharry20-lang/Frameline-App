import SwiftUI

/// Survey: several photos side by side, as large as the window allows, to choose the best one.
/// Click a photo to focus it; P / X / U and 0–5 act on the focused photo; ← → move the focus;
/// Delete takes a photo out of the comparison (it is not removed from the library); Esc or N closes.
struct SurveyView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let photos = (state.surveyIDs ?? []).compactMap { state.library?.photo($0) }
        VStack(spacing: 0) {
            SurveyBar(count: photos.count)
            GeometryReader { geo in
                let gap: CGFloat = 10, pad: CGFloat = 12
                let (cols, rows) = Self.layout(photos.count, CGSize(width: geo.size.width - pad * 2, height: geo.size.height - pad * 2), gap: gap)
                let cw = max(60, (geo.size.width - pad * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
                let ch = max(60, (geo.size.height - pad * 2 - gap * CGFloat(rows - 1)) / CGFloat(rows))
                VStack(spacing: gap) {
                    ForEach(0..<rows, id: \.self) { r in
                        HStack(spacing: gap) {
                            ForEach(0..<cols, id: \.self) { c in
                                let i = r * cols + c
                                if i < photos.count {
                                    SurveyCell(photo: photos[i], index: i + 1, size: CGSize(width: cw, height: ch))
                                        .frame(width: cw, height: ch)
                                } else {
                                    Color.clear.frame(width: cw, height: ch)
                                }
                            }
                        }
                    }
                }
                .padding(pad)
                .frame(width: geo.size.width, height: geo.size.height)
                .animation(.spring(duration: 0.3), value: state.surveyIDs ?? [])
            }
            .background(Theme.bg)
        }
    }

    /// Columns × rows that give each 3:2 photo the most room.
    static func layout(_ n: Int, _ size: CGSize, gap: CGFloat) -> (Int, Int) {
        guard n > 1 else { return (1, 1) }
        var best = (1, n), bestArea: CGFloat = 0
        for c in 1...n {
            let r = Int(ceil(Double(n) / Double(c)))
            let w = (size.width - gap * CGFloat(c - 1)) / CGFloat(c)
            let h = (size.height - gap * CGFloat(r - 1)) / CGFloat(r) - 30
            guard w > 0, h > 0 else { continue }
            let fitW = min(w, h * 1.5), fitH = fitW / 1.5
            if fitW * fitH > bestArea { bestArea = fitW * fitH; best = (c, r) }
        }
        return best
    }
}

struct SurveyBar: View {
    @EnvironmentObject var state: AppState
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.grid.2x2").foregroundStyle(Theme.accentGradient)
            if let g = state.surveyGroup {
                let groups = state.cullGroups
                let i = groups.firstIndex(of: g) ?? 0
                Text("Similar group \(i + 1) of \(groups.count)").font(.system(size: 12, weight: .semibold))
                Text("\(count) photos · best first").font(.system(size: 11)).foregroundStyle(Theme.dim)
                ToolButton(symbol: "chevron.left", help: "Previous group") { state.surveyStepGroup(-1) }.disabled(i == 0)
                ToolButton(symbol: "chevron.right", help: "Next group") { state.surveyStepGroup(1) }.disabled(i >= groups.count - 1)
            } else {
                Text("Survey").font(.system(size: 12, weight: .semibold))
                Text("\(count) photos").font(.system(size: 11)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                Text("Click to focus · P pick · X reject · 1–5 stars · ←→ move · ⌫ take out · Esc done")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.faint).lineLimit(1)
                EmptyView()
            }
            if let a = state.activeID, count > 1 {
                SmallButton("Keep Focused, Reject Rest") { state.surveyKeepOnly(a); if state.surveyGroup != nil { state.surveyStepGroup(1) } }
                    .help("Pick the photo in focus and reject the others shown here")
                    .fixedSize()
            }
            SmallButton("Done", prominent: true) { state.endSurvey() }.fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Theme.panelHeader).background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct SurveyCell: View {
    @EnvironmentObject var state: AppState
    let photo: Photo
    let index: Int
    let size: CGSize
    @State private var hover = false

    var body: some View {
        let focused = state.activeID == photo.id
        VStack(spacing: 4) {
            ZStack {
                if let lib = state.library {
                    ThumbView(photo: photo, url: lib.url(for: photo), maskDir: lib.masksDir,
                              size: max(size.width, size.height) > 700 ? 1400 : 800)
                        .opacity(photo.flag == -1 ? 0.4 : 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    Text("\(index)").font(.system(size: 11, weight: .bold).monospacedDigit())
                    if let c = photo.cull, c.best && c.groupSize > 1 { Image(systemName: "crown.fill").foregroundStyle(Theme.gold) }
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(.ultraThinMaterial))
                .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if hover {
                    Button { state.surveyRemove(photo.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22)
                            .background(Circle().fill(.ultraThinMaterial))
                    }
                    .buttonStyle(.plain).padding(6)
                    .help("Take out of this comparison (stays in the library)")
                }
            }
            HStack(spacing: 6) {
                StarsView(rating: photo.rating, size: 10) { r in focus(); state.setRating(r) }
                Button { focus(); state.setFlag(photo.flag == 1 ? 0 : 1) } label: {
                    Image(systemName: photo.flag == 1 ? "flag.fill" : "flag").foregroundStyle(photo.flag == 1 ? Theme.strong : Theme.dim)
                }.buttonStyle(.plain).help("Pick (P)")
                Button { focus(); state.setFlag(photo.flag == -1 ? 0 : -1) } label: {
                    Image(systemName: photo.flag == -1 ? "xmark.circle.fill" : "xmark.circle").foregroundStyle(photo.flag == -1 ? .red : Theme.dim)
                }.buttonStyle(.plain).help("Reject (X)")
                Text(photo.name).font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if let c = photo.cull { CullBadges(cull: c) }
            }
            .font(.system(size: 11))
            .frame(height: 20)
            .padding(.horizontal, 4)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(focused ? Theme.cardSelected : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(focused ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.line), lineWidth: focused ? 2.5 : 0.7))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { state.setActive(photo.id); state.endSurvey(); state.setModule(.develop) }
        .onTapGesture { focus() }
        .contextMenu {
            Button("Keep This, Reject the Others") { state.surveyKeepOnly(photo.id) }
            Button("Take Out of Comparison") { state.surveyRemove(photo.id) }
            Button("Edit in Develop") { state.setActive(photo.id); state.endSurvey(); state.setModule(.develop) }
        }
    }

    func focus() { if state.activeID != photo.id { state.setActive(photo.id, keepSelection: true) } }
}
