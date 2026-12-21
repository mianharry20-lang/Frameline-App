import Foundation
import CoreImage
import CoreGraphics

enum TransitionKind: String, Codable, CaseIterable, Identifiable {
    // Dissolves
    case crossDissolve, dipToBlack, dipToWhite, filmDissolve, additiveDissolve, blurDissolve, flash
    // Wipes
    case wipeLeft, wipeRight, wipeUp, wipeDown, softWipe, barnDoor, clockWipe, irisRound, irisBox, bars
    // Slides / motion
    case pushLeft, pushRight, pushUp, pushDown, slideLeft, slideRight, slideUp, slideDown, crossZoom, zoomIn, spin, whipPan
    // Stylised
    case pageCurl, ripple, lightLeak

    var id: String { rawValue }
    var name: String {
        switch self {
        case .crossDissolve: return "Cross Dissolve"
        case .dipToBlack: return "Dip to Black"
        case .dipToWhite: return "Dip to White"
        case .filmDissolve: return "Film Dissolve"
        case .additiveDissolve: return "Additive Dissolve"
        case .blurDissolve: return "Blur Dissolve"
        case .flash: return "Flash"
        case .wipeLeft: return "Wipe Left"
        case .wipeRight: return "Wipe Right"
        case .wipeUp: return "Wipe Up"
        case .wipeDown: return "Wipe Down"
        case .softWipe: return "Soft Wipe"
        case .barnDoor: return "Barn Door"
        case .clockWipe: return "Clock Wipe"
        case .irisRound: return "Iris Round"
        case .irisBox: return "Iris Box"
        case .bars: return "Bars"
        case .pushLeft: return "Push Left"
        case .pushRight: return "Push Right"
        case .pushUp: return "Push Up"
        case .pushDown: return "Push Down"
        case .slideLeft: return "Slide Left"
        case .slideRight: return "Slide Right"
        case .slideUp: return "Slide Up"
        case .slideDown: return "Slide Down"
        case .crossZoom: return "Cross Zoom"
        case .zoomIn: return "Zoom In"
        case .spin: return "Spin"
        case .whipPan: return "Whip Pan"
        case .pageCurl: return "Page Peel"
        case .ripple: return "Ripple"
        case .lightLeak: return "Light Leak"
        }
    }
    var category: String {
        switch self {
        case .crossDissolve, .dipToBlack, .dipToWhite, .filmDissolve, .additiveDissolve, .blurDissolve, .flash: return "Dissolve"
        case .wipeLeft, .wipeRight, .wipeUp, .wipeDown, .softWipe, .barnDoor, .clockWipe, .irisRound, .irisBox, .bars: return "Wipe & Iris"
        case .pushLeft, .pushRight, .pushUp, .pushDown, .slideLeft, .slideRight, .slideUp, .slideDown: return "Slide & Push"
        case .crossZoom, .zoomIn, .spin, .whipPan: return "Zoom & Motion"
        case .pageCurl, .ripple, .lightLeak: return "Stylised"
        }
    }
    static var categories: [String] { ["Dissolve", "Wipe & Iris", "Slide & Push", "Zoom & Motion", "Stylised"] }
}

struct Transition: Codable, Hashable {
    var kind: TransitionKind = .crossDissolve
    var frames: Int = 25
}

/// Draws one transition frame from the outgoing (`a`) and incoming (`b`) pictures. `t` runs 0 → 1.
enum TransitionRenderer {
    static func smooth(_ t: Double) -> Double { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }

