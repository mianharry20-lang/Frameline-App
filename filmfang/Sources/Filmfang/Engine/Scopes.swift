import Foundation
import CoreGraphics

enum ScopeKind: String, CaseIterable, Identifiable {
    case waveform = "Waveform", parade = "Parade", vectorscope = "Vectorscope", histogram = "Histogram"
    var id: String { rawValue }
}

/// Draws video scopes from a frame (computed on a small copy of the picture).
enum Scopes {
    static func pixels(_ img: CGImage, maxWidth: Int = 384) -> (w: Int, h: Int, rgba: [UInt8])? {
        let s = min(1, Double(maxWidth) / Double(img.width))
        let w = max(8, Int(Double(img.width) * s)), h = max(8, Int(Double(img.height) * s))
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { p in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (w, h, buf) : nil
    }

    static func render(_ kind: ScopeKind, from img: CGImage, size: CGSize = CGSize(width: 512, height: 256)) -> CGImage? {
        guard let pix = pixels(img) else { return nil }
        let w = pix.w, h = pix.h, px = pix.rgba
        let W = Int(size.width), H = Int(size.height)
        var acc = [Float](repeating: 0, count: W * H * 3)
        func plot(_ x: Int, _ y: Int, _ r: Float, _ g: Float, _ b: Float) {
            guard x >= 0, x < W, y >= 0, y < H else { return }
            let i = (y * W + x) * 3
            acc[i] += r; acc[i + 1] += g; acc[i + 2] += b
        }
        switch kind {
        case .waveform, .parade:
            for yy in 0..<h {
                for xx in 0..<w {
                    let i = (yy * w + xx) * 4
                    let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
                    if kind == .waveform {
                        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        plot(xx * W / w, Int(Double(H - 1) * (1 - y)), 0.55, 1, 0.65)
                    } else {
                        let third = W / 3
                        let x = xx * third / w
                        plot(x, Int(Double(H - 1) * (1 - r)), 1, 0.25, 0.25)
                        plot(third + x, Int(Double(H - 1) * (1 - g)), 0.25, 1, 0.3)
                        plot(2 * third + x, Int(Double(H - 1) * (1 - b)), 0.3, 0.45, 1)
                    }
                }
            }
        case .vectorscope:
            let c = Double(min(W, H)) / 2
            let cx = Double(W) / 2
            for k in stride(from: 0, to: w * h, by: 1) {
                let i = k * 4
                let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
                let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                let cb = (b - y) / 1.8556, cr = (r - y) / 1.5748
                plot(Int(cx + cb * c * 1.8), Int(c - cr * c * 1.8), Float(0.4 + r * 0.6), Float(0.4 + g * 0.6), Float(0.4 + b * 0.6))
            }
        case .histogram:
            var hr = [Float](repeating: 0, count: 256), hg = hr, hb = hr
            for k in 0..<(w * h) { hr[Int(px[k * 4])] += 1; hg[Int(px[k * 4 + 1])] += 1; hb[Int(px[k * 4 + 2])] += 1 }
            let peak = max(1, (hr + hg + hb).sorted()[767 - 8])
            for x in 0..<W {
                let bin = x * 256 / W
                let chans: [([Float], (Float, Float, Float))] = [(hr, (1, 0.3, 0.3)), (hg, (0.3, 1, 0.35)), (hb, (0.35, 0.5, 1))]
                for (hist, col) in chans {
                    let top = Int(Float(H) * min(1, hist[bin] / peak))
                    for y in (H - top)..<H { plot(x, y, col.0 * 0.5, col.1 * 0.5, col.2 * 0.5) }
                }
            }
        }
        // tone-map the accumulation into an image
        let gain: Float = kind == .histogram ? 1 : 2.2 * Float(W * H) / Float(max(1, w * h))
        var out = [UInt8](repeating: 0, count: W * H * 4)
        for i in 0..<(W * H) {
            for ch in 0..<3 { out[i * 4 + ch] = UInt8(min(255, 255 * (1 - exp(-acc[i * 3 + ch] * gain * 0.35)))) }
            out[i * 4 + 3] = 255
        }
        // graticule lines at 0/25/50/75/100 %
        if kind != .vectorscope {
            for q in 0...4 {
                let y = min(H - 1, Int(Double(H - 1) * Double(q) / 4))
                for x in stride(from: 0, to: W, by: 3) { let i = (y * W + x) * 4; out[i] = max(out[i], 70); out[i + 1] = max(out[i + 1], 70); out[i + 2] = max(out[i + 2], 70) }
            }
        } else {
            let c = Double(min(W, H)) / 2, cx = Double(W) / 2
            for a in stride(from: 0.0, to: 2 * Double.pi, by: 0.01) {
                for rr in [c * 0.9, c * 0.45] {
                    let x = Int(cx + cos(a) * rr), y = Int(c + sin(a) * rr)
                    if x >= 0, x < W, y >= 0, y < H { let i = (y * W + x) * 4; out[i] = max(out[i], 60); out[i + 1] = max(out[i + 1], 60); out[i + 2] = max(out[i + 2], 60) }
                }
            }
            // skin-tone line
            let ang = -123.0 * .pi / 180
            for t in stride(from: 0.0, to: c * 0.9, by: 1) {
                let x = Int(cx + cos(ang) * t), y = Int(c + sin(ang) * t)
                if x >= 0, x < W, y >= 0, y < H { let i = (y * W + x) * 4; out[i] = max(out[i], 150); out[i + 1] = max(out[i + 1], 110); out[i + 2] = max(out[i + 2], 80) }
            }
        }
        let data = Data(out) as CFData
        guard let prov = CGDataProvider(data: data) else { return nil }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
