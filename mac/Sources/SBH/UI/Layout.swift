import SwiftUI

/// Three-column layout (left panel · centre · right panel) that adapts to the window width.
///
/// Side panels keep a fixed width while there is room. When the window gets narrower than a panel's
/// breakpoint, the panel folds away and a small glass handle appears at that edge; clicking it slides the
/// panel in as a floating drawer over the centre. The centre never overflows: it always gets the remaining
/// width and clips its own content, so nothing is pushed off the left or right side of the window.
struct AdaptiveColumns<L: View, C: View, R: View>: View {
    let hideLeft: Bool
    let hideRight: Bool
    let leftWidth: CGFloat
    let rightWidth: CGFloat
    let leftBreak: CGFloat
    let rightBreak: CGFloat
    @ViewBuilder let left: () -> L
    @ViewBuilder let center: () -> C
    @ViewBuilder let right: () -> R

    @State private var drawer: HorizontalEdge? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let leftDocked = !hideLeft && w >= leftBreak
            let rightDocked = !hideRight && w >= rightBreak
            let leftFolded = !hideLeft && !leftDocked
            let rightFolded = !hideRight && !rightDocked

            HStack(spacing: 0) {
                if leftDocked { left().frame(width: leftWidth).transition(.move(edge: .leading)) }
                center()
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .overlay(alignment: .leading) { if leftFolded && drawer != .leading { handle(.leading) } }
                    .overlay(alignment: .trailing) { if rightFolded && drawer != .trailing { handle(.trailing) } }
                if rightDocked { right().frame(width: rightWidth).transition(.move(edge: .trailing)) }
            }
            .overlay {
                if (drawer == .leading && leftFolded) || (drawer == .trailing && rightFolded) {
                    Color.black.opacity(0.18)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.spring(duration: 0.3)) { drawer = nil } }
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .leading) {
                if drawer == .leading && leftFolded {
                    drawerBody(left(), width: leftWidth, edge: .leading)
                }
            }
            .overlay(alignment: .trailing) {
                if drawer == .trailing && rightFolded {
                    drawerBody(right(), width: rightWidth, edge: .trailing)
                }
            }
            .animation(.spring(duration: 0.32), value: leftDocked)
            .animation(.spring(duration: 0.32), value: rightDocked)
            .onChange(of: leftDocked) { _, docked in if docked && drawer == .leading { drawer = nil } }
            .onChange(of: rightDocked) { _, docked in if docked && drawer == .trailing { drawer = nil } }
        }
    }

    private func drawerBody<V: View>(_ v: V, width: CGFloat, edge: HorizontalEdge) -> some View {
        v.frame(width: width)
            .frame(maxHeight: .infinity)
            .background(.regularMaterial)
            .clipShape(UnevenRoundedRectangle(cornerRadii: edge == .leading
                ? .init(topLeading: 0, bottomLeading: 0, bottomTrailing: 14, topTrailing: 14)
                : .init(topLeading: 14, bottomLeading: 14, bottomTrailing: 0, topTrailing: 0), style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 24, x: edge == .leading ? 8 : -8)
            .transition(.move(edge: edge == .leading ? .leading : .trailing))
    }

    private func handle(_ edge: HorizontalEdge) -> some View {
        Button {
            withAnimation(.spring(duration: 0.32)) { drawer = edge }
        } label: {
            Image(systemName: edge == .leading ? "chevron.compact.right" : "chevron.compact.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 18, height: 64)
                .background(UnevenRoundedRectangle(cornerRadii: edge == .leading
                    ? .init(topLeading: 0, bottomLeading: 0, bottomTrailing: 9, topTrailing: 9)
                    : .init(topLeading: 9, bottomLeading: 9, bottomTrailing: 0, topTrailing: 0), style: .continuous)
                    .fill(.regularMaterial))
                .overlay(UnevenRoundedRectangle(cornerRadii: edge == .leading
                    ? .init(topLeading: 0, bottomLeading: 0, bottomTrailing: 9, topTrailing: 9)
                    : .init(topLeading: 9, bottomLeading: 9, bottomTrailing: 0, topTrailing: 0), style: .continuous)
                    .strokeBorder(Theme.glassEdge, lineWidth: 0.8))
                .shadow(color: .black.opacity(0.2), radius: 6)
        }
        .buttonStyle(.plain)
        .help(edge == .leading ? "Show the left panel" : "Show the right panel")
    }
}
