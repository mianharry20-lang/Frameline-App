import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Album design: photos laid out on spreads (two facing pages) automatically, then fine-tuned by hand and
/// exported as print-ready JPEGs. Kept as JSON files in the library's Albums folder. Same layouts as Windows.
enum Album {
    static let sizes: [(id: Int, title: String, w: Double, h: Double)] = [
        (0, "12×36 in (two 12×18 pages)", 36, 12), (1, "10×30 in (two 10×15 pages)", 30, 10), (2, "12×24 in (two 12×12 pages)", 24, 12),
        (3, "10×20 in (two 10×10 pages)", 20, 10), (4, "8×24 in (two 8×12 pages)", 24, 8),
    ]

    /// Cells (x, y, w, h) in 0…1 of the spread; only the one-photo panorama crosses the fold.
    static let templates: [[[Double]]] = [
        [[0, 0, 1, 1]],
        [[0.5, 0, 0.5, 1]],
        [[0, 0, 0.5, 1], [0.5, 0, 0.5, 1]],
        [[0.08, 0.12, 0.34, 0.76], [0.58, 0.12, 0.34, 0.76]],
        [[0, 0, 0.5, 1], [0.5, 0, 0.5, 0.5], [0.5, 0.5, 0.5, 0.5]],
        [[0, 0, 0.5, 1], [0.5, 0, 0.25, 1], [0.75, 0, 0.25, 1]],
        [[0, 0, 0.25, 1], [0.25, 0, 0.25, 1], [0.5, 0, 0.5, 1]],
        [[0, 0, 0.5, 1], [0.5, 0, 0.25, 0.5], [0.75, 0, 0.25, 0.5], [0.5, 0.5, 0.5, 0.5]],
        [[0, 0, 0.25, 1], [0.25, 0, 0.25, 1], [0.5, 0, 0.25, 1], [0.75, 0, 0.25, 1]],
        [[0, 0, 0.5, 0.5], [0, 0.5, 0.5, 0.5], [0.5, 0, 0.5, 0.5], [0.5, 0.5, 0.5, 0.5]],
        [[0, 0, 0.5, 1], [0.5, 0, 0.25, 0.5], [0.75, 0, 0.25, 0.5], [0.5, 0.5, 0.25, 0.5], [0.75, 0.5, 0.25, 0.5]],
        [[0, 0, 0.25, 0.5], [0.25, 0, 0.25, 0.5], [0, 0.5, 0.25, 0.5], [0.25, 0.5, 0.25, 0.5], [0.5, 0, 0.5, 1]],
        [[0, 0, 0.25, 0.5], [0.25, 0, 0.25, 0.5], [0, 0.5, 0.25, 0.5], [0.25, 0.5, 0.25, 0.5], [0.5, 0, 0.25, 1], [0.75, 0, 0.25, 1]],
        [[0, 0, 1.0 / 6, 0.5], [1.0 / 6, 0, 1.0 / 6, 0.5], [2.0 / 6, 0, 1.0 / 6, 0.5], [0, 0.5, 1.0 / 6, 0.5], [1.0 / 6, 0.5, 1.0 / 6, 0.5], [2.0 / 6, 0.5, 1.0 / 6, 0.5], [0.5, 0, 0.5, 1]],
        [[0, 0, 0.5, 1], [0.5, 0, 0.25, 1], [0.75, 0.25, 0.25, 0.5]],
        [[0, 0.25, 0.25, 0.5], [0.25, 0, 0.25, 1], [0.5, 0, 0.5, 1]],
        [[0, 0, 0.25, 1], [0.25, 0.25, 0.25, 0.5], [0.5, 0, 0.5, 1]],
        [[0.06, 0.1, 0.38, 0.8], [0.5, 0, 0.5, 1]],
    ]

    struct Spread: Codable, Hashable { var template = 0; var photos: [String] = [] }

    struct Design: Codable, Identifiable, Hashable {
        var id = UUID().uuidString
        var name = "Album"
        var size = 0
        var margin = 0.25
        var gap = 0.15
        var dark = false
        var spreads: [Spread] = []
        var aspect: Double { let s = Album.sizes[min(max(size, 0), Album.sizes.count - 1)]; return s.w / s.h }
    }

