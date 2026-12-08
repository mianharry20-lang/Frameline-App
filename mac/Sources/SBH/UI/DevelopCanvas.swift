import SwiftUI
import AppKit
import MetalKit
import CoreImage
import QuartzCore

/// GPU image view: draws Core Image output straight into a Metal drawable.
struct MetalImageView: NSViewRepresentable {
    var image: CIImage?
    var before: CIImage?
    var split: Bool
    var imageRect: CGRect      // in view points, top-left origin
    var clipping: Bool
    var hdr = false            // draw brighter-than-white highlights (HDR screens)
    var splitX: CGFloat = 0    // split before/after: x of the divider in view points (fixed to the frame, not the photo)
    var preview = false        // a smaller stand-in for the full-size photo: always scale it smoothly
    var peep = false           // the user chose a zoom level (not Fit)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: Engine.shared.device)
        v.framebufferOnly = false
        v.isPaused = true
        v.enableSetNeedsDisplay = true
        v.autoResizeDrawable = true
        v.colorPixelFormat = .bgra8Unorm
        v.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        v.clearColor = MTLClearColor(red: 0.1, green: 0.1, blue: 0.105, alpha: 1)
        v.delegate = context.coordinator
        context.coordinator.queue = Engine.shared.device?.makeCommandQueue()
        return v
    }

    func updateNSView(_ v: MTKView, context: Context) {
        let c = context.coordinator
        let fmt: MTLPixelFormat = hdr ? .rgba16Float : .bgra8Unorm
        if v.colorPixelFormat != fmt {
            v.colorPixelFormat = fmt
            v.colorspace = CGColorSpace(name: hdr ? CGColorSpace.extendedLinearDisplayP3 : CGColorSpace.displayP3)
            (v.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = hdr
        }
        c.image = image; c.before = before; c.preview = preview; c.peep = peep; c.split = split; c.rect = imageRect; c.clipping = clipping; c.splitX = splitX
        v.setNeedsDisplay(v.bounds)
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var image: CIImage?
        var before: CIImage?
        var split = false
        var preview = false
        var peep = false
        var rect = CGRect.zero
        var clipping = false
        var splitX: CGFloat = 0
        var queue: MTLCommandQueue?
        let bg = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.105))

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay(view.bounds) }

        /// At most one frame on the GPU at a time: if a frame is slow, newer requests wait for it and are merged
        /// into one, instead of piling up behind it (a pile of slow frames can stall the Mac's screen).
        private var inFlight = false
        private var pending = false

        func draw(in view: MTKView) {
            if inFlight { pending = true; return }
            guard let drawable = view.currentDrawable, let queue, let cb = queue.makeCommandBuffer() else { return }
            inFlight = true
            cb.addCompletedHandler { [weak self, weak view] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.inFlight = false
                    if self.pending, let view { self.pending = false; view.setNeedsDisplay(view.bounds) }
                }
            }
            let ds = view.drawableSize
            let scale = view.bounds.width > 0 ? ds.width / view.bounds.width : 1
            let full = CGRect(origin: .zero, size: ds)
            var composed = bg.cropped(to: full)
            // destination rect in drawable pixels, Core Image (bottom-left) coordinates
            let r = CGRect(x: rect.minX * scale, y: (view.bounds.height - rect.maxY) * scale, width: rect.width * scale, height: rect.height * scale)
            func place(_ img: CIImage) -> CIImage {
                let e = img.extent
                guard e.width > 0, e.height > 0 else { return img }
                let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
                    .concatenating(CGAffineTransform(scaleX: r.width / e.width, y: r.height / e.height))
                    .concatenating(CGAffineTransform(translationX: r.minX, y: r.minY))
                // real pixels only when the user zoomed past 150 % on purpose; Fit and stand-in previews are always smooth
                let sampled = (peep && !preview && (r.width / e.width) > 1.5) ? img.samplingNearest() : img.samplingLinear()
                return sampled.transformed(by: t)
            }
            if var img = image {
                if clipping { img = clipWarnings(img) }
                var shown = place(img).cropped(to: r)
                if let b = before {
                    let pb = place(b).cropped(to: r)
                    if split {
                        // Everything left of the divider is "before", right of it "after", wherever the photo is panned.
                        let left = CGRect(x: 0, y: 0, width: max(0, splitX * scale), height: ds.height).intersection(r)
                        if !left.isEmpty { shown = pb.cropped(to: left).composited(over: shown) }
                    } else { shown = pb }
                }
                composed = shown.composited(over: composed)
            }
            let dest = CIRenderDestination(width: Int(ds.width), height: Int(ds.height), pixelFormat: view.colorPixelFormat, commandBuffer: cb) { drawable.texture }
            dest.colorSpace = view.colorspace
            _ = try? Engine.shared.context.startTask(toRender: composed.cropped(to: full), to: dest)
            cb.present(drawable)
            cb.commit()
        }

        /// Blue for clipped shadows, red for clipped highlights.
        private static let clipKernel: CIColorKernel? = {
            let kernel = """
            kernel vec4 clip(__sample s) {
                float mx = max(max(s.r, s.g), s.b);
                float mn = min(min(s.r, s.g), s.b);
                if (mx >= 0.996) return vec4(1.0, 0.0, 0.0, 1.0);
                if (mn <= 0.002) return vec4(0.0, 0.25, 1.0, 1.0);
                return s;
            }
            """
            return try? CIColorKernel(source: kernel)
        }()
        private func clipWarnings(_ img: CIImage) -> CIImage {
            guard let k = Coordinator.clipKernel else { return img }
            let srgb = img.applyingFilter("CILinearToSRGBToneCurve")
            return (k.apply(extent: srgb.extent, arguments: [srgb]) ?? srgb).applyingFilter("CISRGBToneCurveToLinear")
        }
    }
}

