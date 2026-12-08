import SwiftUI
import AppKit

extension Color {
    /// A colour that follows the Mac's Light / Dark appearance automatically.
    static func dyn(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static func dyn(_ l: Double, _ d: Double, alpha la: Double = 1, _ da: Double = 1) -> Color {
        dyn(light: NSColor(white: l, alpha: la), dark: NSColor(white: d, alpha: da))
    }
}

/// "Crystal" design language: frosted-glass chrome around a neutral photo stage, cool ice-blue accent.
/// Every colour is dynamic, so SBH follows System Settings ▸ Appearance (Light, Dark or Auto).
enum Theme {
    // Neutral stage behind photos — kept grey (never tinted) so colours can be judged correctly.
    static let bg = Color.dyn(0.80, 0.115, alpha: 0.92, 0.94)
    // Glass layers (drawn on top of a frosted material)
    static let panel = Color.dyn(1.0, 0.10, alpha: 0.38, 0.40)
    static let panelHeader = Color.dyn(1.0, 1.0, alpha: 0.42, 0.05)
    static let bar = Color.dyn(1.0, 0.04, alpha: 0.30, 0.45)
    static let well = Color.dyn(0.0, 0.0, alpha: 0.06, 0.28)
    static let fill = Color.dyn(0.0, 1.0, alpha: 0.055, 0.075)
    static let fillStrong = Color.dyn(0.0, 1.0, alpha: 0.10, 0.13)
    static let line = Color.dyn(0.0, 1.0, alpha: 0.10, 0.09)
    static let glassEdge = Color.dyn(1.0, 1.0, alpha: 0.75, 0.14)     // bright rim that makes panels read as glass
    // Text
    static let text = Color.dyn(0.12, 0.90)
    static let strong = Color.dyn(0.02, 1.0)
    static let dim = Color.dyn(0.42, 0.60)
    static let faint = Color.dyn(0.0, 1.0, alpha: 0.22, 0.25)
    // Photo cards
    static let card = Color.dyn(1.0, 1.0, alpha: 0.55, 0.06)
    static let cardSelected = Color.dyn(light: NSColor(red: 0.80, green: 0.90, blue: 1.0, alpha: 0.95), dark: NSColor(red: 0.25, green: 0.33, blue: 0.42, alpha: 0.85))
    // Accent: cool ice blue (with a violet partner for gradients)
    static let accent = Color.dyn(light: NSColor(red: 0.00, green: 0.47, blue: 0.86, alpha: 1), dark: NSColor(red: 0.42, green: 0.78, blue: 1.00, alpha: 1))
    static let accent2 = Color.dyn(light: NSColor(red: 0.42, green: 0.36, blue: 0.95, alpha: 1), dark: NSColor(red: 0.62, green: 0.56, blue: 1.00, alpha: 1))
    static var accentGradient: LinearGradient { LinearGradient(colors: [accent, accent2], startPoint: .leading, endPoint: .trailing) }
    static let onAccent = Color.white
    static let gold = Color(red: 0.95, green: 0.74, blue: 0.30)
    static let labels: [(String, Color)] = [("red", .red), ("yellow", .yellow), ("green", .green), ("blue", .blue), ("purple", .purple)]
    static func label(_ s: String) -> Color? { labels.first { $0.0 == s }?.1 }
}

/// Frosted glass that blurs whatever is behind the window (desktop, other apps) — the crystal base layer.
struct WindowGlass: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// The app-wide backdrop: blurred desktop + a faint cool wash, different for light and dark.
struct CrystalBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            if !UserDefaults.standard.bool(forKey: "SBHNoGlass") { WindowGlass() } else { Color(white: scheme == .dark ? 0.1 : 0.9) }
            LinearGradient(colors: scheme == .dark
                           ? [Color(red: 0.05, green: 0.08, blue: 0.14).opacity(0.72), Color(red: 0.09, green: 0.07, blue: 0.15).opacity(0.72)]
                           : [Color(red: 0.86, green: 0.93, blue: 1.0).opacity(0.55), Color(red: 0.93, green: 0.91, blue: 1.0).opacity(0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// A frosted-glass panel surface with a bright hairline rim.
    func glassPanel(edge: Edge.Set = []) -> some View {
        self
            .background(Theme.panel)
            .background(.ultraThinMaterial)
            .overlay(alignment: .leading) { if edge.contains(.leading) { Rectangle().fill(Theme.line).frame(width: 1) } }
            .overlay(alignment: .trailing) { if edge.contains(.trailing) { Rectangle().fill(Theme.line).frame(width: 1) } }
    }
    /// A floating glass chip / card with rounded corners, rim light and soft shadow.
    func glassCard(cornerRadius r: CGFloat = 12) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Theme.glassEdge, lineWidth: 0.8))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }
}

