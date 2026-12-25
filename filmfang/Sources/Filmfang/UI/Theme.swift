import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import AVFoundation
import Metal

/// Filmfang's own look: "crystal" glass panels over a slowly moving midnight-violet backdrop. Viewers stay neutral black so colour can still be judged.
enum FF {
    // "Midnight Violet": deep indigo glass with a violet → blue accent, mint for good, amber for warnings.
    private static func c(_ hex: UInt32, _ a: Double = 1) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255).opacity(a)
    }
    /// A colour for dark mode and one for light mode (System, Dark or Light under View › Appearance).
    private static func ad(_ dark: UInt32, _ light: UInt32, _ a: Double = 1, _ la: Double? = nil) -> Color {
        func comp(_ h: UInt32) -> (CGFloat, CGFloat, CGFloat) { (CGFloat((h >> 16) & 0xFF) / 255, CGFloat((h >> 8) & 0xFF) / 255, CGFloat(h & 0xFF) / 255) }
        let d = comp(dark), l = comp(light), al = la ?? a
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: d.0, green: d.1, blue: d.2, alpha: a) : NSColor(srgbRed: l.0, green: l.1, blue: l.2, alpha: al)
        })
        #else
        return Color(uiColor: UIColor { tc in
            tc.userInterfaceStyle == .light ? UIColor(red: l.0, green: l.1, blue: l.2, alpha: al) : UIColor(red: d.0, green: d.1, blue: d.2, alpha: a)
        })
        #endif
    }
    // Shotfang / Filmfang look: flat dark indigo-grey panels (simple, Premiere-like) with the logo's gradient
    // (violet → blue → mint) for active buttons, selections and kept shots; amber for the playhead.
    static let night = ad(0x121218, 0xEEEEF5)
    static let bgSolid = ad(0x15151C, 0xF4F4F8)
    static let bg = ad(0x101018, 0xFFFFFF, 0.28, 0.30)            // tint over the moving crystal backdrop
    static let panel = ad(0x1B1B28, 0xFFFFFF, 0.55, 0.62)         // glass: the backdrop shows through
    static let panel2 = ad(0x262636, 0xEFEFF6, 0.50, 0.70)
    static let header = ad(0x22222F, 0xFFFFFF, 0.45, 0.55)
    static let well = ad(0x07070C, 0xE3E3EC, 0.60, 0.75)
    static let line = ad(0xFFFFFF, 0x000000, 0.08, 0.09)
    static let glassEdge = ad(0xFFFFFF, 0x000000, 0.16, 0.10)
    static let text = ad(0xE2E2EA, 0x1C1C26)
    static let dim = ad(0x9D9DB0, 0x5C5C70)
    static let faint = ad(0x62627A, 0x9A9AAE)
    static let violet = c(0x965AFF)
    static let accent = c(0x2887FF)          // the gradient's blue (solid uses)
    static let accent2 = c(0x5C9EFF)
    static let mint = c(0x3CE1B9)
    static let amber = c(0xFFBE5A)
    static let accentDim = c(0x1F3E73)
    static let playhead = c(0xFFBE5A)
    static let videoClip = c(0x6A5BE0)
    static let audioClip = c(0x23A98C)
    static let good = c(0x3CE1B9)
    static let bad = c(0xE5534B)
    static let warn = c(0xF2BD4D)
    static let font = Font.system(size: 11)
    static let small = Font.system(size: 10)
    static let mono = Font.system(size: 11, design: .monospaced)

    /// Crystal backdrop: slowly drifting glows in the logo's colours (base, glow 1, glow 2, glow 3). The Color page is
    /// calmer so colour can still be judged.
    static func palette(_ p: Page) -> [Color] {
        let v = ad(0x4A2FB0, 0xC2B2FF), b = ad(0x1F5FC0, 0xA9CBFF), m = ad(0x1C8F78, 0x9FE6D2)
        switch p {
        case .color: return [night, ad(0x2A2448, 0xDCD8EE), ad(0x1E2A48, 0xD6DEEE), ad(0x1E3A38, 0xD5E8E3)]
        case .audio: return [night, m, b, v]
        case .edit: return [night, b, v, m]
        default: return [night, v, b, m]
        }
    }
    static func tint(_ p: Page) -> Color { accent }
    /// The logo's gradient, violet → blue → mint (flat blue in safe mode): active buttons, selections, kept parts.
    static var accentGradient: AnyShapeStyle {
        safeUI ? AnyShapeStyle(accent) : AnyShapeStyle(LinearGradient(colors: [violet, accent, mint], startPoint: .leading, endPoint: .trailing))
    }
    /// Same gradient for the crystal tab bar's pill.
    static var tabGradient: AnyShapeStyle { accentGradient }

    /// Virtual Macs (paravirtual GPU, e.g. build servers) cannot load SwiftUI's Metal shaders for gradients,
    /// glows and blurs and would crash; there Filmfang draws the same layout with flat colours.
    static let safeUI: Bool = {
        if ProcessInfo.processInfo.environment["FILMFANG_SAFE_UI"] == "1" { return true }
        guard let dev = MTLCreateSystemDefaultDevice() else { return true }
        return dev.name.lowercased().contains("paravirtual")
    }()
    /// Fine-drag modifier (⌥ on the Mac); touch screens always use the normal speed.
    static var fineDrag: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.option)
        #else
        false
        #endif
    }
    /// Top-to-bottom gradient, or its average colour in safe mode.
    static func grad(_ a: Color, _ b: Color) -> AnyShapeStyle {
        safeUI ? AnyShapeStyle(a) : AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .top, endPoint: .bottom))
    }
}

