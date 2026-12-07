import SwiftUI
import AppKit

// MARK: - Histogram

struct HistogramView: View {
    let h: Engine.Histogram
    var body: some View {
        Canvas { ctx, size in
            let all = h.r + h.g + h.b
            let sorted = all.sorted()
            let cap = max(1e-6, sorted.isEmpty ? 1 : sorted[Int(Double(sorted.count - 1) * 0.985)] * 1.15)
            func path(_ d: [Float]) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for i in 0..<d.count {
                    let x = Double(i) / 255 * size.width
                    let y = size.height - min(1, Double(d[i] / cap)) * size.height
                    p.addLine(to: CGPoint(x: x, y: y))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height)); p.closeSubpath()
                return p
            }
            ctx.blendMode = .plusLighter
            ctx.fill(path(h.r), with: .color(Color(red: 0.85, green: 0.2, blue: 0.2).opacity(0.75)))
            ctx.fill(path(h.g), with: .color(Color(red: 0.2, green: 0.8, blue: 0.3).opacity(0.75)))
            ctx.fill(path(h.b), with: .color(Color(red: 0.25, green: 0.4, blue: 0.95).opacity(0.75)))
            ctx.blendMode = .normal
            for f in [0.25, 0.5, 0.75] {
                var l = Path(); l.move(to: CGPoint(x: size.width * f, y: 0)); l.addLine(to: CGPoint(x: size.width * f, y: size.height))
                ctx.stroke(l, with: .color(.white.opacity(0.08)), lineWidth: 1)
            }
        }
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(white: 0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(6)
    }
}

// MARK: - Tone curve editor

struct CurveEditor: View {
    @Binding var points: [CurvePoint]
    var color: Color = .white
    var parametric: ((Double) -> Double)? = nil
    var histogram: [Float]? = nil
    var onCommit: () -> Void

    @State private var dragIndex: Int?
    @State private var moved = false

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            ZStack {
                Canvas { ctx, size in
                    if let hg = histogram, let mx = hg.max(), mx > 0 {
                        var p = Path(); p.move(to: CGPoint(x: 0, y: size.height))
                        for i in 0..<hg.count { p.addLine(to: CGPoint(x: Double(i) / Double(hg.count - 1) * size.width, y: size.height - Double(hg[i] / mx) * size.height * 0.9)) }
                        p.addLine(to: CGPoint(x: size.width, y: size.height)); p.closeSubpath()
                        ctx.fill(p, with: .color(Theme.fill))
                    }
                    for f in [0.25, 0.5, 0.75] {
                        var g = Path()
                        g.move(to: CGPoint(x: size.width * f, y: 0)); g.addLine(to: CGPoint(x: size.width * f, y: size.height))
                        g.move(to: CGPoint(x: 0, y: size.height * f)); g.addLine(to: CGPoint(x: size.width, y: size.height * f))
                        ctx.stroke(g, with: .color(Theme.line), lineWidth: 1)
                    }
                    var d = Path(); d.move(to: CGPoint(x: 0, y: size.height)); d.addLine(to: CGPoint(x: size.width, y: 0))
                    ctx.stroke(d, with: .color(Theme.fillStrong), lineWidth: 1)
                    if let pf = parametric {
                        var pp = Path()
                        for i in 0...100 { let x = Double(i) / 100; let pt = CGPoint(x: x * size.width, y: (1 - pf(x)) * size.height); if i == 0 { pp.move(to: pt) } else { pp.addLine(to: pt) } }
                        ctx.stroke(pp, with: .color(Theme.faint), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    let f = ColorLUT.monotone(points)
                    var c = Path()
                    for i in 0...160 { let x = Double(i) / 160; let pt = CGPoint(x: x * size.width, y: (1 - min(1, max(0, f(x)))) * size.height); if i == 0 { c.move(to: pt) } else { c.addLine(to: pt) } }
                    ctx.stroke(c, with: .color(color), lineWidth: 1.6)
                    for (i, p) in points.enumerated() {
                        let r: Double = i == dragIndex ? 5.5 : 4.5
                        let rect = CGRect(x: p.x * size.width - r, y: (1 - p.y) * size.height - r, width: r * 2, height: r * 2)
                        ctx.fill(Path(ellipseIn: rect), with: .color(color))
                        ctx.stroke(Path(ellipseIn: rect), with: .color(.black.opacity(0.6)), lineWidth: 1)
                    }
                }
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in drag(g, s) }
                        .onEnded { g in end(g) })
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .background(Theme.well)
        .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
    }