/// The develop canvas: image + interactive overlays for crop, masks, spots and the WB picker.
struct DevelopCanvas: View {
    @EnvironmentObject var state: AppState
    @State private var drag: DragKind = .none
    @State private var dragStart = CGPoint.zero
    @State private var startSettings = DevelopSettings()
    @State private var startPan = CGPoint.zero
    @State private var hover: CGPoint?
    @State private var monitor: Any?

    enum DragKind: Equatable { case none, pan, cropMove, cropHandle(Int), rotate(Double), maskCenter, maskRX, maskRY, maskRotate, linP0, linP1, linMove, brush, spotNew, spotDest(UUID), spotSrc(UUID) }

    var body: some View {
        GeometryReader { geo in
            let rect = imageRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                MetalImageView(image: state.displayImage, before: (state.before || state.split) ? state.beforeImage : nil,
                               split: state.split, imageRect: rect, clipping: state.clipping,
                               hdr: state.settings.effective.hdr && AppState.screenHasHDR,
                               splitX: geo.size.width * state.splitPos, preview: state.displayIsPreview, peep: state.zoom != nil)
                overlay(rect: rect)
                    .allowsHitTesting(false)
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { g in changed(g, rect: rect, size: geo.size) }
                        .onEnded { g in ended(g, rect: rect) })
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            hover = p; state.canvasHover = p
                            if state.zoom != nil && state.tool == .none && drag == .none { NSCursor.openHand.set() }
                        case .ended:
                            hover = nil; state.canvasHover = nil
                            NSCursor.arrow.set()
                        }
                    }
                if state.loading {
                    ProgressView().controlSize(.small).padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                if state.before && !state.split {
                    Text("Before").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.6))).padding(10)
                }
                if state.split {
                    SplitDivider(width: geo.size.width, height: geo.size.height)
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) { ZoomPad().padding(10) }
            .onChange(of: geo.size) { _, _ in state.scheduleRender() }
        }
        .background(Theme.bg)
        .onAppear { installMonitor() }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    }

    /// Trackpad pinch and ⌘-scroll (or a mouse wheel) zoom at the cursor; two-finger scroll pans.
    @MainActor func installMonitor() {
        guard monitor == nil else { return }
        let st = state
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { e in
          MainActor.assumeIsolated { () -> NSEvent? in
            guard st.module == .develop, st.tool != .crop, let h = st.canvasHover,
                  e.window == NSApp.keyWindow, NSApp.modalWindow == nil else { return e }
            if e.type == .magnify {
                st.zoomBy(max(0.5, min(2, 1 + Double(e.magnification))), anchor: h)
                return nil
            }
            let dy = Double(e.scrollingDeltaY), dx = Double(e.scrollingDeltaX)
            if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option) || !e.hasPreciseScrollingDeltas {
                guard dy != 0 else { return nil }
                let f = e.hasPreciseScrollingDeltas ? exp(dy * 0.01) : pow(1.12, dy)
                st.zoomBy(f, anchor: h)
                return nil
            }
            if st.zoom != nil { st.panBy(dx: dx, dy: dy); return nil }
            return e
          }
        }
    }

    // MARK: layout
    func imageRect(in size: CGSize) -> CGRect {
        let out = state.outputSize
        guard out.width > 0, out.height > 0, size.width > 20, size.height > 20 else { return .zero }
        let pad: CGFloat = state.tool == .crop ? 40 : 16
        let s = min((size.width - pad * 2) / out.width, (size.height - pad * 2) / out.height)
        // Remember the view size and the "fit" zoom for zoom in / out (plain values, no redraw).
        let o = state.outputOriginalSize
        state.canvasSize = size
        if o.width > 0 { state.fitZoom = out.width * s / o.width }
        if let z = state.zoom, state.active != nil {
            // z = 1 → one original pixel per screen point
            let w = o.width * z, h = o.height * z
            let pn = state.clampPan(state.pan, zoom: z)
            var x = size.width / 2 - pn.x * w, y = size.height / 2 - pn.y * h
            if w <= size.width { x = (size.width - w) / 2 }
            if h <= size.height { y = (size.height - h) / 2 }
            return CGRect(x: x, y: y, width: w, height: h)
        }
        let w = out.width * s, h = out.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// view point → output-normalised
    func norm(_ p: CGPoint, _ r: CGRect) -> CGPoint { CGPoint(x: (p.x - r.minX) / max(r.width, 1), y: (p.y - r.minY) / max(r.height, 1)) }
    func view(_ n: CGPoint, _ r: CGRect) -> CGPoint { CGPoint(x: r.minX + n.x * r.width, y: r.minY + n.y * r.height) }
    func srcToView(_ s: CGPoint, _ r: CGRect) -> CGPoint { view(state.geometry?.srcToOut(s) ?? s, r) }
    func viewToSrc(_ p: CGPoint, _ r: CGRect) -> CGPoint { state.geometry?.outToSrc(norm(p, r)) ?? norm(p, r) }
    var srcW: Double { Double(state.proxy?.extent.width ?? 1) }
    var srcH: Double { Double(state.proxy?.extent.height ?? 1) }
    /// view points per source pixel-unit (width-normalised radius → points)
    func radiusToView(_ r: Double, _ rect: CGRect) -> Double {
        guard let g = state.geometry else { return r * rect.width }
        let a = g.srcToOut(CGPoint(x: 0.5, y: 0.5)), b = g.srcToOut(CGPoint(x: 0.5 + r, y: 0.5))
        return hypot((b.x - a.x) * rect.width, (b.y - a.y) * rect.height)
    }

    var selectedMask: Mask? { state.settings.masks.first { $0.id == state.selectedMask } }

    // MARK: overlays
    @ViewBuilder func overlay(rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            if state.tool == .crop { cropOverlay(rect) }
            if state.tool == .mask, let m = selectedMask, !m.hidden { maskOverlay(m, rect) }
            if state.tool == .spot { spotOverlay(rect) }
            if let ppl = state.peoplePicker {
                ForEach(ppl) { p in
                    let a = srcToView(CGPoint(x: p.box.minX, y: p.box.minY), rect), b = srcToView(CGPoint(x: p.box.maxX, y: p.box.maxY), rect)
                    let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                    Rectangle().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    Text("Person \(p.number)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.accent))
                        .offset(x: r.minX + 4, y: r.minY + 4)
                }
            }
            if let h = hover, rect.contains(h) {
                if state.tool == .mask, selectedMask?.kind == .brush {
                    let r = radiusToView(state.brushSize, rect)
                    Circle().stroke(Color.white.opacity(0.85), lineWidth: 1)
                        .frame(width: r * 2, height: r * 2).position(h)
                    Circle().stroke(Color.white.opacity(0.35), lineWidth: 1)
                        .frame(width: r * 2 * state.brushFlow, height: r * 2 * state.brushFlow).position(h)
                } else if state.tool == .spot {
                    let r = radiusToView(state.spotSize, rect)
                    Circle().stroke(Color.white.opacity(0.8), lineWidth: 1).frame(width: r * 2, height: r * 2).position(h)
                } else if state.tool == .wb {
                    Image(systemName: "eyedropper").font(.system(size: 18)).foregroundStyle(.white).shadow(radius: 2)
                        .position(x: h.x + 9, y: h.y - 9)
                }
            }
        }
    }

    func cropOverlay(_ rect: CGRect) -> some View {
        let c = state.settings.crop
        let cr = CGRect(x: rect.minX + c.x * rect.width, y: rect.minY + c.y * rect.height, width: c.w * rect.width, height: c.h * rect.height)
        return ZStack(alignment: .topLeading) {
            Path { p in p.addRect(rect); p.addRect(cr) }.fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Path { p in
                for i in 1...2 {
                    let fx = cr.minX + cr.width * Double(i) / 3, fy = cr.minY + cr.height * Double(i) / 3
                    p.move(to: CGPoint(x: fx, y: cr.minY)); p.addLine(to: CGPoint(x: fx, y: cr.maxY))
                    p.move(to: CGPoint(x: cr.minX, y: fy)); p.addLine(to: CGPoint(x: cr.maxX, y: fy))
                }
            }.stroke(Color.white.opacity(0.45), lineWidth: 0.7)
            Rectangle().stroke(Color.white, lineWidth: 1.2).frame(width: cr.width, height: cr.height).offset(x: cr.minX, y: cr.minY)
            ForEach(0..<8, id: \.self) { i in
                let p = handlePoint(i, cr)
                Rectangle().fill(Color.white).frame(width: i < 4 ? 11 : 8, height: i < 4 ? 11 : 8).position(p)
            }
        }
    }
    /// 0 TL, 1 TR, 2 BR, 3 BL, 4 T, 5 R, 6 B, 7 L
    func handlePoint(_ i: Int, _ r: CGRect) -> CGPoint {
        switch i {
        case 0: return CGPoint(x: r.minX, y: r.minY)
        case 1: return CGPoint(x: r.maxX, y: r.minY)
        case 2: return CGPoint(x: r.maxX, y: r.maxY)
        case 3: return CGPoint(x: r.minX, y: r.maxY)
        case 4: return CGPoint(x: r.midX, y: r.minY)
        case 5: return CGPoint(x: r.maxX, y: r.midY)
        case 6: return CGPoint(x: r.midX, y: r.maxY)
        default: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    func radialPoints(_ m: Mask, scale: Double = 1) -> [CGPoint] {
        // ellipse in source space: rx, ry are fractions of source width
        let a = m.angle * .pi / 180
        return (0...72).map { i in
            let t = Double(i) / 72 * 2 * .pi
            let ex = cos(t) * m.rx * scale * srcW, ey = sin(t) * m.ry * scale * srcW
            let px = ex * cos(a) - ey * sin(a), py = ex * sin(a) + ey * cos(a)   // CI (y up)
            return CGPoint(x: m.cx + px / srcW, y: m.cy - py / srcH)
        }
    }
    func radialHandle(_ m: Mask, _ which: Int) -> CGPoint {
        let a = m.angle * .pi / 180
        let (ex, ey): (Double, Double) = which == 0 ? (m.rx * srcW, 0) : (0, m.ry * srcW)
        let px = ex * cos(a) - ey * sin(a), py = ex * sin(a) + ey * cos(a)
        return CGPoint(x: m.cx + px / srcW, y: m.cy - py / srcH)
    }

    func maskOverlay(_ m: Mask, _ rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            switch m.kind {
            case .radial:
                let pts = radialPoints(m).map { srcToView($0, rect) }
                let inner = radialPoints(m, scale: max(0.02, 1 - m.feather / 100)).map { srcToView($0, rect) }
                Path { p in p.addLines(pts); p.closeSubpath() }.stroke(Color.white, lineWidth: 1.2)
                Path { p in p.addLines(inner); p.closeSubpath() }.stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                pin(srcToView(CGPoint(x: m.cx, y: m.cy), rect), big: true)
                pin(srcToView(radialHandle(m, 0), rect))
                pin(srcToView(radialHandle(m, 1), rect))
            case .linear:
                let a = srcToView(CGPoint(x: m.x0, y: m.y0), rect), b = srcToView(CGPoint(x: m.x1, y: m.y1), rect)
                let dx = b.x - a.x, dy = b.y - a.y, len = max(1, hypot(dx, dy))
                let nx = -dy / len * 3000, ny = dx / len * 3000
                Path { p in
                    p.move(to: CGPoint(x: a.x - nx, y: a.y - ny)); p.addLine(to: CGPoint(x: a.x + nx, y: a.y + ny))
                }.stroke(Color.white, lineWidth: 1.2)
                Path { p in
                    p.move(to: CGPoint(x: b.x - nx, y: b.y - ny)); p.addLine(to: CGPoint(x: b.x + nx, y: b.y + ny))
                }.stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                Path { p in p.move(to: a); p.addLine(to: b) }.stroke(Color.white.opacity(0.5), lineWidth: 1)
                pin(a, big: true); pin(b)
            default:
                EmptyView()
            }
        }
    }
    func pin(_ p: CGPoint, big: Bool = false) -> some View {
        Circle().fill(big ? Theme.accent : Color.white).frame(width: big ? 12 : 9, height: big ? 12 : 9)
            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1)).position(p)
    }

    func spotOverlay(_ rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(state.settings.spots) { sp in
                let d = srcToView(CGPoint(x: sp.x, y: sp.y), rect), s = srcToView(CGPoint(x: sp.sx, y: sp.sy), rect)
                let r = radiusToView(sp.r, rect)
                let sel = sp.id == state.selectedSpot
                Path { p in p.move(to: s); p.addLine(to: d) }.stroke(Color.white.opacity(sel ? 0.7 : 0.3), lineWidth: 1)
                Circle().stroke(sel ? Color.white : Color.white.opacity(0.55), lineWidth: sel ? 1.6 : 1).frame(width: r * 2, height: r * 2).position(d)
                Circle().stroke(Color.white.opacity(sel ? 0.6 : 0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: r * 2, height: r * 2).position(s)
            }
        }
    }

    // MARK: interaction
    func changed(_ g: DragGesture.Value, rect: CGRect, size: CGSize) {
        let p = g.location
        if drag == .none {
            begin(at: g.startLocation, rect: rect)
        }
        let n = norm(p, rect), n0 = norm(g.startLocation, rect)
        let dn = CGPoint(x: n.x - n0.x, y: n.y - n0.y)
        switch drag {
        case .pan:
            guard let z = state.zoom else { return }
            NSCursor.closedHand.set()
            state.pan = state.clampPan(CGPoint(x: startPan.x - g.translation.width / max(rect.width, 1),
                                               y: startPan.y - g.translation.height / max(rect.height, 1)), zoom: z)
        case .cropMove:
            var c = startSettings.crop
            c.x = min(max(0, c.x + dn.x), 1 - c.w); c.y = min(max(0, c.y + dn.y), 1 - c.h)
            state.settings.crop = c
        case .cropHandle(let i):
            state.settings.crop = resizeCrop(startSettings.crop, handle: i, to: n)
        case .rotate(let a0):
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let a1 = atan2(p.y - c.y, p.x - c.x) * 180 / .pi
            var a = startSettings.angle + (a1 - a0)
            a = min(45, max(-45, a))
            state.settings.angle = (a * 10).rounded() / 10
        case .maskCenter:
            let s0 = viewToSrc(g.startLocation, rect), s1 = viewToSrc(p, rect)
            state.updateMask(state.selectedMask) { m in
                guard let o = startSettings.masks.first(where: { $0.id == m.id }) else { return }
                if m.kind == .radial { m.cx = o.cx + s1.x - s0.x; m.cy = o.cy + s1.y - s0.y }
            }
        case .maskRX, .maskRY:
            let s1 = viewToSrc(p, rect)
            state.updateMask(state.selectedMask) { m in
                let dx = (s1.x - m.cx) * srcW, dy = -(s1.y - m.cy) * srcH
                let a = m.angle * .pi / 180
                let ux = dx * cos(a) + dy * sin(a), uy = -dx * sin(a) + dy * cos(a)
                if drag == .maskRX { m.rx = max(0.005, abs(ux) / srcW) } else { m.ry = max(0.005, abs(uy) / srcW) }
            }
        case .maskRotate:
            let s1 = viewToSrc(p, rect)
            state.updateMask(state.selectedMask) { m in
                let dx = (s1.x - m.cx) * srcW, dy = -(s1.y - m.cy) * srcH
                m.angle = atan2(dy, dx) * 180 / .pi
            }
        case .linP0, .linP1, .linMove:
            let s0 = viewToSrc(g.startLocation, rect), s1 = viewToSrc(p, rect)
            state.updateMask(state.selectedMask) { m in
                guard let o = startSettings.masks.first(where: { $0.id == m.id }) else { return }
                if drag == .linP0 { m.x0 = s1.x; m.y0 = s1.y }
                else if drag == .linP1 { m.x1 = s1.x; m.y1 = s1.y }
                else { let dx = s1.x - s0.x, dy = s1.y - s0.y; m.x0 = o.x0 + dx; m.y0 = o.y0 + dy; m.x1 = o.x1 + dx; m.y1 = o.y1 + dy }
            }
        case .brush:
            let s = viewToSrc(p, rect)
            state.updateMask(state.selectedMask) { m in
                if let last = m.dabs.last, hypot((last.x - s.x) * srcW, (last.y - s.y) * srcH) < state.brushSize * srcW * 0.25 { return }
                m.dabs.append(BrushDab(x: s.x, y: s.y, r: state.brushSize, flow: state.brushFlow, erase: state.brushErase || NSEvent.modifierFlags.contains(.option)))
            }
        case .spotDest(let id), .spotSrc(let id):
            let s0 = viewToSrc(g.startLocation, rect), s1 = viewToSrc(p, rect)
            guard let o = startSettings.spots.first(where: { $0.id == id }), let i = state.settings.spots.firstIndex(where: { $0.id == id }) else { return }
            if case .spotDest = drag { state.settings.spots[i].x = o.x + s1.x - s0.x; state.settings.spots[i].y = o.y + s1.y - s0.y }
            else { state.settings.spots[i].sx = o.sx + s1.x - s0.x; state.settings.spots[i].sy = o.sy + s1.y - s0.y }
        case .spotNew, .none:
            break
        }
    }

    func begin(at p: CGPoint, rect: CGRect) {
        startSettings = state.settings
        startPan = state.zoom.map { state.clampPan(state.pan, zoom: $0) } ?? state.pan
        dragStart = p
        let near: (CGPoint, Double) -> Bool = { q, d in hypot(q.x - p.x, q.y - p.y) < d }
        switch state.tool {
        case .crop:
            let c = state.settings.crop
            let cr = CGRect(x: rect.minX + c.x * rect.width, y: rect.minY + c.y * rect.height, width: c.w * rect.width, height: c.h * rect.height)
            if let i = (0..<8).first(where: { near(handlePoint($0, cr), 12) }) { drag = .cropHandle(i) }
            else if cr.contains(p) { drag = .cropMove }
            else { drag = .rotate(atan2(p.y - rect.midY, p.x - rect.midX) * 180 / .pi) }
        case .mask:
            guard let m = selectedMask else { drag = .pan; return }
            switch m.kind {
            case .radial:
                if near(srcToView(radialHandle(m, 0), rect), 10) { drag = NSEvent.modifierFlags.contains(.shift) ? .maskRotate : .maskRX }
                else if near(srcToView(radialHandle(m, 1), rect), 10) { drag = NSEvent.modifierFlags.contains(.shift) ? .maskRotate : .maskRY }
                else { drag = .maskCenter }
            case .linear:
                if near(srcToView(CGPoint(x: m.x0, y: m.y0), rect), 11) { drag = .linP0 }
                else if near(srcToView(CGPoint(x: m.x1, y: m.y1), rect), 11) { drag = .linP1 }
                else { drag = .linMove }
            case .brush: drag = .brush
            default: drag = .pan
            }
        case .spot:
            for sp in state.settings.spots.reversed() {
                let r = max(8, radiusToView(sp.r, rect))
                if near(srcToView(CGPoint(x: sp.x, y: sp.y), rect), r) { drag = .spotDest(sp.id); state.selectedSpot = sp.id; return }
                if near(srcToView(CGPoint(x: sp.sx, y: sp.sy), rect), r) { drag = .spotSrc(sp.id); state.selectedSpot = sp.id; return }
            }
            drag = .spotNew
        case .wb: drag = .spotNew
        case .none: drag = .pan
        }
    }

    func ended(_ g: DragGesture.Value, rect: CGRect) {
        let moved = hypot(g.translation.width, g.translation.height) > 3
        let kind = drag
        drag = .none
        switch kind {
        case .pan:
            // A click toggles between fit and the zoom last chosen (remembered, e.g. 39 % stays 39 %).
            if !moved && rect.contains(g.location) { state.clickZoom(at: g.location) }
            if state.zoom != nil { NSCursor.openHand.set() }
        case .cropMove, .cropHandle, .rotate:
            break   // committed when the crop tool closes
        case .maskCenter, .maskRX, .maskRY, .maskRotate, .linP0, .linP1, .linMove:
            if moved { state.commit("Edit \(selectedMask?.name ?? "Mask")") }
        case .brush:
            state.commit("Brush stroke")
        case .spotDest, .spotSrc:
            if moved { state.commit("Move Spot") }
        case .spotNew:
            guard rect.contains(g.location) else { return }
            let s = viewToSrc(g.location, rect)
            if state.tool == .wb { state.pickWhiteBalance(atSource: s); return }
            addSpot(at: s, drag: moved ? viewToSrc(g.startLocation, rect) : nil)
        case .none:
            break
        }
    }

    func addSpot(at s: CGPoint, drag from: CGPoint?) {
        let r = state.spotSize
        var sp: Spot
        if let from {
            // dragged: start = destination, end = source
            sp = Spot(x: from.x, y: from.y, sx: s.x, sy: s.y, r: r)
        } else {
            // automatic source: try nearby positions, pick the one inside the frame
            let off = r * 2.6
            let cands = [(off, 0.0), (-off, 0.0), (0.0, off), (0.0, -off), (off, off), (-off, -off)]
            let ok = cands.first { c in
                let x = s.x + c.0, y = s.y + c.1 * srcW / srcH
                return x - r > 0 && x + r < 1 && y - r * srcW / srcH > 0 && y + r * srcW / srcH < 1
            } ?? (off, 0)
            sp = Spot(x: s.x, y: s.y, sx: s.x + ok.0, sy: s.y + ok.1 * srcW / srcH, r: r)
        }
        sp.heal = state.spotHeal
        state.settings.spots.append(sp)
        state.selectedSpot = sp.id
        state.commit("Spot Removal")
    }

    func resizeCrop(_ c0: CropRect, handle i: Int, to n: CGPoint) -> CropRect {
        var l = c0.x, t = c0.y, r = c0.x + c0.w, b = c0.y + c0.h
        let px = min(1, max(0, n.x)), py = min(1, max(0, n.y))
        switch i {
        case 0: l = px; t = py
        case 1: r = px; t = py
        case 2: r = px; b = py
        case 3: l = px; b = py
        case 4: t = py
        case 5: r = px
        case 6: b = py
        default: l = px
        }
        let minS = 0.03
        if r - l < minS { if [0, 3, 7].contains(i) { l = r - minS } else { r = l + minS } }
        if b - t < minS { if [0, 1, 4].contains(i) { t = b - minS } else { b = t + minS } }
        var c = CropRect(x: l, y: t, w: r - l, h: b - t)
        if let ratio = state.cropRatio {
            // keep aspect: ratio is width/height in pixels → in normalised units
            let W = state.frameSize.width, H = state.frameSize.height
            let k = ratio * H / W        // normalised w / h
            let anchorX = [0, 3, 7].contains(i) ? r : (i == 4 || i == 6 ? (l + r) / 2 : l)
            let anchorY = [0, 1, 4].contains(i) ? b : (i == 5 || i == 7 ? (t + b) / 2 : t)
            var w = c.w, h = c.h
            if i == 4 || i == 6 { w = h * k } else if i == 5 || i == 7 { h = w / k } else { if w / h > k { h = w / k } else { w = h * k } }
            // fit inside the frame
            let maxW: Double, maxH: Double
            switch i {
            case 4, 6: maxW = 2 * min(anchorX, 1 - anchorX); maxH = [4].contains(i) ? anchorY : 1 - anchorY
            case 5, 7: maxH = 2 * min(anchorY, 1 - anchorY); maxW = i == 7 ? anchorX : 1 - anchorX
            default: maxW = [0, 3].contains(i) ? anchorX : 1 - anchorX; maxH = [0, 1].contains(i) ? anchorY : 1 - anchorY
            }
            let s = min(1, maxW / max(w, 1e-6), maxH / max(h, 1e-6)); w *= s; h *= s
            let x: Double, y: Double
            switch i {
            case 4, 6: x = anchorX - w / 2
            case 0, 3, 7: x = anchorX - w
            default: x = anchorX
            }
            switch i {
            case 5, 7: y = anchorY - h / 2
            case 0, 1, 4: y = anchorY - h
            default: y = anchorY
            }
            c = CropRect(x: x, y: y, w: w, h: h)
        }
        return c
    }
}