struct FFGlow: ViewModifier {
    var color: Color
    var radius: CGFloat
    func body(content: Content) -> some View {
        if FF.safeUI { content } else { content.shadow(color: color, radius: radius) }
    }
}
extension View {
    func ffGlow(_ color: Color, radius: CGFloat) -> some View { modifier(FFGlow(color: color, radius: radius)) }
}

/// Slowly drifting, blurred colour blobs behind the glass panels. Calm (a full loop takes about a minute)
/// and switched to a still picture when "Reduce motion" is on.
struct CrystalBackdrop: View {
    var page: Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Page = .edit
    @State private var mixAmount: Double = 1
    @State private var previous: Page = .edit

    static let disabled = ProcessInfo.processInfo.environment["FILMFANG_NO_BACKDROP"] == "1"
    var body: some View {
        if CrystalBackdrop.disabled || FF.safeUI { FF.palette(page)[0].animation(.easeInOut(duration: 0.8), value: page) } else { animated }
    }
    private var animated: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                draw(&ctx, size, FF.palette(previous), t, alpha: 1 - mixAmount)
                draw(&ctx, size, FF.palette(shown), t, alpha: mixAmount)
            }
        }
        .ignoresSafeArea()
        .onAppear { shown = page; previous = page }
        .onChange(of: page) { old, new in
            previous = shown; shown = new; mixAmount = 0
            withAnimation(.easeInOut(duration: 0.9)) { mixAmount = 1 }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ pal: [Color], _ t: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        var c = ctx
        c.opacity = alpha
        c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(pal[0]))
        let blobs: [(Double, Double, Double, Double, Int)] = [   // (x, y, speed, radius, colour)
            (0.18, 0.22, 0.11, 0.42, 1), (0.82, 0.30, 0.08, 0.36, 2), (0.55, 0.85, 0.09, 0.40, 3), (0.30, 0.70, 0.13, 0.26, 2), (0.75, 0.75, 0.07, 0.30, 1)]
        for (i, b) in blobs.enumerated() {
            let ph = t * b.2 + Double(i) * 1.7
            let x = (b.0 + 0.10 * sin(ph) + 0.05 * sin(ph * 2.3)) * size.width
            let y = (b.1 + 0.08 * cos(ph * 0.9) + 0.04 * sin(ph * 1.7)) * size.height
            let r = b.3 * max(size.width, size.height) * (0.9 + 0.1 * sin(ph * 1.3))
            c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * 0.75, width: r * 2, height: r * 1.5)),
                   with: .radialGradient(Gradient(colors: [pal[b.4].opacity(0.55), pal[b.4].opacity(0)]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
        }
    }
}

