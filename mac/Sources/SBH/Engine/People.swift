import Foundation
import CoreImage
import CoreVideo
import Vision
import AppKit
import UniformTypeIdentifiers

/// One person found in a photo, for the People mask picker.
struct PersonInfo: Identifiable {
    let number: Int          // 1-based, left to right
    let box: CGRect          // 0…1 of the source image, top-left origin
    let hasFace: Bool
    let thumb: NSImage?
    var id: Int { number }
}

/// Everything the People masks need from one photo: each person's own mask and face landmarks.
/// Bitmaps are top-down (row 0 = top), the size of the analysed image.
final class PeopleAnalysis {
    struct Person {
        var mask: [UInt8]
        var box: CGRect                 // pixels, top-left origin
        var face: VNFaceObservation?
    }
    let w: Int, h: Int
    let rgba: [UInt8]
    let image: CGImage
    var persons: [Person] = []
    init(w: Int, h: Int, rgba: [UInt8], image: CGImage) { self.w = w; self.h = h; self.rgba = rgba; self.image = image }
}

extension Engine {
    private static let peopleLock = NSLock()
    nonisolated(unsafe) private static var peopleCache: (key: String, analysis: PeopleAnalysis)?

    /// Finds each person (up to 4, Apple's on-device limit) and their faces. Cached per photo.
    func analyzePeople(_ src: CIImage, key: String) throws -> PeopleAnalysis {
        Engine.peopleLock.lock()
        if let c = Engine.peopleCache, c.key == key { Engine.peopleLock.unlock(); return c.analysis }
        Engine.peopleLock.unlock()

        let long = max(src.extent.width, src.extent.height)
        let k = min(1, 1536 / long)
        let small = src.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let cg = background.createCGImage(small, from: small.extent, format: .RGBA8, colorSpace: srgb) else { throw SBHError("Could not read the photo") }
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        let a = PeopleAnalysis(w: w, h: h, rgba: rgba, image: cg)

        let handler = VNImageRequestHandler(cgImage: cg)
        let inst = VNGeneratePersonInstanceMaskRequest()
        let faces = VNDetectFaceLandmarksRequest()
        try handler.perform([inst, faces])
        guard let obs = inst.results?.first, !obs.allInstances.isEmpty else { throw SBHError("No people found in this photo") }

        for i in obs.allInstances {
            guard let pb = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { continue }
            let m = Engine.readMask(pb, w: w, h: h)
            var minX = w, minY = h, maxX = -1, maxY = -1, n = 0
            for y in 0..<h {
                let row = y * w
                for x in 0..<w where m[row + x] > 127 {
                    n += 1
                    if x < minX { minX = x }; if x > maxX { maxX = x }
                    if y < minY { minY = y }; if y > maxY { maxY = y }
                }
            }
            guard n > w * h / 500 else { continue }        // ignore specks
            a.persons.append(.init(mask: m, box: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)))
        }
        guard !a.persons.isEmpty else { throw SBHError("No people found in this photo") }
        a.persons.sort { $0.box.midX < $1.box.midX }

        // Give each face to the person it sits on (the biggest face wins).
        for f in faces.results ?? [] {
            let r = VNImageRectForNormalizedRect(f.boundingBox, w, h)          // bottom-left origin
            let cx = min(w - 1, max(0, Int(r.midX))), cy = min(h - 1, max(0, h - 1 - Int(r.midY)))
            guard let best = a.persons.indices.max(by: { a.persons[$0].mask[cy * w + cx] < a.persons[$1].mask[cy * w + cx] }),
                  a.persons[best].mask[cy * w + cx] > 64 else { continue }
            if let old = a.persons[best].face, old.boundingBox.width >= f.boundingBox.width { continue }
            a.persons[best].face = f
        }