/// Lightroom-style slider: label, value field, drag track. Double-click the label to reset.
struct SBHSlider: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var defaultValue: Double = 0
    var step: Double = 1
    var decimals: Int = 0
    var gradient: [Color]? = nil
    var onCommit: (String) -> Void = { _ in }

    @State private var dragging = false
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(tr(label)).font(.system(size: 11)).foregroundStyle(Theme.text)
                    .onTapGesture(count: 2) { value = defaultValue; onCommit("Reset \(label)") }
                    .help("Double-click to reset")
                Spacer()
                TextField("", text: $text)
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.text)
                    .frame(width: 46)
                    .focused($editing)
                    .onSubmit { commitText() }
                    .onChange(of: editing) { _, now in if !now { commitText() } }
            }
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let f = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                let zf = (min(max(defaultValue, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule().fill(gradient.map { AnyShapeStyle(LinearGradient(colors: $0, startPoint: .leading, endPoint: .trailing)) } ?? AnyShapeStyle(Theme.fillStrong))
                        .frame(height: gradient == nil ? 3 : 4)
                    if gradient == nil {
                        Rectangle().fill(Theme.accentGradient)
                            .frame(width: abs(f - zf) * w, height: 3)
                            .offset(x: min(f, zf) * w)
                    }
                    Circle().fill(Color.white)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(dragging ? Theme.accent : Color.black.opacity(0.15), lineWidth: dragging ? 2 : 0.5))
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .offset(x: f * w - 5.5)
                }
                .frame(height: 14)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let fine = NSEvent.modifierFlags.contains(.option)
                        var v = range.lowerBound + Double(min(max(0, g.location.x / w), 1)) * (range.upperBound - range.lowerBound)
                        if fine { v = value + (v - value) * 0.15 }
                        let q = (v / step).rounded() * step
                        value = min(max(q, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in dragging = false; onCommit(label) })
            }
            .frame(height: 14)
        }
        .onAppear { text = fmt(value) }
        .onChange(of: value) { _, v in if !editing { text = fmt(v) } }
    }

    private func fmt(_ v: Double) -> String {
        let s = String(format: "%.\(decimals)f", v)
        return (v > 0 && range.lowerBound < 0) ? "+" + s : s
    }
    private func commitText() {
        let cleaned = text.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: ",", with: ".")
        if let v = Double(cleaned.trimmingCharacters(in: .whitespaces)) {
            let nv = min(max(v, range.lowerBound), range.upperBound)
            if nv != value { value = nv; onCommit(label) }
        }
        text = fmt(value)
    }
}

/// Collapsible right-hand panel with optional on/off switch (Lightroom's panel switch).
struct Panel<Content: View>: View {
    let title: String
    var key: String? = nil
    @Binding var isOn: Bool
    @AppStorage private var open: Bool
    let content: () -> Content

    init(_ title: String, key: String? = nil, isOn: Binding<Bool> = .constant(true), startOpen: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.key = key; self._isOn = isOn; self.content = content
        self._open = AppStorage(wrappedValue: startOpen, "panel.\(title)")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Theme.dim)
                Text(tr(title)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                if key != nil {
                    Toggle("", isOn: $isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        .help(isOn ? "Turn this panel's settings off" : "Turn this panel's settings on")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.panelHeader)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } }
            if open {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .opacity(isOn ? 1 : 0.45)
            }
        }
        .overlay(Rectangle().frame(height: 1).foregroundStyle(Theme.line), alignment: .bottom)
    }
}