/// Floating zoom controls on the photo: − / percentage / + and Fit.
struct ZoomPad: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 2) {
            Button { state.zoomBy(1 / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .help("Zoom out (⌘−)").disabled(state.zoom == nil)
            Menu {
                Button("Fit") { state.setZoom(nil) }
                ForEach([0.25, 0.5, 1.0, 2.0, 4.0, 8.0], id: \.self) { z in Button("\(Int(z * 100)) %") { state.setZoom(z) } }
            } label: {
                Text(state.zoom.map { "\(Int(($0 * 100).rounded())) %" } ?? "Fit").font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(minWidth: 46)
            Button { state.zoomBy(1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .help("Zoom in (⌘+) – or pinch / ⌘-scroll on the photo")
            if state.zoom != nil {
                Divider().frame(height: 14)
                Button { state.setZoom(nil) } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }.help("Fit (⌘0)")
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.7))
        .opacity(state.tool == .crop ? 0 : 1)
    }
}

/// The before / after divider: fixed to the frame, drag it left or right.
/// Left of it shows the photo before editing, right of it after. Pan or zoom the photo underneath to compare any spot.
struct SplitDivider: View {
    @EnvironmentObject var state: AppState
    let width: CGFloat
    let height: CGFloat
    @State private var start: Double?

    var body: some View {
        let x = width * state.splitPos
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.white.opacity(0.9)).frame(width: 1.5, height: height)
                .shadow(color: .black.opacity(0.5), radius: 1.5)
                .offset(x: x - 0.75)
                .allowsHitTesting(false)
            label("Before").offset(x: max(8, x - 70), y: 10).opacity(state.splitPos > 0.08 ? 1 : 0)
            label("After").offset(x: min(width - 52, x + 10), y: 10).opacity(state.splitPos < 0.92 ? 1 : 0)
            // grab area along the whole line, with a round knob in the middle
            Color.clear.frame(width: 26, height: height).contentShape(Rectangle())
                .overlay {
                    ZStack {
                        Circle().fill(.white).frame(width: 30, height: 30).shadow(color: .black.opacity(0.4), radius: 3)
                        Image(systemName: "arrow.left.and.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.black.opacity(0.75))
                    }
                }
                .offset(x: x - 13)
                .onHover { h in if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if start == nil { start = state.splitPos }
                        state.splitPos = min(1, max(0, (start ?? 0.5) + g.translation.width / max(width, 1)))
                    }
                    .onEnded { _ in start = nil })
                .help("Drag left or right to compare before and after")
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
    func label(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.6)))
            .allowsHitTesting(false)
    }
}
