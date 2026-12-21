import SwiftUI
import AppKit
import AVFoundation

/// Filmfang's own look: deep graphite, neutral grey stage (so colour can be judged), teal accent.
enum FF {
    static let bg = Color(white: 0.105)
    static let panel = Color(white: 0.145)
    static let panel2 = Color(white: 0.175)
    static let header = Color(white: 0.125)
    static let well = Color(white: 0.085)
    static let line = Color(white: 0.24)
    static let text = Color(white: 0.86)
    static let dim = Color(white: 0.56)
    static let faint = Color(white: 0.36)
    static let accent = Color(red: 0.24, green: 0.78, blue: 0.80)
    static let accentDim = Color(red: 0.16, green: 0.42, blue: 0.44)
    static let playhead = Color(red: 0.98, green: 0.36, blue: 0.30)
    static let videoClip = Color(red: 0.25, green: 0.40, blue: 0.62)
    static let audioClip = Color(red: 0.22, green: 0.50, blue: 0.36)
    static let good = Color(red: 0.30, green: 0.78, blue: 0.45)
    static let bad = Color(red: 0.90, green: 0.33, blue: 0.30)
    static let warn = Color(red: 0.95, green: 0.70, blue: 0.25)
    static let font = Font.system(size: 11)
    static let small = Font.system(size: 10)
    static let mono = Font.system(size: 11, design: .monospaced)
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
        .background(FF.header)
        .overlay(alignment: .bottom) { Rectangle().fill(FF.line).frame(height: 1) }
    }
}
extension PanelHeader where Trailing == EmptyView {
    init(_ title: String) { self.title = title; self.trailing = { EmptyView() } }
}

struct FFButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(FF.font)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 4).fill(active ? FF.accentDim : (c.isPressed ? FF.line : FF.panel2)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(active ? FF.accent : FF.line, lineWidth: 1))
            .foregroundStyle(active ? Color.white : FF.text)
    }
}

struct IconButton: View {
    var icon: String
    var help: String
    var active = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12)).frame(width: 26, height: 22)
                .foregroundStyle(active ? FF.accent : FF.text)
                .background(RoundedRectangle(cornerRadius: 4).fill(active ? FF.accentDim.opacity(0.5) : Color.clear))
        }
        .buttonStyle(.plain).help(help)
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
                Circle().fill(AngularGradient(colors: (0...12).map { i in
                    let c = Wheel.ringColor(-Double(i) / 12 * 2 * .pi)
                    return Color(red: c.0, green: c.1, blue: c.2)
                }, center: .center))
                .mask(Circle().stroke(lineWidth: 7))
                Circle().fill(RadialGradient(colors: [Color(white: 0.22), Color(white: 0.12)], center: .center, startRadius: 0, endRadius: size / 2)).padding(7)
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
                let fine = NSEvent.modifierFlags.contains(.option) ? 0.08 : 0.25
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
                let fine = NSEvent.modifierFlags.contains(.option) ? 0.0006 : 0.003
                value = max(-1, min(1, start! + Double(g.translation.width) * fine))
            }.onEnded { _ in start = nil })
            .onTapGesture(count: 2) { value = 0 }
        }.frame(height: 12)
    }
}

/// An AVPlayer surface without built-in controls.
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