struct SectionLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(tr(text).uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
    }
}

struct StarsView: View {
    let rating: Int
    var size: CGFloat = 10
    var onSet: ((Int) -> Void)? = nil
    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= rating ? "star.fill" : "star")
                    .font(.system(size: size))
                    .foregroundStyle(i <= rating ? Theme.gold : Theme.faint)
                    .onTapGesture { onSet?(rating == i ? 0 : i) }
            }
        }
    }
}

struct FlagView: View {
    let flag: Int
    var body: some View {
        if flag == 1 { Image(systemName: "flag.fill").foregroundStyle(Theme.strong) }
        else if flag == -1 { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
    }
}

struct ToolButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(active ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.fill)))
                .foregroundStyle(active ? Theme.onAccent : Theme.text)
        }
        .buttonStyle(.plain).help(help)
    }
}

struct SmallButton: View {
    let title: String
    var prominent = false
    let action: () -> Void
    init(_ title: String, prominent: Bool = false, action: @escaping () -> Void) { self.title = title; self.prominent = prominent; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(tr(title)).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(prominent ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.fillStrong)))
                .foregroundStyle(prominent ? Theme.onAccent : Theme.text)
        }.buttonStyle(.plain)
    }
}

/// Async-loaded, cached thumbnail.
/// Limits how many thumbnails are decoded at once, so fast scrolling through a big library does not
/// start hundreds of decodes that are no longer needed by the time they would finish.
actor ThumbGate {
    static let shared = ThumbGate(limit: max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(limit: Int) { self.limit = limit }
    func enter() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func leave() {
        if !waiting.isEmpty { waiting.removeFirst().resume() } else { running -= 1 }
    }
}

struct ThumbView: View {
    let photo: Photo
    let url: URL
    let maskDir: URL
    var size: Int = 480
    var fill = false
    @State private var image: NSImage?
    @State private var loadedKey = ""

    var body: some View {
        let key = Engine.thumbKey(photo, size: size)
        ZStack {
            if let img = Engine.shared.cachedThumbnail(key: key) ?? image { Image(nsImage: img).resizable().aspectRatio(contentMode: fill ? .fill : .fit) }
            else { ProgressView().controlSize(.small).opacity(0.5) }
        }
        .task(id: key) {
            if loadedKey == key && image != nil { return }
            if let m = Engine.shared.cachedThumbnail(key: key) { image = m; loadedKey = key; return }
            let p = photo, u = url, m = maskDir, s = size
            if loadedKey.isEmpty == false { try? await Task.sleep(nanoseconds: 350_000_000) }   // edits: debounce
            if Task.isCancelled { return }
            await ThumbGate.shared.enter()
            if Task.isCancelled { await ThumbGate.shared.leave(); return }    // scrolled away while waiting
            let img = await Task.detached(priority: .utility) { Engine.shared.thumbnail(for: p, url: u, maskDir: m, size: s) }.value
            await ThumbGate.shared.leave()
            if Task.isCancelled { return }
            image = img; loadedKey = key
        }
    }
}

/// Interface language: the Urdu words come from ur.lproj (built from shared/ur.json); views that show a label
/// passed in as a String translate it here (SwiftUI only translates text written directly in Text("…")).
func tr(_ s: String) -> String { Bundle.main.localizedString(forKey: s, value: s, table: nil) }

enum AppLanguage {
    static var current: String { (UserDefaults.standard.array(forKey: "AppleLanguages") as? [String])?.first?.hasPrefix("ur") == true ? "ur" : "en" }
    @MainActor static func set(_ code: String) {
        UserDefaults.standard.set([code], forKey: "AppleLanguages")
        let a = NSAlert()
        a.messageText = code == "ur" ? "زبان بدلنے کے لیے Bildfang دوبارہ کھولیں۔" : "Restart Bildfang to change the language."
        a.addButton(withTitle: code == "ur" ? "ابھی بند کریں" : "Quit Now"); a.addButton(withTitle: code == "ur" ? "بعد میں" : "Later")
        if a.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }
}