/// Glass look for a panel: translucent fill, faint top highlight, thin bright edge.
struct GlassPanel: ViewModifier {
    var radius: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    if !FF.safeUI { RoundedRectangle(cornerRadius: radius).fill(.ultraThinMaterial) }
                    RoundedRectangle(cornerRadius: radius).fill(FF.panel)
                    RoundedRectangle(cornerRadius: radius).fill(FF.grad(Color.white.opacity(0.07), .clear))
                })
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(FF.glassEdge, lineWidth: radius > 0 ? 1 : 0))
    }
}
extension View {
    func glass(_ radius: CGFloat = 0) -> some View { modifier(GlassPanel(radius: radius)) }
}

struct PanelHeader<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(FF.text)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(Rectangle().fill(FF.grad(Color.white.opacity(0.10), Color.white.opacity(0.03))))
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}
extension PanelHeader where Trailing == EmptyView {
    init(_ title: String) { self.title = title; self.trailing = { EmptyView() } }
}

struct FFButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration c: Configuration) -> some View { GlassButton(c: c, active: active) }
    private struct GlassButton: View {
        let c: Configuration
        let active: Bool
        @State private var hover = false
        var body: some View {
            c.label
                .font(FF.font)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6).fill(active ? FF.accentGradient
                                                         : AnyShapeStyle(Color.white.opacity(c.isPressed ? 0.16 : (hover ? 0.12 : 0.07)))))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? Color.white.opacity(0.35) : Color.white.opacity(hover ? 0.28 : 0.15), lineWidth: 1))
                // inner top shine, like light on glass
                .overlay(RoundedRectangle(cornerRadius: 6).fill(FF.grad(Color.white.opacity(active ? 0.22 : (hover ? 0.10 : 0.05)), .clear)).padding(1).allowsHitTesting(false))
                // soft light from the button: violet-blue when active, faint on hover
                .ffGlow(active ? FF.accent.opacity(c.isPressed ? 0.75 : 0.5) : (hover ? FF.violet.opacity(0.35) : .clear), radius: active ? 10 : 7)
                .foregroundStyle(active ? Color.white : FF.text)
                .scaleEffect(c.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.15), value: hover)
                .animation(.easeOut(duration: 0.1), value: c.isPressed)
                .onHover { hover = $0 }
        }
    }
}

struct IconButton: View {
    var icon: String
    var help: String
    var active = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12)).frame(width: 26, height: 22)
                .foregroundStyle(active ? FF.accent : FF.text)
                .background(RoundedRectangle(cornerRadius: 5).fill(active ? FF.accentDim.opacity(0.6) : Color.white.opacity(hover ? 0.10 : 0)))
                .ffGlow(active ? FF.accent.opacity(0.55) : (hover ? FF.violet.opacity(0.3) : .clear), radius: 6)
                .animation(.easeOut(duration: 0.12), value: hover)
        }
        .buttonStyle(.plain).help(help)
        .onHover { hover = $0 }
    }
}

/// Numeric slider with a label and a value that can be dragged, typed and double-clicked to reset.
struct ValueSlider: View {
    var label: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var defaultValue: Double = 0
    var format = "%.2f"
    var width: CGFloat = 140
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(FF.small).foregroundStyle(FF.dim).frame(width: 74, alignment: .leading).lineLimit(1)
            Slider(value: $value, in: range).controlSize(.mini).frame(width: width)
            Text(String(format: format, value)).font(FF.mono).foregroundStyle(FF.text).frame(width: 48, alignment: .trailing)
                .onTapGesture(count: 2) { value = defaultValue }
                .help("Double-click to reset")
        }
    }
}