    static func photoAspect(_ p: Photo) -> Double {
        guard p.width > 0, p.height > 0 else { return 1.5 }
        let c = p.settings.crop
        return min(max(Double(p.width) * max(0.01, c.w) / (Double(p.height) * max(0.01, c.h)), 0.2), 5)
    }

    static func score(_ t: Int, _ aspects: [Double], _ A: Double) -> Double {
        let cells = templates[t]
        guard cells.count == aspects.count else { return .greatestFiniteMagnitude }
        var s = 0.0
        for (i, c) in cells.enumerated() { s += abs(log(c[2] * A / c[3] / aspects[i])) }
        if t == 0 { s += 0.25 }
        return s / Double(cells.count)
    }

    static func templates(for count: Int) -> [Int] { templates.indices.filter { templates[$0].count == count } }

    private static func arrange(_ t: Int, _ aspects: [Double], _ A: Double) -> [Int] {
        let cells = templates[t].enumerated().map { (i: $0.offset, a: $0.element[2] * A / $0.element[3]) }
        let byPhoto = aspects.indices.sorted { aspects[$0] != aspects[$1] ? aspects[$0] < aspects[$1] : $0 < $1 }
        let byCell = cells.sorted { $0.a != $1.a ? $0.a < $1.a : $0.i < $1.i }.map(\.i)
        var order = Array(repeating: 0, count: aspects.count)
        for k in byPhoto.indices { order[byCell[k]] = byPhoto[k] }
        return order
    }

    static func best(_ aspects: [Double], _ A: Double) -> (template: Int, order: [Int]) {
        var bt = -1, bo: [Int] = [], b = Double.greatestFiniteMagnitude
        for t in templates(for: aspects.count) {
            let o = arrange(t, aspects, A)
            let sc = score(t, o.map { aspects[$0] }, A)
            if sc < b - 1e-9 { b = sc; bt = t; bo = o }
        }
        return (bt, bo)
    }

    static func autoLayout(_ photos: [Photo], size: Int, perSpread: Double = 3, name: String = "Album") -> Design {
        var d = Design(); d.name = name; d.size = size
        let A = d.aspect
        var i = 0
        while i < photos.count {
            let left = photos.count - i
            var pick: (k: Int, t: Int, o: [Int], cost: Double) = (0, -1, [], .greatestFiniteMagnitude)
            for k in 1...min(left, 7) {
                if templates(for: k).isEmpty { continue }
                if left - k == 1 && k >= 2 && left <= 7 && !templates(for: left).isEmpty { continue }
                let asp = photos[i..<(i + k)].map(photoAspect)
                let (t, o) = best(asp, A)
                let cost = score(t, o.map { asp[$0] }, A) + 0.22 * abs(Double(k) - perSpread)
                if cost < pick.cost { pick = (k, t, o, cost) }
            }
            if pick.t < 0 { break }
            d.spreads.append(Spread(template: pick.t, photos: pick.o.map { photos[i + $0].id.uuidString }))
            i += pick.k
        }
        return d
    }

    static func relayout(_ d: Design, _ s: inout Spread, photo: (String) -> Photo?) {
        guard !s.photos.isEmpty else { return }
        let asp = s.photos.map { photo($0).map(photoAspect) ?? 1.5 }
        let (t, o) = best(asp, d.aspect)
        guard t >= 0 else { return }
        s.photos = o.map { s.photos[$0] }; s.template = t
    }

    static func nextTemplate(_ t: Int, count: Int) -> Int {
        let all = templates(for: count)
        guard !all.isEmpty else { return t }
        return all[((all.firstIndex(of: t) ?? -1) + 1) % all.count]
    }