        Engine.peopleLock.lock(); Engine.peopleCache = (key, a); Engine.peopleLock.unlock()
        return a
    }

    /// The people in a photo, with a small picture of each, for the mask picker.
    func scanPeople(_ src: CIImage, key: String) throws -> [PersonInfo] {
        let a = try analyzePeople(src, key: key)
        return a.persons.enumerated().map { i, p in
            let pad = max(p.box.width, p.box.height) * 0.06
            let r = p.box.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: a.w, height: a.h))
            var thumb: NSImage?
            if let c = a.image.cropping(to: r.integral) {
                let s = 120 / max(r.width, r.height)
                thumb = NSImage(cgImage: c, size: NSSize(width: r.width * s, height: r.height * s))
            }
            let box = CGRect(x: p.box.minX / Double(a.w), y: p.box.minY / Double(a.h), width: p.box.width / Double(a.w), height: p.box.height / Double(a.h))
            return PersonInfo(number: i + 1, box: box, hasFace: p.face != nil, thumb: thumb)
        }
    }

    /// Builds a People mask for the chosen people (empty = everyone) and parts, and saves it as PNG.
    func makePeopleMask(from src: CIImage, key: String, people: [Int], parts: Set<PersonPart>, saveTo url: URL) throws {
        let a = try analyzePeople(src, key: key)
        let chosen = people.isEmpty ? Array(a.persons.indices) : people.map { $0 - 1 }.filter { a.persons.indices.contains($0) }
        guard !chosen.isEmpty else { throw SBHError("That person was not found") }
        let want: Set<PersonPart> = parts.isEmpty ? [PersonPart.entire] : parts
        var out = [UInt8](repeating: 0, count: a.w * a.h)
        for i in chosen {
            let m = Engine.personParts(a, a.persons[i], want)
            for j in 0..<out.count where m[j] > out[j] { out[j] = m[j] }
        }
        guard out.contains(where: { $0 > 32 }) else {
            throw SBHError(want.contains(where: \.needsFace) ? "No face was found for that person, so face parts can't be selected" : "Nothing was found for those parts")
        }
        try Engine.saveGray(out, w: a.w, h: a.h, to: url)
        forgetAIMask(url)
    }

    // MARK: - Parts

    private static func personParts(_ a: PeopleAnalysis, _ p: PeopleAnalysis.Person, _ parts: Set<PersonPart>) -> [UInt8] {
        let w = a.w, h = a.h, n = w * h
        let m = p.mask
        if parts.contains(.entire) { return m }

        var faceE = [UInt8](repeating: 0, count: n)
        var eyes = faceE, brows = faceE, lips = faceE, mouth = faceE
        var hairBoxBottom = Double.infinity       // bottom-left y above which hair can be
        var hairX: ClosedRange<Double> = 0...0
        if let f = p.face {
            let fb = VNImageRectForNormalizedRect(f.boundingBox, w, h)
            let size = CGSize(width: w, height: h)
            // Vision's face box runs from the brows to the chin: grow it up for the forehead.
            let ell = CGRect(x: fb.minX - fb.width * 0.08, y: fb.minY - fb.height * 0.04,
                             width: fb.width * 1.16, height: fb.height * 1.34)
            faceE = raster(w, h) { $0.fillEllipse(in: ell) }
            if let lm = f.landmarks {
                let line = max(2, fb.width * 0.025)
                eyes = raster(w, h) { c in
                    for r in [lm.leftEye, lm.rightEye].compactMap({ $0 }) {
                        let pts = r.pointsInImage(imageSize: size)
                        guard pts.count > 2 else { continue }
                        c.addLines(between: pts); c.closePath()
                        c.setLineWidth(line); c.setLineJoin(.round)
                        c.drawPath(using: .fillStroke)
                    }
                }
                brows = raster(w, h) { c in
                    for r in [lm.leftEyebrow, lm.rightEyebrow].compactMap({ $0 }) {
                        let pts = r.pointsInImage(imageSize: size)
                        guard pts.count > 1 else { continue }
                        c.addLines(between: pts)
                        c.setLineWidth(max(3, fb.height * 0.06)); c.setLineCap(.round); c.setLineJoin(.round)
                        c.strokePath()
                    }
                }
                lips = raster(w, h) { c in
                    if let r = lm.outerLips {
                        let pts = r.pointsInImage(imageSize: size)
                        if pts.count > 2 {
                            c.addLines(between: pts); c.closePath()
                            c.setLineWidth(line * 0.6); c.setLineJoin(.round)
                            c.drawPath(using: .fillStroke)
                        }
                    }
                }
            }
            if parts.contains(.teeth), let r = f.landmarks?.innerLips {
                let pts = r.pointsInImage(imageSize: CGSize(width: w, height: h))
                if pts.count > 2 { mouth = raster(w, h) { c in c.addLines(between: pts); c.closePath(); c.fillPath() } }
            }
            hairBoxBottom = Double(fb.minY + fb.height * 0.3)
            hairX = Double(fb.minX - fb.width * 0.55)...Double(fb.maxX + fb.width * 0.55)
        }

        // Skin colour: learnt from this person's face, or a general skin range when no face shows.
        var ref: (cb: Double, cr: Double)?
        if p.face != nil {
            var sb = 0.0, sr = 0.0, c = 0.0
            for i in 0..<n where faceE[i] > 127 && m[i] > 127 && eyes[i] == 0 && brows[i] == 0 && lips[i] == 0 {
                let (_, cb, cr) = ycc(a.rgba, i); sb += cb; sr += cr; c += 1
            }
            if c > 50 { ref = (sb / c, sr / c) }
        }
        func skin(_ i: Int) -> Bool {
            let (y, cb, cr) = ycc(a.rgba, i)
            guard y > 25 else { return false }
            if let ref { return abs(cb - ref.cb) < 13 && abs(cr - ref.cr) < 13 }
            return cr > 133 && cr < 178 && cb > 77 && cb < 130
        }

        var out = [UInt8](repeating: 0, count: n)
        for i in 0..<n {
            let v = m[i]
            guard v > 8 else { continue }
            let x = Double(i % w), yBL = Double(h - 1 - i / w)
            let inFace = faceE[i] > 127
            let feature = eyes[i] > 0 || brows[i] > 0 || lips[i] > 0
            let isSkin = skin(i)
            let isHair = !inFace && yBL >= hairBoxBottom && hairX.contains(x) && !isSkin
            var on: UInt8 = 0
            if parts.contains(.faceSkin) && inFace && !feature { on = max(on, min(v, faceE[i])) }
            if parts.contains(.eyes) { on = max(on, eyes[i]) }
            if parts.contains(.eyebrows) { on = max(on, brows[i]) }
            if parts.contains(.lips) { on = max(on, lips[i]) }
            if mouth[i] > 0 {
                // teeth: light, not red (lips and tongue are left out)
                let (ty, _, tcr) = ycc(a.rgba, i)
                let t = min(1, max(0, (ty - 70) / 40)) * min(1, max(0, (158 - tcr) / 14))
                on = max(on, UInt8(Double(mouth[i]) * t))
            }
            if parts.contains(.hair) && isHair { on = max(on, v) }
            if parts.contains(.bodySkin) && !inFace && !isHair && isSkin { on = max(on, v) }
            if parts.contains(.clothes) && !inFace && !isHair && !isSkin { on = max(on, v) }
            out[i] = on
        }
        return out
    }

    /// BT.601 luma and chroma, 0…255.
    private static func ycc(_ px: [UInt8], _ i: Int) -> (Double, Double, Double) {
        let r = Double(px[i * 4]), g = Double(px[i * 4 + 1]), b = Double(px[i * 4 + 2])
        return (0.299 * r + 0.587 * g + 0.114 * b,
                128 - 0.168736 * r - 0.331264 * g + 0.5 * b,
                128 + 0.5 * r - 0.418688 * g - 0.081312 * b)
    }

    /// Draws white shapes on black (bottom-left coordinates); returns top-down bytes.
    private static func raster(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        out.withUnsafeMutableBytes { buf in
            guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1)
            c.setShouldAntialias(true)
            draw(c)
        }
        return out
    }

    /// Vision mask (8-bit, half or float) → top-down bytes of the given size.
    static func readMask(_ pb: CVPixelBuffer, w: Int, h: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        var out = [UInt8](repeating: 0, count: w * h)
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return out }
        let pw = CVPixelBufferGetWidth(pb), ph = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        for y in 0..<h {
            let row = base + min(ph - 1, y * ph / h) * bpr
            for x in 0..<w {
                let sx = min(pw - 1, x * pw / w)
                let v: Float
                switch fmt {
                case kCVPixelFormatType_OneComponent32Float: v = row.load(fromByteOffset: sx * 4, as: Float.self)
                case kCVPixelFormatType_OneComponent16Half: v = halfToFloat(row.load(fromByteOffset: sx * 2, as: UInt16.self))
                default: v = Float(row.load(fromByteOffset: sx, as: UInt8.self)) / 255
                }
                out[y * w + x] = UInt8(max(0, min(255, v * 255)))
            }
        }
        return out
    }

    private static func halfToFloat(_ h: UInt16) -> Float {
        let s = UInt32(h >> 15) << 31, e = Int((h >> 10) & 0x1f), f = UInt32(h & 0x3ff)
        if e == 0 { return (s != 0 ? -1 : 1) * Float(f) / 1024 / 16384 }
        if e == 31 { return Float(bitPattern: s | 0x7f80_0000 | (f << 13)) }
        return Float(bitPattern: s | UInt32(e - 15 + 127) << 23 | (f << 13))
    }

    static func saveGray(_ px: [UInt8], w: Int, h: Int, to url: URL) throws {
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw SBHError("Could not save the mask") }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw SBHError("Could not save the mask") }
    }
}