/// Lift / Gamma / Gain / Offset colour wheel: drag the dot for colour, the ring slider for brightness.
struct ColorWheel: View {
    var title: String
    @Binding var wheel: Wheel
    var size: CGFloat = 118
    @State private var startWheel: Wheel? = nil

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(FF.text)
                Spacer()
                Button { wheel = Wheel() } label: { Image(systemName: "arrow.counterclockwise").font(.system(size: 9)) }
                    .buttonStyle(.plain).foregroundStyle(FF.dim).help("Reset \(title)")
            }.frame(width: size)
            ZStack {
                WheelRing(size: size)
                Circle().fill(FF.safeUI ? AnyShapeStyle(Color(white: 0.16)) : AnyShapeStyle(RadialGradient(colors: [Color(white: 0.22), Color(white: 0.12)], center: .center, startRadius: 0, endRadius: size / 2))).padding(7)
                Path { p in
                    p.move(to: CGPoint(x: size / 2, y: 10)); p.addLine(to: CGPoint(x: size / 2, y: size - 10))
                    p.move(to: CGPoint(x: 10, y: size / 2)); p.addLine(to: CGPoint(x: size - 10, y: size / 2))
                }.stroke(Color(white: 0.3), lineWidth: 0.5)
                let r = (size / 2 - 12)
                Circle().stroke(Color.white, lineWidth: 1.5).frame(width: 9, height: 9)
                    .position(x: size / 2 + CGFloat(wheel.x) * r, y: size / 2 - CGFloat(wheel.y) * r)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if startWheel == nil { startWheel = wheel }
                let r = Double(size / 2 - 12)
                // fine control: the dot moves at a quarter of the mouse speed (hold ⌥ for even finer)
                let fine = FF.fineDrag ? 0.08 : 0.25
                var x = startWheel!.x + Double(g.translation.width) / r * fine
                var y = startWheel!.y - Double(g.translation.height) / r * fine
                let l = (x * x + y * y).squareRoot()
                if l > 1 { x /= l; y /= l }
                wheel.x = x; wheel.y = y
            }.onEnded { _ in startWheel = nil })
            .onTapGesture(count: 2) { wheel.x = 0; wheel.y = 0 }
            MasterRing(value: $wheel.master).frame(width: size)
            HStack(spacing: 6) {
                let c = wheel.rgb
                Text(String(format: "R %.2f", c.0 * 0.2 + wheel.master)).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45))
                Text(String(format: "G %.2f", c.1 * 0.2 + wheel.master)).foregroundStyle(Color(red: 0.45, green: 1, blue: 0.5))
                Text(String(format: "B %.2f", c.2 * 0.2 + wheel.master)).foregroundStyle(Color(red: 0.5, green: 0.65, blue: 1))
            }.font(.system(size: 9, design: .monospaced))
        }
    }
}

/// Horizontal "jog" strip under a wheel: drag left/right to change master brightness.
struct MasterRing: View {
    @Binding var value: Double
    @State private var start: Double? = nil
    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(FF.well)
                HStack(spacing: 3) { ForEach(0..<24, id: \.self) { _ in Rectangle().fill(Color(white: 0.3)).frame(width: 1) } }
                    .offset(x: CGFloat(value * 60).truncatingRemainder(dividingBy: 4))
                    .clipped()
                Rectangle().fill(FF.accent).frame(width: 2).offset(x: CGFloat(max(-1, min(1, value))) * (geo.size.width / 2 - 2))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if start == nil { start = value }
                let fine = FF.fineDrag ? 0.0006 : 0.003
                value = max(-1, min(1, start! + Double(g.translation.width) * fine))
            }.onEnded { _ in start = nil })
            .onTapGesture(count: 2) { value = 0 }
        }.frame(height: 12)
    }
}

/// An AVPlayer surface without built-in controls.
#if os(macOS)
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = AVPlayerLayer(player: player)
        l.videoGravity = .resizeAspect
        l.backgroundColor = NSColor.black.cgColor
        v.layer = l
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        (v.layer as? AVPlayerLayer)?.player = player
    }
}
#else
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        v.playerLayer.player = player
        return v
    }
    func updateUIView(_ v: LayerView, context: Context) { v.playerLayer.player = player }
}
#endif

/// Image from a CGImage (thumbnails, scopes).
struct CGImageView: View {
    var image: CGImage?
    var body: some View {
        if let image { Image(decorative: image, scale: 1).resizable().interpolation(.medium) }
        else { Rectangle().fill(FF.well) }
    }
}

/// Small async thumbnail cache for media.
@MainActor
final class Thumbs: ObservableObject {
    static let shared = Thumbs()
    @Published private(set) var images: [String: CGImage] = [:]
    private var pending: Set<String> = []
    func image(_ m: Media, at t: Double = -1) -> CGImage? {
        let time = t >= 0 ? t : min(1, m.duration / 3)
        let key = "\(m.path)#\(Int(time * 4))#\(m.rotationOverride ?? -1)#\(m.input.rawValue)"
        if let i = images[key] { return i }
        if !pending.contains(key), m.hasVideo {
            pending.insert(key)
            Task { if let img = await FrameGrabber.thumbnail(m, at: time) { images[key] = img } }
        }
        return nil
    }
}