    static func render(_ kind: TransitionKind, a: CIImage, b: CIImage, t rawT: Double, extent e: CGRect) -> CIImage {
        let t = min(1, max(0, rawT))
        let st = smooth(t)
        let black = CIImage(color: .black).cropped(to: e)
        let white = CIImage(color: .white).cropped(to: e)
        func fade(_ img: CIImage, _ alpha: Double) -> CIImage {
            img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(alpha))])
        }
        func over(_ top: CIImage, _ bottom: CIImage) -> CIImage { top.composited(over: bottom).cropped(to: e) }
        func mix(_ x: CIImage, _ y: CIImage, _ k: Double) -> CIImage { over(fade(y, k), x) }
        func masked(_ fg: CIImage, _ bg: CIImage, _ mask: CIImage) -> CIImage {
            fg.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": bg, "inputMaskImage": mask]).cropped(to: e)
        }
        func move(_ img: CIImage, _ dx: CGFloat, _ dy: CGFloat) -> CIImage { img.transformed(by: CGAffineTransform(translationX: dx, y: dy)) }
        func scaled(_ img: CIImage, _ s: CGFloat, rotate: CGFloat = 0) -> CIImage {
            let c = CGPoint(x: e.midX, y: e.midY)
            let tr = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: rotate).scaledBy(x: s, y: s).translatedBy(x: -c.x, y: -c.y)
            return img.transformed(by: tr)
        }
        func blur(_ img: CIImage, _ r: Double) -> CIImage {
            r < 0.3 ? img : img.clampedToExtent().applyingGaussianBlur(sigma: r).cropped(to: e)
        }
        let W = e.width, H = e.height
        func edgeMask(_ p0: CGPoint, _ p1: CGPoint) -> CIImage {
            let f = CIFilter(name: "CILinearGradient")
            f?.setValue(CIVector(cgPoint: p0), forKey: "inputPoint0"); f?.setValue(CIVector(cgPoint: p1), forKey: "inputPoint1")
            f?.setValue(CIColor(red: 1, green: 1, blue: 1), forKey: "inputColor0"); f?.setValue(CIColor(red: 0, green: 0, blue: 0), forKey: "inputColor1")
            return (f?.outputImage ?? CIImage(color: CIColor(red: 0, green: 0, blue: 0))).cropped(to: e)
        }
        func radial(_ c: CGPoint, _ r0: CGFloat, _ r1: CGFloat, _ c0: CIColor, _ c1: CIColor) -> CIImage? {
            guard let f = CIFilter(name: "CIRadialGradient") else { return nil }
            f.setValue(CIVector(x: c.x, y: c.y), forKey: "inputCenter")
            f.setValue(NSNumber(value: Double(r0)), forKey: "inputRadius0"); f.setValue(NSNumber(value: Double(r1)), forKey: "inputRadius1")
            f.setValue(c0, forKey: "inputColor0"); f.setValue(c1, forKey: "inputColor1")
            return f.outputImage?.cropped(to: e)
        }
        let feather: CGFloat = max(2, W * 0.004)

        switch kind {
        case .crossDissolve: return mix(a, b, t)
        case .dipToBlack: return t < 0.5 ? mix(a, black, smooth(t * 2)) : mix(black, b, smooth(t * 2 - 1))
        case .dipToWhite: return t < 0.5 ? mix(a, white, smooth(t * 2)) : mix(white, b, smooth(t * 2 - 1))
        case .flash:
            let peak = 1 - abs(t - 0.5) * 2
            return mix(t < 0.5 ? a : b, white, pow(peak, 1.5))
        case .filmDissolve:
            let lin = { (x: CIImage) in x.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 2.2]) }
            return mix(lin(a), lin(b), t).applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / 2.2])
        case .additiveDissolve:
            let ka = min(1, 2 - 2 * t), kb = min(1, 2 * t)
            let pa = a.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: ka, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: ka, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: ka, w: 0)])
            let pb = b.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: kb, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: kb, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: kb, w: 0)])
            return pb.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": pa]).cropped(to: e)
        case .blurDissolve:
            let r = sin(t * .pi) * Double(W) * 0.012
            return mix(blur(a, r), blur(b, r), st)
        case .wipeLeft:   let x = e.maxX - CGFloat(t) * W; return masked(b, a, edgeMask(CGPoint(x: x + feather, y: 0), CGPoint(x: x - feather, y: 0)))
        case .wipeRight:  let x = e.minX + CGFloat(t) * W; return masked(b, a, edgeMask(CGPoint(x: x - feather, y: 0), CGPoint(x: x + feather, y: 0)))
        case .wipeUp:     let y = e.minY + CGFloat(t) * H; return masked(b, a, edgeMask(CGPoint(x: 0, y: y - feather), CGPoint(x: 0, y: y + feather)))
        case .wipeDown:   let y = e.maxY - CGFloat(t) * H; return masked(b, a, edgeMask(CGPoint(x: 0, y: y + feather), CGPoint(x: 0, y: y - feather)))
        case .softWipe:
            let f = W * 0.25, x = e.minX - f + CGFloat(t) * (W + 2 * f)
            return masked(b, a, edgeMask(CGPoint(x: x - f, y: 0), CGPoint(x: x + f, y: 0)))
        case .barnDoor:
            let half = CGFloat(t) * W / 2
            let rect = CGRect(x: e.midX - half, y: e.minY, width: half * 2, height: H)
            return masked(b, a, CIImage(color: .white).cropped(to: rect).composited(over: black))
        case .irisRound:
            let r = CGFloat(t) * (W * W + H * H).squareRoot() / 2
            guard let m = radial(CGPoint(x: e.midX, y: e.midY), max(0, r - feather), r + feather, CIColor(red: 1, green: 1, blue: 1), CIColor(red: 0, green: 0, blue: 0)) else { return mix(a, b, st) }
            return masked(b, a, m)
        case .irisBox:
            let rect = CGRect(x: e.midX - CGFloat(t) * W / 2, y: e.midY - CGFloat(t) * H / 2, width: CGFloat(t) * W, height: CGFloat(t) * H)
            return masked(b, a, CIImage(color: .white).cropped(to: rect).composited(over: black))
        case .clockWipe:
            return masked(b, a, clockMask(t, e))
        case .bars:
            return a.applyingFilter("CIBarsSwipeTransition", parameters: ["inputTargetImage": b, "inputTime": t, "inputAngle": 3.14, "inputWidth": W / 12, "inputBarOffset": 10]).cropped(to: e)
        case .pushLeft:  return over(move(b, W * CGFloat(1 - st), 0), move(a, -W * CGFloat(st), 0))
        case .pushRight: return over(move(b, -W * CGFloat(1 - st), 0), move(a, W * CGFloat(st), 0))
        case .pushUp:    return over(move(b, 0, -H * CGFloat(1 - st)), move(a, 0, H * CGFloat(st)))
        case .pushDown:  return over(move(b, 0, H * CGFloat(1 - st)), move(a, 0, -H * CGFloat(st)))
        case .slideLeft:  return over(move(b, W * CGFloat(1 - st), 0), a)
        case .slideRight: return over(move(b, -W * CGFloat(1 - st), 0), a)
        case .slideUp:    return over(move(b, 0, -H * CGFloat(1 - st)), a)
        case .slideDown:  return over(move(b, 0, H * CGFloat(1 - st)), a)
        case .crossZoom:
            let r = sin(t * .pi) * Double(W) * 0.01
            let za = scaled(a, 1 + CGFloat(st) * 1.5), zb = scaled(b, 2.5 - CGFloat(st) * 1.5)
            return mix(blur(za, r).cropped(to: e), blur(zb, r).cropped(to: e), st)
        case .zoomIn:
            return mix(scaled(a, 1 + CGFloat(st) * 0.6).cropped(to: e), scaled(b, 0.6 + CGFloat(st) * 0.4).cropped(to: e).composited(over: black), st)
        case .spin:
            let ang = CGFloat(st) * .pi * 2
            return mix(scaled(a, 1 - CGFloat(st) * 0.7, rotate: ang).composited(over: black).cropped(to: e),
                       scaled(b, 0.3 + CGFloat(st) * 0.7, rotate: ang - .pi * 2).composited(over: black).cropped(to: e), st)
        case .whipPan:
            let r = sin(t * .pi) * Double(W) * 0.03
            let mb = { (img: CIImage) in r < 0.5 ? img : img.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": r, "inputAngle": 0]).cropped(to: e) }
            return over(mb(move(b, W * CGFloat(1 - st), 0)), mb(move(a, -W * CGFloat(st), 0)))
        case .pageCurl:
            return a.applyingFilter("CIPageCurlTransition", parameters: ["inputTargetImage": b, "inputBacksideImage": a, "inputShadingImage": white,
                                                                          "inputExtent": CIVector(cgRect: e), "inputTime": t, "inputAngle": -2.6, "inputRadius": W / 8]).cropped(to: e)
        case .ripple:
            return a.applyingFilter("CIRippleTransition", parameters: ["inputTargetImage": b, "inputShadingImage": white, "inputCenter": CIVector(x: e.midX, y: e.midY),
                                                                        "inputExtent": CIVector(cgRect: e), "inputTime": t, "inputWidth": W / 10, "inputScale": 30]).cropped(to: e)
        case .lightLeak:
            let base = mix(a, b, st)
            let amount = sin(t * .pi) * 0.9
            guard amount > 0.001, let glow = radial(CGPoint(x: e.minX + W * CGFloat(0.2 + 0.6 * t), y: e.midY + H * 0.2), 0, W * 0.6,
                                                    CIColor(red: amount, green: 0.62 * amount, blue: 0.25 * amount), CIColor(red: 0, green: 0, blue: 0)) else { return base }
            return glow.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": base]).cropped(to: e)
        }
    }

    private static func clockMask(_ t: Double, _ e: CGRect) -> CIImage {
        let w = 256, h = max(16, Int(256 * e.height / max(e.width, 1)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return CIImage(color: .black).cropped(to: e)
        }
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        let c = CGPoint(x: Double(w) / 2, y: Double(h) / 2), r = Double(w + h)
        ctx.move(to: c)
        ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - t * 2 * .pi, clockwise: true)
        ctx.closePath(); ctx.fillPath()
        guard let img = ctx.makeImage() else { return CIImage(color: .black).cropped(to: e) }
        return CIImage(cgImage: img).transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY).scaledBy(x: e.width / CGFloat(w), y: e.height / CGFloat(h))).cropped(to: e)
    }
}