    private func drag(_ g: DragGesture.Value, _ s: CGSize) {
        let x = min(1, max(0, g.location.x / s.width)), y = min(1, max(0, 1 - g.location.y / s.height))
        if dragIndex == nil {
            moved = false
            let start = CGPoint(x: g.startLocation.x / s.width, y: 1 - g.startLocation.y / s.height)
            if let i = points.indices.min(by: { hypot(points[$0].x - start.x, points[$0].y - start.y) < hypot(points[$1].x - start.x, points[$1].y - start.y) }),
               hypot((points[i].x - start.x) * s.width, (points[i].y - start.y) * s.height) < 10 {
                dragIndex = i
            } else {
                let sx = min(1, max(0, start.x))
                var pts = points
                pts.append(CurvePoint(sx, min(1, max(0, ColorLUT.monotone(points)(sx)))))
                pts.sort { $0.x < $1.x }
                points = pts
                dragIndex = pts.firstIndex { $0.x == sx }
                moved = true
            }
        }
        guard let i = dragIndex else { return }
        if hypot(g.translation.width, g.translation.height) > 2 { moved = true }
        let isEnd = i == 0 || i == points.count - 1
        let lo = i > 0 ? points[i - 1].x + 0.01 : 0
        let hi = i < points.count - 1 ? points[i + 1].x - 0.01 : 1
        var p = points[i]
        p.x = isEnd ? (i == 0 ? min(x, hi) : max(x, lo)) : min(max(x, lo), hi)
        p.y = y
        points[i] = p
    }
    private func end(_ g: DragGesture.Value) {
        if let i = dragIndex, !moved, i > 0, i < points.count - 1 { points.remove(at: i) }   // click a point to delete it
        dragIndex = nil
        onCommit()
    }
}

// MARK: - Colour wheel (colour grading)

struct ColorWheel: View {
    @Binding var wheel: GradeWheel
    var size: CGFloat = 120
    var onCommit: () -> Void

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(gradient: Gradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.85, brightness: 0.9) }), center: .center, angle: .degrees(0)))
                .scaleEffect(x: 1, y: -1)
            Circle().fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.5).opacity(0)], center: .center, startRadius: 0, endRadius: size / 2))
            let a: Double = wheel.hue * Double.pi / 180
            let r: Double = wheel.sat / 100 * Double(size) / 2
            Circle().stroke(Color.white, lineWidth: 2).frame(width: 12, height: 12)
                .shadow(radius: 1)
                .offset(x: CGFloat(cos(a) * r), y: CGFloat(-sin(a) * r))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                let half = Double(size) / 2
                let dx = Double(g.location.x) - half, dy = half - Double(g.location.y)
                var h: Double = atan2(dy, dx) * 180 / Double.pi; if h < 0 { h += 360 }
                let shift = NSEvent.modifierFlags.contains(.shift)
                if !shift { wheel.hue = (h).rounded() }
                let sat: Double = (hypot(dx, dy) / half * 100).rounded()
                wheel.sat = min(100.0, sat)
            }
            .onEnded { _ in onCommit() })
        .onTapGesture(count: 2) { wheel.hue = 0; wheel.sat = 0; onCommit() }
        .help("Drag to choose a tint (⇧ keeps the hue). Double-click to reset.")
    }
}