/// Hue ring around a colour wheel (gradient on real GPUs, 48 flat segments in safe mode).
struct WheelRing: View {
    var size: CGFloat
    var body: some View {
        if FF.safeUI {
            ZStack {
                ForEach(0..<48, id: \.self) { i in
                    let a0 = Double(i) / 48, a1 = Double(i + 1) / 48 + 0.003
                    let c = Wheel.ringColor(-((a0 + a1) / 2) * 2 * .pi)
                    Circle().trim(from: a0, to: a1).stroke(Color(red: c.0, green: c.1, blue: c.2), lineWidth: 7).padding(3.5)
                }
            }
        } else {
            Circle().fill(AngularGradient(colors: (0...12).map { i in
                let c = Wheel.ringColor(-Double(i) / 12 * 2 * .pi)
                return Color(red: c.0, green: c.1, blue: c.2)
            }, center: .center))
            .mask(Circle().stroke(lineWidth: 7))
        }
    }
}

/// Frosted-glass tab bar, like iPhone's own: a floating capsule of blurred glass; the chosen tab sits in a
/// violet → blue pill. Used along the bottom on the Mac and on the phone.
struct CrystalTabBar: View {
    var pages: [Page]
    @Binding var selection: Page
    var compact = false                     // phone: narrower items, fills the width
    var label: (Page) -> String = { $0.rawValue }
    @Namespace private var pill
    @State private var hover: Page? = nil

    var body: some View {
        HStack(spacing: compact ? 0 : 2) {
            ForEach(pages) { p in item(p) }
        }
        .padding(compact ? 5 : 4)
        .background { glass }
        .ffGlow(Color.black.opacity(0.35), radius: 14)
    }

    @ViewBuilder var glass: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 26 : 18, style: .continuous)
        ZStack {
            if FF.safeUI { shape.fill(FF.night.opacity(0.92)) } else { shape.fill(.ultraThinMaterial) }
            shape.fill(Color.white.opacity(0.08))
            shape.fill(FF.grad(Color.white.opacity(0.10), .clear))
            shape.stroke(FF.grad(Color.white.opacity(0.30), Color.white.opacity(0.08)), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
    }

    func item(_ p: Page) -> some View {
        let on = selection == p
        return Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { selection = p }
        } label: {
            VStack(spacing: compact ? 3 : 2) {
                Image(systemName: p.icon).font(.system(size: compact ? 17 : 15, weight: on ? .semibold : .regular))
                Text(label(p)).font(.system(size: compact ? 10 : 10.5, weight: on ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: compact ? .infinity : nil)
            .frame(width: compact ? nil : 78, height: compact ? 46 : 38)
            .foregroundStyle(on ? Color.white : (hover == p ? FF.text : FF.dim))
            .background {
                let shape = RoundedRectangle(cornerRadius: compact ? 21 : 13, style: .continuous)
                if on {
                    shape.fill(FF.tabGradient)
                        .overlay(shape.stroke(Color.white.opacity(0.35), lineWidth: 1))
                        .overlay(shape.fill(FF.grad(Color.white.opacity(0.22), .clear)).padding(1))
                        .ffGlow(FF.violet.opacity(0.5), radius: 9)
                        .matchedGeometryEffect(id: "pill", in: pill)
                } else if hover == p {
                    shape.fill(Color.white.opacity(0.07))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(p))
        .accessibilityAddTraits(on ? .isSelected : [])
        #if os(macOS)
        .help(p.hint)
        .onHover { hover = $0 ? p : (hover == p ? nil : hover) }
        #endif
    }
}

/// View › Appearance: follow the Mac (System), or always Dark or Light. Viewers stay neutral either way.
enum FFAppearance: String, CaseIterable, Identifiable {
    case system = "System", dark = "Dark", light = "Light"
    var id: String { rawValue }
    var scheme: ColorScheme? { self == .dark ? .dark : self == .light ? .light : nil }
    static let key = "ff.appearance"
}
