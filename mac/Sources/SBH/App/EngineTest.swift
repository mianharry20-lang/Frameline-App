import Foundation
import CoreImage

/// PASS / FAIL log used by the engine test and the full app test.
@MainActor
final class FullTestLog {
    /// Written after every line, so a crash part-way still shows how far the test got.
    var lines: [String] = [] { didSet { try? (lines.joined(separator: "\n") + "\nRESULT INCOMPLETE — the test stopped here").write(toFile: FullTestLog.path, atomically: true, encoding: .utf8) } }
    static let path = NSTemporaryDirectory() + "sbh-fulltest.txt"
    var fails = 0, slow = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { fails += 1 }
        lines.append("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
    }
    func info(_ s: String) { lines.append("INFO \(s)") }
    /// Runs `work`, records how long it took against a limit in milliseconds.
    @discardableResult func time<T>(_ name: String, _ limit: Double, _ work: () throws -> T) rethrows -> T {
        let t = CFAbsoluteTimeGetCurrent()
        let r = try work()
        let ms = (CFAbsoluteTimeGetCurrent() - t) * 1000
        if ms > limit { slow += 1 }
        lines.append(String(format: "%@ %@: %.1f ms (limit %.0f)", ms > limit ? "SLOW" : "TIME", name, ms, limit))
        return r
    }
    func record(_ name: String, ms: Double, limit: Double) {
        if ms > limit { slow += 1 }
        lines.append(String(format: "%@ %@: %.1f ms (limit %.0f)", ms > limit ? "SLOW" : "TIME", name, ms, limit))
    }
}