    /// Cell rectangles (top-left origin) for a spread W×H, margin and gap applied.
    static func cells(_ d: Design, template: Int, W: Double, H: Double) -> [CGRect] {
        let sz = sizes[min(max(d.size, 0), sizes.count - 1)]
        let ppi = W / sz.w, m = d.margin * ppi, g = d.gap * ppi / 2
        return templates[template].map { c in
            var x0 = c[0] * W, y0 = c[1] * H, x1 = (c[0] + c[2]) * W, y1 = (c[1] + c[3]) * H
            x0 += c[0] <= 1e-6 ? m : g; y0 += c[1] <= 1e-6 ? m : g
            x1 -= c[0] + c[2] >= 1 - 1e-6 ? m : g; y1 -= c[1] + c[3] >= 1 - 1e-6 ? m : g
            if abs(c[0] + c[2] - 0.5) < 1e-6 { x1 = min(x1, W / 2 - g) }
            if abs(c[0] - 0.5) < 1e-6 { x0 = max(x0, W / 2 + g) }
            return CGRect(x: x0.rounded(), y: y0.rounded(), width: max(1, (x1 - x0).rounded()), height: max(1, (y1 - y0).rounded()))
        }
    }

    static func pixels(_ d: Design, dpi: Int) -> (w: Int, h: Int) {
        let sz = sizes[min(max(d.size, 0), sizes.count - 1)]
        return (Int((sz.w * Double(dpi)).rounded()), Int((sz.h * Double(dpi)).rounded()))
    }

    /// Renders a spread. image(id, longEdge) gives the developed photo.
    static func render(_ d: Design, _ s: Spread, W: Int, H: Int, image: (String, Int) -> CIImage?) -> CIImage {
        let v: CGFloat = d.dark ? 0 : 1
        var out = CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        for (i, r) in cells(d, template: s.template, W: Double(W), H: Double(H)).enumerated() where i < s.photos.count {
            guard var img = image(s.photos[i], Int(max(r.width, r.height) * 1.6)) else { continue }
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
            let k = max(r.width / img.extent.width, r.height / img.extent.height)
            img = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": k, "inputAspectRatio": 1.0])
            let dx = (img.extent.width - r.width) / 2, dy = (img.extent.height - r.height) / 2
            // Core Image has its origin at the bottom left
            let target = CGRect(x: r.minX, y: Double(H) - r.maxY, width: r.width, height: r.height)
            img = img.cropped(to: CGRect(x: img.extent.minX + dx, y: img.extent.minY + dy, width: r.width, height: r.height))
                .transformed(by: CGAffineTransform(translationX: target.minX - (img.extent.minX + dx), y: target.minY - (img.extent.minY + dy)))
            out = img.composited(over: out)
        }
        return out.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    static func writeJPEG(_ img: CIImage, to url: URL, dpi: Int) throws {
        let e = Engine.shared
        guard let cg = e.background.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
              let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw SBHError("Could not render the spread") }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95, kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        CGImageDestinationAddImage(dst, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw SBHError("Could not save \(url.lastPathComponent)") }
    }

    /// A developed photo at about longEdge pixels.
    static func photoImage(_ p: Photo, url: URL, maskDir: URL, longEdge: Int) -> CIImage? {
        let full = max(p.width, p.height, 1)
        guard let src = Engine.shared.source(url: url, isRaw: p.isRaw, maxPixels: min(full, max(800, longEdge)), settings: p.settings) else { return nil }
        var o = Engine.Options(); o.maskDir = maskDir
        o.fullScale = min(1, Double(max(src.extent.width, src.extent.height)) / Double(full))
        return Engine.shared.output(src, p.settings, o)
    }

    // MARK: files
    @MainActor static func dir(_ lib: Library) -> URL { lib.root.appendingPathComponent("Albums", isDirectory: true) }

    @MainActor static func list(_ lib: Library) -> [Design] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir(lib), includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(Design.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func safe(_ id: String) -> String { String(id.filter { $0.isLetter || $0.isNumber || $0 == "-" }) }

    @MainActor static func save(_ lib: Library, _ d: Design) {
        try? FileManager.default.createDirectory(at: dir(lib), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(d) { try? data.write(to: dir(lib).appendingPathComponent(safe(d.id) + ".json"), options: .atomic) }
    }

    @MainActor static func delete(_ lib: Library, _ d: Design) {
        try? FileManager.default.removeItem(at: dir(lib).appendingPathComponent(safe(d.id) + ".json"))
    }
}
