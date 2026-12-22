import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import Metal

/// Live per-clip look (grade, input colour, motion). The compositor reads it on every frame, so colour
/// wheels and motion sliders update the picture without rebuilding the timeline.
final class LiveStore {
    struct Entry { var grade: Grade; var input: ColorInput; var motion: Motion; var rotation: Int }
    static let shared = LiveStore()
    private var map: [UUID: Entry] = [:]
    private let lock = NSLock()
    func set(_ id: UUID, _ e: Entry) { lock.lock(); map[id] = e; lock.unlock() }
    func get(_ id: UUID) -> Entry? { lock.lock(); defer { lock.unlock() }; return map[id] }
}

/// One clip as it is drawn inside a layer.
struct RenderSource {
    let trackID: CMPersistentTrackID
    let clipID: UUID
    let entry: LiveStore.Entry      // values at build time (used if the live store has none)
}

struct LayerSpec {
    var a: RenderSource
    var b: RenderSource? = nil
    var transition: TransitionKind? = nil
    var tStart: CMTime = .zero
    var tEnd: CMTime = .zero
}

final class FFInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let layers: [LayerSpec]
    let sequenceSize: CGSize

    init(range: CMTimeRange, layers: [LayerSpec], sequenceSize: CGSize) {
        timeRange = range
        self.layers = layers
        self.sequenceSize = sequenceSize
        var ids: [CMPersistentTrackID] = []
        for l in layers { ids.append(l.a.trackID); if let b = l.b { ids.append(b.trackID) } }
        requiredSourceTrackIDs = ids.isEmpty ? nil : Array(Set(ids)).map { NSNumber(value: $0) }
        super.init()
    }
}

/// Draws every frame: decode → orient (portrait) → fit → motion → colour grade (3-D LUT) → transitions → stack tracks.
/// Colour management is off on purpose: log footage must reach the LUT as the camera recorded it.
class FFCompositor: NSObject, AVVideoCompositing {
    static let ciContext: CIContext = {
        let opts: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                            .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false]
        // virtual Macs without a usable GPU (build servers) crash loading Metal kernels: render in software there
        if FF.safeUI { var o = opts; o[.useSoftwareRenderer] = true; return CIContext(options: o) }
        if let dev = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: dev, options: opts) }
        return CIContext(options: opts)
    }()
    private let queue = DispatchQueue(label: "filmfang.compositor", qos: .userInteractive)
    private var context: AVVideoCompositionRenderContext?
    private var cubeFilters: [Int: CIFilter] = [:]

    let supportsWideColorSourceFrames = true
    let supportsHDRSourceFrames = true

    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                                                     kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_64RGBAHalf, kCVPixelFormatType_32BGRA],
         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
    }
    /// Preview frames are 8-bit (fast on a MacBook Air); export uses the 16-bit subclass below.
    class var outputFormat: OSType { kCVPixelFormatType_32BGRA }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: type(of: self).outputFormat,
         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        queue.sync { context = newRenderContext }
    }
    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [weak self] in
            guard let self else { request.finishCancelledRequest(); return }
            autoreleasepool { self.render(request) }
        }
    }
    func cancelAllPendingVideoCompositionRequests() {}

    private func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let out = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "Filmfang", code: 1, userInfo: [NSLocalizedDescriptionKey: "No output buffer"])); return
        }
        let size = request.renderContext.size
        let e = CGRect(origin: .zero, size: size)
        var img = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: e)
        if let ins = request.videoCompositionInstruction as? FFInstruction {
            let scale = size.width / max(1, ins.sequenceSize.width)
            let now = request.compositionTime
            for layer in ins.layers {
                guard var li = draw(layer.a, request, ins.sequenceSize, scale, e) else { continue }
                if let bs = layer.b, let kind = layer.transition {
                    let bi = draw(bs, request, ins.sequenceSize, scale, e) ?? CIImage(color: .clear).cropped(to: e)
                    let span = (layer.tEnd - layer.tStart).seconds
                    let t = span > 0 ? (now - layer.tStart).seconds / span : 1
                    li = TransitionRenderer.render(kind, a: li, b: bi, t: t, extent: e)
                }
                img = li.composited(over: img)
            }
        }
        FFCompositor.ciContext.render(img.cropped(to: e), to: out, bounds: e, colorSpace: nil)
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        request.finish(withComposedVideoFrame: out)
    }

    private func draw(_ src: RenderSource, _ request: AVAsynchronousVideoCompositionRequest, _ seq: CGSize, _ scale: CGFloat, _ e: CGRect) -> CIImage? {
        guard let pb = request.sourceFrame(byTrackID: src.trackID) else { return nil }
        let live = LiveStore.shared.get(src.clipID) ?? src.entry
        var im = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
        im = FFCompositor.place(im, rotation: live.rotation, motion: live.motion, sequence: seq, scale: scale, extent: e)
        if let cube = ColorEngine.cubeData(live.grade, input: live.input) {
            im = applyCube(im, cube, key: ColorEngine.cacheKey(live.grade, input: live.input, dim: ColorEngine.lutDim))
        }
        if live.motion.opacity < 100 {
            im = im.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, live.motion.opacity) / 100))])
        }
        return im.cropped(to: e)
    }

    private func applyCube(_ im: CIImage, _ cube: Data, key: Int) -> CIImage {
        let f: CIFilter
        if let c = cubeFilters[key] { f = c } else {
            f = CIFilter(name: "CIColorCube")!
            f.setValue(ColorEngine.lutDim, forKey: "inputCubeDimension")
            f.setValue(cube, forKey: "inputCubeData")
            if cubeFilters.count > 32 { cubeFilters.removeAll() }
            cubeFilters[key] = f
        }
        f.setValue(im, forKey: kCIInputImageKey)
        return f.outputImage ?? im
    }

    /// Rotates a decoded frame upright (portrait clips), fits it in the sequence frame and applies Motion.
    static func place(_ input: CIImage, rotation: Int, motion: Motion, sequence seq: CGSize, scale: CGFloat, extent e: CGRect) -> CIImage {
        var im = input
        if rotation != 0 {
            im = im.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(rotation) * .pi / 180))
            im = im.transformed(by: CGAffineTransform(translationX: -im.extent.minX, y: -im.extent.minY))
        }
        let w = max(1, im.extent.width), h = max(1, im.extent.height)
        let fit = min(seq.width / w, seq.height / h)
        let s = fit * scale * CGFloat(motion.scale / 100)
        let c = CGPoint(x: e.midX + CGFloat(motion.x) * scale, y: e.midY + CGFloat(motion.y) * scale)
        var t = CGAffineTransform(translationX: c.x, y: c.y)
        if motion.rotation != 0 { t = t.rotated(by: -CGFloat(motion.rotation) * .pi / 180) }
        t = t.scaledBy(x: s, y: s).translatedBy(x: -w / 2, y: -h / 2)
        return im.transformed(by: t)
    }
}

/// Export compositor: 16-bit half-float frames end to end, so 10/12-bit footage and ProRes masters keep every shade.
final class FFCompositorHQ: FFCompositor {
    override class var outputFormat: OSType { kCVPixelFormatType_64RGBAHalf }
}