/// `Editwise --enginetest [photo]`: checks the picture engine with no window (the build machine's virtual
/// GPU cannot draw the Develop screen, but Core Image works). Prints PASS / FAIL lines, then exits.
@MainActor
enum EngineTest {
    static func run(photo: String?) -> Never {
        let log = FullTestLog()
        let e = Engine.shared
        let lin = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        func colour(_ r: Double, _ g: Double, _ b: Double) -> CIColor { CIColor(red: r, green: g, blue: b, alpha: 1, colorSpace: lin)! }
        func lum(_ c: (Double, Double, Double)) -> Double { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }
        func satOf(_ c: (Double, Double, Double)) -> Double { let mx = max(c.0, c.1, c.2), mn = min(c.0, c.1, c.2); return mx > 0 ? (mx - mn) / mx : 0 }
        func pixels(_ img: CIImage) -> [UInt8] {
            let k = 96 / max(img.extent.width, img.extent.height)
            let s = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
            var px = [UInt8](repeating: 0, count: 96 * 96 * 4)
            e.context.render(s, toBitmap: &px, rowBytes: 96 * 4, bounds: CGRect(x: s.extent.minX, y: s.extent.minY, width: 96, height: 96), format: .RGBA8, colorSpace: e.srgb)
            return px
        }

        // test picture: the photo from the sample library, or a made-up scene with skin, sky, a dark suit and lights
        var src: CIImage
        if let photo, let img = e.source(url: URL(fileURLWithPath: photo), isRaw: false, maxPixels: 1600, settings: DevelopSettings()) {
            src = img; log.info("test photo: \((photo as NSString).lastPathComponent)")
        } else {
            let ramp = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 1600, y: 0),
                                                                       "inputColor0": colour(0.01, 0.01, 0.012), "inputColor1": colour(0.95, 0.9, 0.85)])!
                .outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))
            let skin = CIImage(color: colour(0.45, 0.28, 0.2)).cropped(to: CGRect(x: 300, y: 300, width: 300, height: 300))
            let suit = CIImage(color: colour(0.01, 0.013, 0.07)).cropped(to: CGRect(x: 700, y: 100, width: 300, height: 600))
            let sky = CIImage(color: colour(0.2, 0.35, 0.7)).cropped(to: CGRect(x: 1100, y: 600, width: 400, height: 300))
            src = sky.composited(over: suit.composited(over: skin.composited(over: ramp)))
            log.info("test photo: made-up scene")
        }
        // the app warms the GPU effects up at launch; time the presets the way a photographer meets them
        let tw = CFAbsoluteTimeGetCurrent(); e.warmUp(wait: true)
        log.info(String(format: "launch warm-up (in the background in the app): %.0f ms", (CFAbsoluteTimeGetCurrent() - tw) * 1000))
        let base = pixels(e.output(src, DevelopSettings(), Engine.Options()))

        // ── every built-in preset changes the picture, quickly
        var changed = 0, slowest = ("", 0.0)
        for p in Presets.builtin {
            let st = SettingsDict.applyLook(p.dict, to: DevelopSettings())
            let t = CFAbsoluteTimeGetCurrent()
            let px = pixels(e.output(src, st, Engine.Options()))
            let ms = (CFAbsoluteTimeGetCurrent() - t) * 1000
            if ms > slowest.1 { slowest = (p.name, ms) }
            if px != base { changed += 1 } else { log.check("preset \(p.id) changes the picture", false) }
        }
        log.check("all \(Presets.builtin.count) built-in presets change the picture", changed == Presets.builtin.count)
        log.record("slowest preset render (\(slowest.0))", ms: slowest.1, limit: 1500)
        let folders = Set(Presets.builtin.map { Presets.split($0.folder).top })
        log.check("preset categories: Wedding, Event, Photo Shoot, Video Shoot, Essentials", ["Wedding", "Event", "Photo Shoot", "Video Shoot", "Essentials"].allSatisfy(folders.contains), folders.sorted().joined(separator: ", "))

        // ── navy suit stays navy under every preset (in gamut, and RAW-style out of gamut)
        do {
            var worst = ("", 0.0)
            for (ni, n) in [(0.010, 0.013, 0.070), (-0.006, 0.010, 0.085)].enumerated() {
                let navy = CIImage(color: colour(n.0, n.1, n.2)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
                let s0 = satOf(e.sample(e.developed(navy, DevelopSettings(), Engine.Options()), at: CGPoint(x: 32, y: 32), radius: 8))
                for p in Presets.builtin where !p.folder.contains("Effects") {
                    let out = e.sample(e.developed(navy, SettingsDict.applyLook(p.dict, to: DevelopSettings()), Engine.Options()), at: CGPoint(x: 32, y: 32), radius: 8)
                    let grow = satOf(out) - s0
                    if grow > worst.1 { worst = ("\(p.name) (navy \(ni + 1))", grow) }
                    if min(out.0, out.1, out.2) < -0.001 { log.check("no negative colour after \(p.name)", false) }
                }
            }
            log.check("navy suit stays navy under every preset", worst.1 < 0.12, worst.1 > 0 ? String(format: "most: %@ +%.2f", worst.0, worst.1) : "")
        }

        // ── shadows / highlights: no halo at an edge
        do {
            let dark = CIImage(color: colour(0.02, 0.02, 0.02)).cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 600))
            let bright = CIImage(color: colour(0.5, 0.5, 0.5)).cropped(to: CGRect(x: 500, y: 0, width: 500, height: 600))
            var st = DevelopSettings(); st.shadows = 100; st.highlights = -60
            let out = e.developed(bright.composited(over: dark), st, Engine.Options())
            func y(_ x: Double) -> Double { lum(e.sample(out, at: CGPoint(x: x, y: 300), radius: 4)) }
            let dn = y(490), df = y(100), bn = y(510), bf = y(900)
            log.check("shadows lift the dark side", df > 0.03, String(format: "%.3f", df))
            log.check("shadows / highlights leave no halo at edges", abs(dn - df) < 0.25 * df && abs(bn - bf) < 0.08 * bf,
                      String(format: "dark %.3f/%.3f bright %.3f/%.3f", dn, df, bn, bf))
            var plain = DevelopSettings(); plain.shadows = 40
            let lifted = lum(e.sample(e.developed(dark, plain, Engine.Options()), at: CGPoint(x: 300, y: 300), radius: 4))
            log.check("shadows +40 lifts gently (no grey wash)", lifted > 0.02 && lifted < 0.12, String(format: "0.020 → %.3f", lifted))
        }

        // ── Balance Tone
        do {
            let ramp = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 1200, y: 0),
                                                                       "inputColor0": colour(0, 0, 0), "inputColor1": colour(1.8, 1.7, 1.6)])!
                .outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 800))
            var st = DevelopSettings(); st.exposure = 0.5
            let before = e.toneStats(ramp, st, faces: [])
            let rep = log.time("Balance Tone, one photo", 1500) { e.balanceTone(ramp, st, faces: []) }
            let after = e.toneStats(ramp, rep.settings, faces: [])
            log.check("Balance Tone recovers blown highlights", after.clipHigh < before.clipHigh * 0.6,
                      String(format: "clipped %.1f%% → %.1f%% (%@)", before.clipHigh * 100, after.clipHigh * 100, rep.notes.joined(separator: ", ")))
            // a scene with a real crushed area: most of the ramp is pushed into deep black
            let deep = ramp.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 3.0])
            var dark = DevelopSettings(); dark.exposure = -2.5
            let d0 = e.toneStats(deep, dark, faces: [])
            let drep = e.balanceTone(deep, dark, faces: [])
            let d1 = e.toneStats(deep, drep.settings, faces: [])
            log.check("Balance Tone opens crushed shadows", d1.crushed < d0.crushed && drep.settings.shadows > 0,
                      String(format: "black %.1f%% → %.1f%% (%@)", d0.crushed * 100, d1.crushed * 100, drep.notes.joined(separator: ", ")))
            let again = e.balanceTone(ramp, rep.settings, faces: [])
            log.check("Balance Tone is stable", abs(again.settings.highlights - rep.settings.highlights) <= 20 && abs(again.settings.shadows - rep.settings.shadows) <= 20)
            let real = log.time("Balance Tone on the test photo (with face search)", 2500) { e.balanceTone(src, DevelopSettings()) }
            log.info("Balance Tone on the test photo: " + (real.notes.isEmpty ? "already clean" : real.notes.joined(separator: ", ")))
            let auto = log.time("Auto Tone", 3000) { e.autoTone(src, base: DevelopSettings()) }
            let ast = e.toneStats(src, auto, faces: [])
            log.check("Auto Tone result is clean (little clipping)", ast.clipHigh < 0.02 && ast.crushed < 0.05,
                      String(format: "clipped %.1f%%, black %.1f%%", ast.clipHigh * 100, ast.crushed * 100))
        }

        // ── Lightroom preset import
        do {
            let xmp = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
             <rdf:Description xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+0.50" crs:Contrast2012="-12"
              crs:HueAdjustmentOrange="-8" crs:SaturationAdjustmentBlue="-20" crs:SplitToningShadowHue="210" crs:SplitToningShadowSaturation="15" crs:ConvertToGrayscale="False">
              <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Test XMP Look</rdf:li></rdf:Alt></crs:Name>
              <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">Test Pack</rdf:li></rdf:Alt></crs:Group>
              <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 20</rdf:li><rdf:li>128, 128</rdf:li><rdf:li>255, 240</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
             </rdf:Description></rdf:RDF></x:xmpmeta>
            """
            let x = PresetImport.parse(xmp, fallbackName: "x", lua: false)
            let xs = x.map { SettingsDict.apply($0.dict, to: DevelopSettings()) }
            log.check("Lightroom .xmp preset is read", x?.name == "Test XMP Look" && x?.group == "Test Pack" && xs?.exposure == 0.5 && xs?.contrast == -12
                      && xs?.hsl.hue[1] == -8 && xs?.hsl.sat[5] == -20 && xs?.grading.shadows.hue == 210 && xs?.curveRGB.count == 3)
            let lua = """
            s = { id = "X", internalName = "Lua Look", title = "Lua Look", type = "Develop",
              value = { settings = { Clarity2012 = 15, IncrementalTemperature = 12, Vibrance = 20,
                ToneCurvePV2012 = { 0, 0, 128, 140, 255, 255, }, }, uuid = "X", }, version = 0, }
            """
            let l = PresetImport.parse(lua, fallbackName: "y", lua: true)
            let ls = l.map { SettingsDict.apply($0.dict, to: DevelopSettings()) }
            log.check("Lightroom .lrtemplate preset is read", l?.name == "Lua Look" && ls?.clarity == 15 && ls?.temp == 12 && ls?.vibrance == 20 && ls?.curveRGB.count == 3)
        }

        // ── Activation: both keys are found in a pasted email
        do {
            var rng = SystemRandomNumberGenerator()
            let bytes = (0..<82).map { _ in UInt8.random(in: 0...255, using: &rng) }
            let lic = License.group(License.base32(bytes), 6)
            let parts = lic.split(separator: "-").map(String.init)
            let wrapped = stride(from: 0, to: parts.count, by: 7).map { parts[$0..<min($0 + 7, parts.count)].joined(separator: "-") }.joined(separator: "-\n")
            let mail = "Hi Ali,\n\nYour Computer ID: TY02-B2NR-VJ1K-ZJQY\n\nProduct key:\nbild 7q4km-abcde-fghjk-mnpqr\n\nLicense key:\n" + wrapped + "\n\nRegards, Haris"
            let k = License.extractKeys(mail)
            log.check("product key is found in a pasted email", k.product == "BILD-7Q4KM-ABCDE-FGHJK-MNPQR", k.product ?? "none")
            log.check("license key is found in a pasted email, even wrapped", k.license == lic)
            let n = License.extractKeys("Computer ID: TY02-B2NR-VJ1K-ZJQY")
            log.check("a Computer ID alone is not taken for a key", n.product == nil && n.license == nil)
        }

        // ── Free trial: 7 days, kept in several places, sealed to this Mac
        do {
            final class Box { var v: [String: String] = [:] }
            let box = Box()
            let slots = ["a", "b", "c"].map { n in Trial.Slot(read: { box.v[n] }, write: { box.v[n] = $0 }) }
            let mine = License.machineHash("MAC-ONE"), other = License.machineHash("MAC-TWO")
            let day0 = Date(timeIntervalSince1970: 1_796_724_000)
            func t(_ d: Int, _ m: [UInt8]? = nil) -> Trial.Status { Trial.check(slots, machine: m ?? mine, now: day0.addingTimeInterval(Double(d) * 86400)) }
            log.check("trial: first start runs, 7 days left", t(0) == Trial.Status(phase: .active, daysLeft: 7, startDay: t(0).startDay, clockBack: false))
            log.check("trial: record written in every place", box.v.count == 3 && Set(box.v.values).count == 1)
            log.check("trial: 7th day is the last", t(6).phase == .active && t(6).daysLeft == 1)
            log.check("trial: 8th day it has ended", t(7).phase == .ended)
            box.v = [:]; _ = t(0); _ = t(4)
            log.check("trial: setting the clock back ends it", t(1).phase == .ended && t(1).clockBack)
            box.v = [:]; _ = t(0); box.v["b"] = nil; box.v["c"] = nil
            log.check("trial: deleting copies does not restart it", t(7).phase == .ended)
            box.v = [:]; _ = t(0, other)
            log.check("trial: a record from another Mac does not give a new trial", t(1).phase == .ended)
        }

        // ── Match look (what Claude's match_look uses)
        do {
            var warm = DevelopSettings(); warm.temp = 45; warm.curveRGB = [CurvePoint(0, 0.14), CurvePoint(1, 0.9)]; warm.saturation = -30
            let ref = e.lookProfile(e.output(src, warm, Engine.Options()))
            let d = log.time("match a reference look", 1500) { e.matchLook(reference: ref, target: src, base: DevelopSettings()) }
            let m = SettingsDict.applyLook(d, to: DevelopSettings())
            log.check("match look copies warmth and lower saturation", m.temp > 10 && m.saturation < 0,
                      String(format: "temp %.0f (made with 45), sat %.0f (made with -30), black lift %.2f, blacks %.0f", m.temp, m.saturation, m.curveRGB.first?.y ?? 0, m.blacks))
            // the matched photo should now look like the reference: brightness, black level, colour cast, saturation
            let got = e.lookProfile(e.output(src, m, Engine.Options()))
            let castGot = got.cast[1].0 - got.cast[1].2, castRef = ref.cast[1].0 - ref.cast[1].2
            log.check("matched photo is close to the reference", abs(got.p50 - ref.p50) < 0.05 && abs(got.p01 - ref.p01) < 0.04
                      && abs(castGot - castRef) < 0.02 && abs(got.chroma / max(0.005, ref.chroma) - 1) < 0.15,
                      String(format: "mid %.2f vs %.2f, black %.2f vs %.2f, warm %.3f vs %.3f, colour %.3f vs %.3f",
                             got.p50, ref.p50, got.p01, ref.p01, castGot, castRef, got.chroma, ref.chroma))
        }

        // ── Auto Tone learned from Lightroom Classic
        do {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lr-auto-test", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let photo = dir.appendingPathComponent("IMG_1.CR3")
            try? Data().write(to: photo)
            try? #"<x:xmpmeta><rdf:Description xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+0.65" crs:Contrast2012="-4" crs:Highlights2012="-48" crs:Shadows2012="+37" crs:Whites2012="+18" crs:Blacks2012="-22" crs:Vibrance="+12" crs:Saturation="+3"/></x:xmpmeta>"#
                .write(to: dir.appendingPathComponent("IMG_1.xmp"), atomically: true, encoding: .utf8)
            let v = LightroomAutoModel.lightroomValues(for: photo)
            log.check("reads Lightroom's Auto values from an XMP sidecar", v == [0.65, -4, -48, 37, 18, -22, 12, 3], "\(v ?? [])")
            // a made-up "Lightroom" that brightens dark photos and pulls bright highlights: the fit must find it again
            var X: [[Double]] = [], Y: [[Double]] = []
            for i in 0..<30 {
                let p50 = 0.15 + Double(i) * 0.02, hi = Double(i % 7) * 0.01
                var f = [1.0, 0.01, 0.05, 0.08, p50 * 0.6, p50, p50 * 1.3, min(1, p50 * 1.6), min(1, p50 * 2), p50, hi, 0.02]
                f[3] += Double(i % 3) * 0.01
                X.append(f)
                Y.append([2.0 - 4 * p50, 5, -20 - 900 * hi, 40 - 60 * p50, 10, -15, 10, 2])
            }
            let m = LightroomAutoModel.fit(X, Y, ridge: 0.0001)
            let got = m.predict(X[12]), want = Y[12]
            log.check("learned Auto Tone matches Lightroom's choices", abs(got[0] - want[0]) < 0.08 && abs(got[2] - want[2]) < 3 && abs(got[3] - want[3]) < 3,
                      String(format: "exposure %.2f vs %.2f, highlights %.0f vs %.0f, shadows %.0f vs %.0f", got[0], want[0], got[2], want[2], got[3], want[3]))
            try? FileManager.default.removeItem(at: dir)
        }

        // ── Import to Lightroom: picks move (not copy) into a "Selected" folder where they are
        #if os(macOS)
        do {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lr-move-test", isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let a = dir.appendingPathComponent("A.CR3"), b = dir.appendingPathComponent("B.CR3")
            try? Data([1]).write(to: a); try? Data([2]).write(to: b); try? Data([3]).write(to: dir.appendingPathComponent("A.xmp"))
            let r = LightroomLink.moveIntoSelected([a])
            let sel = dir.appendingPathComponent("Selected")
            let ok = r.moved[a.path] == sel.appendingPathComponent("A.CR3").path
                && !FileManager.default.fileExists(atPath: a.path)
                && FileManager.default.fileExists(atPath: sel.appendingPathComponent("A.xmp").path)
                && FileManager.default.fileExists(atPath: b.path)
            log.check("Import to Lightroom moves picks into “Selected” (with sidecar), rest stays", ok, "\(r.moved)")
            try? FileManager.default.removeItem(at: dir)
        }
        #endif

        // ── culling: keep emotions and different framings of the same moment
        do {
            func make(_ shot: String, _ score: Double, _ feel: Double) -> CullInfo { var c = CullInfo(); c.shot = shot; c.score = score; c.emotion = feel; return c }
            let infos = [make("medium", 80, 0.2), make("medium", 75, 0.2), make("close", 70, 0.3), make("medium", 65, 0.9)]
            let extra = Culler.extraKeepers(infos, pool: [0, 1, 2, 3], best: 0, rank: { infos[$0].score })
            log.check("cull keeps a close-up next to the best medium shot", extra.contains { $0.0 == 2 && $0.1 == "framing" }, "\(extra)")
            log.check("cull keeps a clearly more emotional moment", extra.contains { $0.0 == 3 && $0.1 == "emotion" }, "\(extra)")
            log.check("cull still drops a plain duplicate", !extra.contains { $0.0 == 1 }, "\(extra)")
            log.check("framing from the face size", Culler.shotType(faceHeight: 0.35, faces: 1) == "close" && Culler.shotType(faceHeight: 0.18, faces: 2) == "medium"
                      && Culler.shotType(faceHeight: 0.05, faces: 2) == "full" && Culler.shotType(faceHeight: 0, faces: 0) == "detail")
        }

        // ── white balance in kelvin (screenshot presets)
        let t = WBPreset.temp(forKelvin: 6500, asShot: 5500)
        log.check("kelvin → Temp: 6500 K on a 5500 K photo is warmer", t > 0 && abs(WBPreset.kelvin(forTemp: t, asShot: 5500) - 6500) < 150, "temp \(Int(t))")

        log.lines.append(log.fails == 0 ? "RESULT PASS" : "RESULT FAIL (\(log.fails))")
        print(log.lines.joined(separator: "\n"))
        exit(log.fails == 0 ? 0 : 1)
    }
}
