import SwiftUI
import UIKit

/// Bildfang's crystal look on iPhone: glass cards over a slowly drifting colour backdrop.
enum B {
    static let accent = Color(red: 0.42, green: 0.78, blue: 1.00)
    static let accent2 = Color(red: 0.62, green: 0.56, blue: 1.00)
    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.62)
    static let well = Color.black.opacity(0.45)
    static let good = Color(red: 0.30, green: 0.80, blue: 0.47)
    static let bad = Color(red: 0.92, green: 0.35, blue: 0.32)
    static let warn = Color(red: 0.96, green: 0.72, blue: 0.26)
    static var grad: LinearGradient { LinearGradient(colors: [accent, accent2], startPoint: .leading, endPoint: .trailing) }
    static func palette(_ t: BTab) -> [Color] {
        switch t {
        case .library: return [Color(red: 0.03, green: 0.05, blue: 0.10), Color(red: 0.10, green: 0.35, blue: 0.62), Color(red: 0.32, green: 0.24, blue: 0.70), Color(red: 0.05, green: 0.40, blue: 0.48)]
        case .cull: return [Color(red: 0.09, green: 0.05, blue: 0.03), Color(red: 0.72, green: 0.42, blue: 0.10), Color(red: 0.62, green: 0.20, blue: 0.16), Color(red: 0.42, green: 0.36, blue: 0.08)]
        case .develop: return [Color(red: 0.06, green: 0.03, blue: 0.08), Color(red: 0.55, green: 0.18, blue: 0.52), Color(red: 0.25, green: 0.22, blue: 0.70), Color(red: 0.65, green: 0.30, blue: 0.25)]
        case .export: return [Color(red: 0.03, green: 0.07, blue: 0.05), Color(red: 0.12, green: 0.52, blue: 0.36), Color(red: 0.10, green: 0.38, blue: 0.55), Color(red: 0.40, green: 0.52, blue: 0.16)]
        case .more: return [Color(red: 0.05, green: 0.05, blue: 0.07), Color(red: 0.28, green: 0.30, blue: 0.48), Color(red: 0.40, green: 0.22, blue: 0.45), Color(red: 0.18, green: 0.38, blue: 0.48)]
        }
    }
}

enum BTab: String, CaseIterable, Identifiable {
    case library = "Library", cull = "AI Cull", develop = "Develop", export = "Export", more = "More"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .library: return "photo.on.rectangle"
        case .cull: return "wand.and.stars"
        case .develop: return "slider.horizontal.3"
        case .export: return "square.and.arrow.up"
        case .more: return "ellipsis.circle"
        }
    }
}

/// Slowly drifting colour blobs (still when Reduce Motion is on).
struct BBackdrop: View {
    var tab: BTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            let pal = B.palette(tab)
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(pal[0]))
                let blobs: [(Double, Double, Double, Double, Int)] = [(0.2, 0.2, 0.11, 0.5, 1), (0.85, 0.35, 0.08, 0.42, 2), (0.5, 0.9, 0.09, 0.5, 3), (0.3, 0.65, 0.13, 0.3, 2)]
                for (i, b) in blobs.enumerated() {
                    let ph = t * b.2 + Double(i) * 1.7
                    let x = (b.0 + 0.10 * sin(ph)) * size.width, y = (b.1 + 0.07 * cos(ph * 0.9)) * size.height
                    let r = b.3 * max(size.width, size.height)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * 0.8, width: r * 2, height: r * 1.6)),
                             with: .radialGradient(Gradient(colors: [pal[b.4].opacity(0.5), pal[b.4].opacity(0)]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                }
            }
        }
        .animation(.easeInOut(duration: 0.8), value: tab)
        .ignoresSafeArea()
    }
}

struct BCard<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(B.text) }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
    }
}

struct BPill: ButtonStyle {
    var prominent = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(prominent ? AnyShapeStyle(B.grad) : AnyShapeStyle(Color.white.opacity(c.isPressed ? 0.16 : 0.09))))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(prominent ? 0.35 : 0.15), lineWidth: 1))
            .foregroundStyle(prominent ? Color.black : B.text)
            .opacity(c.isPressed ? 0.85 : 1)
            .scaleEffect(c.isPressed ? 0.98 : 1)
    }
}

struct BChip: View {
    var title: String
    var icon: String? = nil
    var on = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 7)
            .background(on ? AnyShapeStyle(B.grad.opacity(0.55)) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
            .overlay(Capsule().stroke(on ? B.accent : Color.white.opacity(0.15), lineWidth: 1))
            .foregroundStyle(B.text)
        }.buttonStyle(.plain)
    }
}

/// A label, its value and a full-width slider; double-tap the value to reset. `done` runs when the finger lifts.
struct BSlider: View {
    var label: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var format = "%+.0f"
    var reset: Double = 0
    var done: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(label).font(.system(size: 13))
                Spacer()
                Text(String(format: format, value)).font(.system(size: 12, design: .monospaced)).foregroundStyle(B.dim)
                    .onTapGesture(count: 2) { value = reset; done() }
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: { value = $0 }), in: range) { editing in
                if !editing { done() }
            }
        }
    }
}

/// Library thumbnail (rendered with the photo's edits by the engine, cached on disk).
struct BThumb: View {
    let photo: Photo
    let url: URL
    let maskDir: URL
    var size = 400
    @State private var image: UIImage?
    var body: some View {
        let key = Engine.thumbKey(photo, size: size)
        ZStack {
            Rectangle().fill(B.well)
            if let img = Engine.shared.cachedThumbnail(key: key) ?? image {
                Image(uiImage: img).resizable().aspectRatio(contentMode: .fill)
            } else { ProgressView().opacity(0.5) }
        }
        .task(id: key) {
            if let m = Engine.shared.cachedThumbnail(key: key) { image = m; return }
            let p = photo, u = url, m = maskDir, s = size
            image = await Task.detached(priority: .utility) { Engine.shared.thumbnail(for: p, url: u, maskDir: m, size: s) }.value
        }
    }
}

/// Toast / busy line under the title bar.
struct BStatus: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if let b = state.busyMessage ?? state.cullProgress.map({ "\($0.stage) \($0.done)/\($0.total)" }) {
            HStack(spacing: 8) { ProgressView(); Text(b).lineLimit(1) }
                .font(.caption).foregroundStyle(B.dim).padding(.vertical, 5).frame(maxWidth: .infinity).background(.ultraThinMaterial)
        } else if let t = state.toast {
            Text(t).font(.caption).foregroundStyle(B.dim).lineLimit(2).padding(.vertical, 5).padding(.horizontal).frame(maxWidth: .infinity).background(.ultraThinMaterial)
        }
    }
}
