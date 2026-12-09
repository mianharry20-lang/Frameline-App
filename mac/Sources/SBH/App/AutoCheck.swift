import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// `Bildfang --autocheck <folder> <out>`: runs the Auto buttons (Auto WB, Auto Tone, Balance) and Night Mode on
/// every JPEG in a folder exactly as the Develop screen does (on the screen-size copy, faces found by Vision),
/// writes a before / after picture of each, and times rendering at full size with and without Denoise.
@MainActor
enum AutoCheck {
    static func run(input: String, output: String) -> Never {
        let e = Engine.shared
        let fm = FileManager.default
        try? fm.createDirectory(atPath: output, withIntermediateDirectories: true)
        var log = "Bildfang Auto check\n"
        log += "device: \(DeviceProfile.shared.summary)\n\n"
        func say(_ s: String) { print(s); log += s + "\n" }
        func ms(_ t: CFAbsoluteTime) -> Int { Int((CFAbsoluteTimeGetCurrent() - t) * 1000) }
        func save(_ img: CIImage, _ name: String, long: CGFloat = 1600) {
            let k = min(1, long / max(img.extent.width, img.extent.height))
            let s = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
            guard let cg = e.background.createCGImage(s, from: s.extent.integral, format: .RGBA8, colorSpace: e.srgb),
                  let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: output).appendingPathComponent(name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            CGImageDestinationFinalize(d)
        }
        e.warmUp(wait: true)
        let files = ((try? fm.contentsOfDirectory(atPath: input)) ?? []).filter { $0.lowercased().hasSuffix(".jpg") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for f in files {
            autoreleasepool {
                let url = URL(fileURLWithPath: input).appendingPathComponent(f)
                guard let proxy = e.source(url: url, isRaw: false, maxPixels: DeviceProfile.shared.proxyPixels, settings: DevelopSettings()),
                      let full = e.source(url: url, isRaw: false, maxPixels: nil, settings: DevelopSettings()) else { say("\(f): could not open"); return }
                var s = DevelopSettings()
                var t = CFAbsoluteTimeGetCurrent()
                if let wb = e.autoWhiteBalance(proxy) { s.temp = wb.0; s.tint = wb.1 }
                let tWB = ms(t); t = CFAbsoluteTimeGetCurrent()
                s = e.autoTone(proxy, base: s)
                let tTone = ms(t); t = CFAbsoluteTimeGetCurrent()
                let faces = e.faceRects(proxy)
                let rep = e.balanceTone(proxy, s, faces: faces)
                s = rep.settings
                let tBal = ms(t); t = CFAbsoluteTimeGetCurrent()
                let night = Night.apply(e, src: proxy, base: s, fullLong: Double(max(full.extent.width, full.extent.height)), iso: 0)
                let tNight = ms(t)

                // full size, the way export makes it: plain, then with Denoise 60
                t = CFAbsoluteTimeGetCurrent()
                _ = e.background.createCGImage(e.output(full, s, Engine.Options()), from: full.extent.integral, format: .RGBA8, colorSpace: e.srgb)
                let tFull = ms(t)
                var dn = s; dn.denoise = 60
                t = CFAbsoluteTimeGetCurrent()
                _ = e.background.createCGImage(e.output(full, dn, Engine.Options()), from: full.extent.integral, format: .RGBA8, colorSpace: e.srgb)
                let tDnFull = ms(t)
                t = CFAbsoluteTimeGetCurrent()
                _ = e.background.createCGImage(e.output(proxy, dn, Engine.Options()), from: proxy.extent.integral, format: .RGBA8, colorSpace: e.srgb)
                let tDnProxy = ms(t)

                let name = (f as NSString).deletingPathExtension
                save(full, "\(name)-before.jpg"); save(e.output(full, s, Engine.Options()), "\(name)-auto.jpg")
                save(e.output(full, night.settings, Engine.Options()), "\(name)-night.jpg")
                say(String(format: "%@  %dx%d  faces %d | WB %+.0f/%+.0f  EV %+.2f  HL %+.0f SH %+.0f W %+.0f B %+.0f  contrast %+.0f",
                           f, Int(full.extent.width), Int(full.extent.height), faces.count, s.temp, s.tint, s.exposure,
                           s.highlights, s.shadows, s.whites, s.blacks, s.contrast))
                say("    balance: \(rep.notes.joined(separator: ", "))   night: \(night.note)")
                say("    time ms: WB \(tWB), Tone \(tTone), Balance \(tBal), Night \(tNight) | full render \(tFull), full with Denoise 60 \(tDnFull), screen copy with Denoise 60 \(tDnProxy)")
                e.forget(url: url); e.background.clearCaches()
            }
        }
        try? log.write(toFile: URL(fileURLWithPath: output).appendingPathComponent("autocheck.txt").path, atomically: true, encoding: .utf8)
        exit(0)
    }
}
