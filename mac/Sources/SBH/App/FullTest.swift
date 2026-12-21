import Foundation
import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Build-machine end-to-end test (launch argument -SBHFullTest YES). Drives every feature the way a click
/// would, through AppState, checks that each one did what it says, and times how fast the app answers.
/// Writes sbh-fulltest.txt to the temporary folder, then quits.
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

extension AppState {
    /// Waits on the main actor until `done` is true or the time runs out. Returns whether it finished.
    private func waitFor(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    /// Draws the current develop image into pixels, as the screen would, and returns a small fingerprint.
    private func drawNow(_ ctx: CIContext, width: Double = 1600) -> [UInt8] {
        guard let img = lastRendered ?? displayImage, img.extent.width > 0 else { return [] }
        let k = width / Double(img.extent.width)
        let scaled = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let r = scaled.extent.integral
        guard let cg = ctx.createCGImage(scaled, from: r) else { return [] }
        // fingerprint: a 16 × 16 overview plus a 48 × 48 patch from the middle at full detail
        // (so sharpening, noise reduction and grain, which barely move the average, still show)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)
        let all = CIImage(cgImage: cg)
        let small = all.transformed(by: CGAffineTransform(scaleX: 16 / Double(cg.width), y: 16 / Double(cg.height)))
        var px = [UInt8](repeating: 0, count: 16 * 16 * 4)
        ctx.render(small, toBitmap: &px, rowBytes: 64, bounds: CGRect(x: 0, y: 0, width: 16, height: 16), format: .RGBA8, colorSpace: cs)
        var patch = [UInt8](repeating: 0, count: 48 * 48 * 4)
        let mid = CGRect(x: Double(cg.width / 2 - 24), y: Double(cg.height / 2 - 24), width: 48, height: 48)
        ctx.render(all, toBitmap: &patch, rowBytes: 48 * 4, bounds: mid, format: .RGBA8, colorSpace: cs)
        return px + patch
    }

    func runFullSelfTest() {
        Task { @MainActor in
            let log = FullTestLog()
            // -SBHFullTestHidden YES: run without the window on screen (GitHub's virtual Macs can crash inside
            // Apple's own window drawing); every check drives AppState and the engine, not the window
            if UserDefaults.standard.bool(forKey: "SBHFullTestHidden") {
                NSApp.windows.forEach { $0.orderOut(nil) }
                log.info("window hidden for this run (the virtual Mac crashed while drawing it)")
            }
            await fullTestBody(log)
            log.lines.insert("RESULT \(log.fails == 0 ? "PASS" : "FAIL") — \(log.fails) failed, \(log.slow) slow", at: 0)
            try? log.lines.joined(separator: "\n").write(toFile: FullTestLog.path, atomically: true, encoding: .utf8)
            library?.saveNow()
            exit(0)
        }
    }

    private func fullTestBody(_ log: FullTestLog) async {
        guard let lib = library else { log.check("library is open", false); return }
        // draw with the app's own GPU context, as the Develop screen does, once the launch warm-up has finished
        let ctx = Engine.shared.context
        Engine.shared.warmUp(wait: true)
        let dp = DeviceProfile.shared
        log.info("this Mac: " + dp.summary.replacingOccurrences(of: "\n", with: " | "))
        log.check("MacBook Air (M4, 15-inch) is known to have no fan", DeviceProfile.isFanless("Mac16,13") && !DeviceProfile.isFanless("Mac16,7"))
        log.check("8 GB Mac works in Light mode", DeviceProfile.tier(ram: 8, perfCores: 4, fanless: true, chip: "Apple M2") == .light)
        log.check("16 GB MacBook Air works Balanced", DeviceProfile.tier(ram: 16, perfCores: 4, fanless: true, chip: "Apple M4") == .standard)
        log.check("MacBook Pro M4 Pro 24 GB gets Full power", DeviceProfile.tier(ram: 24, perfCores: 10, fanless: false, chip: "Apple M4 Pro") == .pro)
        log.check("background work never takes more than the Mac's limit", dp.workersNow >= 1 && dp.workersNow <= dp.maxWorkers)
        let originalCount = lib.photos.count
        log.check("library has photos", originalCount >= 3, "\(originalCount) photos")
        let real = lib.photos.filter { FileManager.default.fileExists(atPath: lib.url(for: $0).path) }
        guard real.count >= 3 else { log.check("photo files exist", false); return }
        let a = real[0], b = real[1], c = real[2]

        // ───────── Add without copying (photos stay on a NAS / external disk)
        do {
            let fm = FileManager.default
            let nas = fm.temporaryDirectory.appendingPathComponent("bildfang-nas-test", isDirectory: true)
            try? fm.removeItem(at: nas); try? fm.createDirectory(at: nas, withIntermediateDirectories: true)
            let ext = lib.url(for: a).pathExtension
            let src = nas.appendingPathComponent("nas-photo.\(ext)")
            try? fm.copyItem(at: lib.url(for: a), to: src)
            func countOriginals() -> Int { (fm.enumerator(at: lib.originals, includingPropertiesForKeys: nil)?.allObjects.count) ?? 0 }
            let before = countOriginals()
            var done = false, addedIDs: [UUID] = []
            lib.importFiles([nas], copy: false) { ids, _, _ in addedIDs = ids; done = true }
            _ = await waitFor(20) { done }
            let added = addedIDs.first.flatMap { lib.photo($0) }
            log.check("Add without copying: the photo is in the library", added != nil && addedIDs.count == 1)
            log.check("Add without copying: nothing is copied to this computer", countOriginals() == before, "\(countOriginals() - before) new files in Originals")
            if let p = added {
                log.check("Add without copying: Bildfang reads the photo where it is", lib.url(for: p).standardizedFileURL.path == src.standardizedFileURL.path && p.linked != nil)
                let img = Engine.shared.source(url: lib.url(for: p), isRaw: p.isRaw, maxPixels: 1024, settings: DevelopSettings())
                log.check("Add without copying: the photo opens and develops", img.map { $0.extent.width > 0 } ?? false)
                setActive(p.id)
                _ = await waitFor(10) { self.proxy != nil }
                log.check("Add without copying: opens in Develop", proxy != nil)
                // the catalog keeps where the photo is (it must still open after Bildfang restarts)
                let again = (try? JSONEncoder.sbh.encode(p)).flatMap { try? JSONDecoder.sbh.decode(Photo.self, from: $0) }
                log.check("Add without copying: the catalog remembers where it is", again?.linked == p.linked && again.map { lib.url(for: $0) == lib.url(for: p) } ?? false)
                setActive(a.id)
                // NAS disconnected: no crash, the photo is reported as not available
                let moved = nas.appendingPathComponent("away.\(ext)")
                try? fm.moveItem(at: src, to: moved)
                log.check("Add without copying: a disconnected folder is noticed", !lib.isAvailable(p))
                try? fm.moveItem(at: moved, to: src)
                // removing the photo from Bildfang never deletes the file on the NAS
                lib.remove([p.id], deleteFiles: true)
                log.check("Add without copying: removing it never deletes the original", fm.fileExists(atPath: src.path) && lib.photo(p.id) == nil)
            }
            try? fm.removeItem(at: nas)
            // a tampered linked path is refused
            log.check("Add without copying: unsafe linked paths are refused", Library.linkedURL("/Volumes/NAS/../../etc/passwd") == nil && Library.linkedURL("relative/x.jpg") == nil && Library.linkedURL("/Volumes/NAS/a.ARW") != nil)
        }

        // ───────── Library: rating, flags, labels, keywords
        module = .library
        setActive(a.id)
        log.time("rate a photo", 30) { setRating(4) }
        log.check("rating", lib.photo(a.id)?.rating == 4)
        setRating(0); log.check("remove rating", lib.photo(a.id)?.rating == 0)
        log.time("flag a photo", 30) { setFlag(1) }
        log.check("pick flag", lib.photo(a.id)?.flag == 1)
        setFlag(-1); log.check("reject flag", lib.photo(a.id)?.flag == -1)
        setFlag(0); log.check("unflag", lib.photo(a.id)?.flag == 0)
        setLabel("red"); log.check("colour label", lib.photo(a.id)?.label == "red")
        setLabel("red"); log.check("same label again removes it", lib.photo(a.id)?.label == "")
        addKeywords(["wedding", "bride"]); log.check("add keywords", lib.photo(a.id)?.keywords == ["bride", "wedding"])
        removeKeyword("bride"); log.check("remove keyword", lib.photo(a.id)?.keywords == ["wedding"])

        // several selected photos at once
        selection = [a.id, b.id, c.id]
        setRating(3)
        log.check("rating applies to the whole selection", [a, b, c].allSatisfy { lib.photo($0.id)?.rating == 3 })
        setFlag(1)
        log.check("flag applies to the whole selection", [a, b, c].allSatisfy { lib.photo($0.id)?.flag == 1 })

        // ───────── Collections, filters, search, sort
        let col = PhotoCollection(name: "Test Album", photoIDs: [a.id, b.id])
        lib.collections.append(col)
        filter = LibraryFilter(); filter.source = col.id.uuidString
        log.check("collection shows its photos", Set(visible.map(\.id)) == [a.id, b.id], "\(visible.count) shown")
        filter = LibraryFilter(); filter.source = "picks"
        log.check("filter: picks", visible.count >= 3 && visible.allSatisfy { $0.flag == 1 })
        filter = LibraryFilter(); filter.minRating = 3
        log.check("filter: 3 stars and up", visible.count >= 3 && visible.allSatisfy { $0.rating >= 3 })
        filter = LibraryFilter(); filter.text = String(a.name.prefix(5))
        log.check("search by file name", visible.contains { $0.id == a.id })
        filter = LibraryFilter(); filter.keyword = "wedding"
        log.check("filter by keyword", visible.map(\.id) == [a.id])
        filter = LibraryFilter(); filter.flag = 4
        log.check("filter: rejected only", visible.allSatisfy { $0.flag == -1 })
        filter = LibraryFilter()
        for s in SortOrder.allCases {
            sort = s
            log.check("sort: \(s.rawValue)", visible.count == lib.photos.count)
        }
        sort = .name
        let names = visible.map(\.name)
        log.check("sort by name is in order", names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        sort = .captured
        let n = counts
        log.check("sidebar counts", n.all == lib.photos.count && n.picks >= 3, "all \(n.all), picks \(n.picks)")

        // ───────── Develop: open a photo and time how fast it appears
        setActive(a.id)
        var t0 = CFAbsoluteTimeGetCurrent()
        setModule(.develop)
        let opened = await waitFor(20) { displayImage != nil }
        log.record("open a photo in Develop (decode + first render)", ms: (CFAbsoluteTimeGetCurrent() - t0) * 1000, limit: 2500)
        log.check("photo opens in Develop", opened)
        guard opened else { return }
        settings = DevelopSettings(); render()
        _ = drawNow(ctx)                                  // warm up the GPU pipeline
        let base = log.time("draw the photo (1600 px)", 400) { drawNow(ctx) }

        // every slider group: change it, draw, the picture must change, and it must be quick
        typealias Edit = (name: String, change: (inout DevelopSettings) -> Void)
        var edits: [Edit] = []
        edits.append(("Exposure", { $0.exposure = 0.8 }))
        edits.append(("Contrast", { $0.contrast = 50 }))
        edits.append(("Highlights", { $0.highlights = -80 }))
        edits.append(("Shadows", { $0.shadows = 70 }))
        edits.append(("Whites", { $0.whites = 40 }))
        edits.append(("Blacks", { $0.blacks = -40 }))
        edits.append(("Temperature", { $0.temp = 40 }))
        edits.append(("Tint", { $0.tint = 30 }))
        edits.append(("Vibrance", { $0.vibrance = 60 }))
        edits.append(("Saturation", { $0.saturation = -60 }))
        edits.append(("Texture", { $0.texture = 60 }))
        edits.append(("Clarity", { $0.clarity = 60 }))
        edits.append(("Dehaze", { $0.dehaze = 50 }))
        edits.append(("Tone curve", { $0.curveRGB = [CurvePoint(0, 0.2), CurvePoint(0.5, 0.7), CurvePoint(1, 1)] }))
        edits.append(("HSL", { $0.hsl.sat = [80, 80, 80, 80, 80, 80, 80, 80]; $0.hsl.hue[3] = 60 }))
        edits.append(("Colour grading", { $0.grading.shadows.hue = 200; $0.grading.shadows.sat = 60; $0.grading.highlights.hue = 40; $0.grading.highlights.sat = 60 }))
        edits.append(("Black & white", { $0.bw = true }))
        edits.append(("Sharpening", { $0.sharpenAmount = 120 }))
        edits.append(("Noise reduction", { $0.nrLuminance = 60; $0.nrColor = 60 }))
        edits.append(("Vignette", { $0.vignetteAmount = -60 }))
        edits.append(("Grain", { $0.grainAmount = 60 }))
        edits.append(("Glow", { $0.glowAmount = 80; $0.glowThreshold = 30 }))
        edits.append(("Starburst", { $0.starAmount = 90; $0.starThreshold = 40 }))
        edits.append(("Lens vignetting", { $0.lensVignetting = 80 }))
        edits.append(("Distortion", { $0.lensDistortion = 40 }))
        edits.append(("Transform", { $0.tVertical = 30 }))
        edits.append(("Rotate", { $0.angle = 8 }))
        edits.append(("Calibration", { $0.calibration.redHue = 60; $0.calibration.blueSat = 80 }))
        var worst = 0.0, total = 0.0
        for e in edits {
            let name = e.name
            var s = DevelopSettings(); e.change(&s)
            settings = s
            let t = CFAbsoluteTimeGetCurrent()
            render()
            let fp = drawNow(ctx)
            let ms = (CFAbsoluteTimeGetCurrent() - t) * 1000
            worst = max(worst, ms); total += ms
            log.check("slider: \(name) changes the picture", !fp.isEmpty && fp != base, String(format: "%.0f ms", ms))
        }
        log.record("slider response, average", ms: total / Double(edits.count), limit: 250)
        log.record("slider response, slowest", ms: worst, limit: 800)

        // everything at once (the heaviest realistic edit)
        var heavy = DevelopSettings()
        for e in edits { e.change(&heavy) }
        settings = heavy
        log.time("all effects at once, render + draw", 1200) { render(); _ = drawNow(ctx) }
        settings = DevelopSettings(); render()

        // ───────── History: commit, undo, redo
        settings.exposure = 0.5; commit("Exposure")
        settings.contrast = 20; commit("Contrast")
        let steps = history.count
        undo(); log.check("undo", settings.exposure == 0.5 && settings.contrast == 0)
        redo(); log.check("redo", settings.contrast == 20)
        gotoHistory(0); log.check("click an old history step", settings == history[0].settings)
        gotoHistory(steps - 1)
        log.check("edits are saved to the photo", lib.photo(a.id)?.settings.contrast == 20)

        // ───────── Crop & straighten
        tool = .crop
        setAspect("1:1")
        let fs = frameSize
        let ratio = settings.crop.w * Double(fs.width) / max(settings.crop.h * Double(fs.height), 1)
        log.check("crop to 1:1", abs(ratio - 1) < 0.02, String(format: "ratio %.3f", ratio))
        setAspect("4:5"); swapCropOrientation()
        settings.angle = 4
        tool = .none
        log.check("crop is committed to history", history.last?.label == "Crop & Straighten")
        tool = .crop; settings.angle = 12; cancelCrop()
        log.check("cancel crop puts it back", settings.angle == 4)
        resetSettings()
        log.check("reset", settings.crop == DevelopSettings().crop && settings.contrast == 0)

        // ───────── Masks
        addShapeMask(.radial); addShapeMask(.linear); addShapeMask(.brush)
        addRangeMask(.luminance); addRangeMask(.color)
        log.check("radial, linear, brush, luminance and colour masks", settings.masks.count == 5)
        log.check("new masks start with no adjustment", settings.masks.allSatisfy { $0.adj == LocalAdjust() })
        updateMask(settings.masks.first?.id) { $0.adj.exposure = 1.5 }
        log.time("render with 5 masks", 600) { render(); _ = drawNow(ctx) }
        showMaskOverlay = true; tool = .mask; selectedMask = settings.masks.first?.id
        render(); log.check("mask overlay draws", !drawNow(ctx).isEmpty)
        showMaskOverlay = false; tool = .none
        for kind in [MaskKind.subject, .sky, .people] {
            let before = settings.masks.count
            t0 = CFAbsoluteTimeGetCurrent()
            createAIMask(kind)
            _ = await waitFor(30) { busyMessage == nil }
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            if settings.masks.count > before { log.check("AI mask: \(kind.title)", true, String(format: "%.0f ms", ms)) }
            else { log.info("AI mask: \(kind.title) found nothing in this test photo (\(toast ?? "no message"))") }
        }
        // People masks: each person and parts of a person
        if let src = proxy, let p = active {
            let key = "\(p.id)-\(Int(src.extent.width))x\(Int(src.extent.height))"
            t0 = CFAbsoluteTimeGetCurrent()
            if let found = try? Engine.shared.scanPeople(src, key: key) {
                log.check("People: \(found.count) found, \(found.filter(\.hasFace).count) with a face", !found.isEmpty,
                          String(format: "%.0f ms", (CFAbsoluteTimeGetCurrent() - t0) * 1000))
                for parts: Set<PersonPart> in [[.entire], [.faceSkin], [.hair], [.eyes, .lips], [.clothes], [.bodySkin]] {
                    let before = settings.masks.count
                    createPeopleMask(people: [1], parts: parts)
                    _ = await waitFor(30) { busyMessage == nil }
                    let names = parts.map(\.title).sorted().joined(separator: ", ")
                    if settings.masks.count > before { log.check("People mask: Person 1 · \(names)", true) }
                    else { log.info("People mask: Person 1 · \(names): \(toast ?? "nothing found")") }
                }
            } else { log.info("People: none in this test photo") }
        }
        if let id = settings.masks.first?.id { let k = settings.masks.count; deleteMask(id); log.check("delete mask", settings.masks.count == k - 1) }

        // ───────── Spot removal
        settings.spots.append(Spot(x: 0.3, y: 0.3, sx: 0.6, sy: 0.6, r: 0.04))
        settings.spots.append(Spot(x: 0.7, y: 0.4, sx: 0.2, sy: 0.7, r: 0.03, heal: false))
        commit("Spots")
        log.time("render with heal + clone spots", 600) { render(); _ = drawNow(ctx) }
        log.check("spots saved", lib.photo(a.id)?.settings.spots.count == 2)
        resetSettings()

        // ───────── Auto tone, white balance, before/after, zoom
        autoTone()
        log.check("auto tone changes settings", settings != DevelopSettings())
        resetSettings()
        tool = .wb; pickWhiteBalance(atSource: CGPoint(x: 0.5, y: 0.5))
        log.info("white balance picker: temp \(settings.temp), tint \(settings.tint)")
        setWhiteBalance("Tungsten"); log.check("WB preset Tungsten makes it cooler", settings.temp < 0, "temp \(settings.temp)")
        setWhiteBalance("Shade"); log.check("WB preset Shade makes it warmer", settings.temp > 0, "temp \(settings.temp)")
        setWhiteBalance("Auto"); log.info("auto white balance: temp \(settings.temp), tint \(settings.tint) (\(whiteBalanceName))")
        setWhiteBalance("As Shot"); log.check("WB As Shot", settings.temp == 0 && settings.tint == 0 && whiteBalanceName == "As Shot")
        tool = .none
        settings.exposure = 1
        before = true; render(); log.check("before view", await waitFor(15) { beforeImage != nil })
        before = false; split = true; render(); log.check("split before/after", await waitFor(15) { beforeImage != nil })
        split = false
        // Screen safety: 40 quick edits in a row (like dragging a slider) must queue up as one render, not 40,
        // and the screen picture must catch up with the last one quickly.
        do {
            let t0 = Date()
            for i in 0..<40 { var st = settings; st.exposure = Double(i % 10) / 20; previewSettings = st; render() }
            previewSettings = nil; render()
            let idle = await waitFor(20) { bakeIdle }
            log.check("40 quick edits settle without piling up (\(String(format: "%.1f", Date().timeIntervalSince(t0))) s)", idle)
            log.check("screen shows a finished picture after quick edits", displayImage != nil)
        }
        split = false
        t0 = CFAbsoluteTimeGetCurrent()
        toggleZoom(at: CGPoint(x: 0.5, y: 0.5))
        let fullOK = await waitFor(20) { !loading } && zoom == 1
        log.record("zoom to 100 % (full resolution)", ms: (CFAbsoluteTimeGetCurrent() - t0) * 1000, limit: 3000)
        log.check("zoom to 100 %", fullOK)
        toggleZoom(); log.check("zoom back to fit", zoom == nil)
        if canvasSize.width < 10 { canvasSize = CGSize(width: 1200, height: 800) }
        zoomBy(1.25, anchor: CGPoint(x: 100, y: 100)); log.check("zoom in a step (keeps the point under the cursor)", (zoom ?? 0) > fitZoom)
        let z1 = zoom ?? 0
        panBy(dx: -40, dy: -30); log.check("pan while zoomed", pan.x >= 0 && pan.x <= 1 && pan.y >= 0 && pan.y <= 1)
        zoomBy(1 / 1.25); log.check("zoom out a step", (zoom ?? 0) < z1)
        setZoom(nil); log.check("zoom to fit", zoom == nil)

        // ───────── Presets
        var changed = 0
        for p in Presets.builtin {
            resetSettings()
            applyPreset(p.dict, name: p.name, look: true)
            render()
            if drawNow(ctx) != base { changed += 1 } else { log.check("preset \(p.id) changes the picture", false) }
        }
        log.check("all \(Presets.builtin.count) built-in presets change the picture", changed == Presets.builtin.count)

        // dark saturated clothes (navy suit) must not turn electric under any look
        do {
            let lin = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
            func satOf(_ c: (Double, Double, Double)) -> Double {
                let mx = max(c.0, c.1, c.2), mn = min(c.0, c.1, c.2); return mx > 0 ? (mx - mn) / mx : 0
            }
            // in gamut navy, and a RAW-style navy that lies outside sRGB (negative red)
            let navies: [(Double, Double, Double)] = [(0.010, 0.013, 0.070), (-0.006, 0.010, 0.085)]
            var worst = ("", 0.0)
            for (ni, n) in navies.enumerated() {
                let src = CIImage(color: CIColor(red: n.0, green: n.1, blue: n.2, alpha: 1, colorSpace: lin)!)
                    .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
                let plain = Engine.shared.developed(src, DevelopSettings(), Engine.Options())
                let s0 = satOf(Engine.shared.sample(plain, at: CGPoint(x: 32, y: 32), radius: 8))
                for p in Presets.builtin where !p.folder.contains("Effects") {
                    let st = SettingsDict.applyLook(p.dict, to: DevelopSettings())
                    let out = Engine.shared.sample(Engine.shared.developed(src, st, Engine.Options()), at: CGPoint(x: 32, y: 32), radius: 8)
                    let grow = satOf(out) - s0
                    if grow > worst.1 { worst = ("\(p.name) (navy \(ni + 1))", grow) }
                }
            }
            log.check("navy suit stays navy under every preset", worst.1 < 0.12, worst.1 > 0 ? String(format: "most: %@ +%.2f", worst.0, worst.1) : "")
        }

        // Shadows +100 must not leave a halo at an edge (dark suit against a bright wall)
        do {
            let lin = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
            let dark = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1, colorSpace: lin)!).cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 600))
            let bright = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1, colorSpace: lin)!).cropped(to: CGRect(x: 500, y: 0, width: 500, height: 600))
            let edge = bright.composited(over: dark)
            var st = DevelopSettings(); st.shadows = 100; st.highlights = -60
            let out = Engine.shared.developed(edge, st, Engine.Options())
            func y(_ x: Double) -> Double { let c = Engine.shared.sample(out, at: CGPoint(x: x, y: 300), radius: 4); return 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }
            let darkNear = y(490), darkFar = y(100), brightNear = y(510), brightFar = y(900)
            log.check("shadows lift the dark side", darkFar > 0.03, String(format: "%.3f", darkFar))
            log.check("shadows / highlights leave no halo at edges",
                      abs(darkNear - darkFar) < 0.25 * darkFar && abs(brightNear - brightFar) < 0.08 * brightFar,
                      String(format: "dark %.3f/%.3f bright %.3f/%.3f", darkNear, darkFar, brightNear, brightFar))
        }

        // Balance Tone: blown highlights get recovered, crushed shadows get opened
        do {
            let lin = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
            let ramp = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 1200, y: 0),
                "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 1, colorSpace: lin)!,
                "inputColor1": CIColor(red: 1.8, green: 1.7, blue: 1.6, alpha: 1, colorSpace: lin)!,
            ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 800))
            var st = DevelopSettings(); st.exposure = 0.5
            let before = Engine.shared.toneStats(ramp, st, faces: [])
            let rep = log.time("Balance Tone (one photo)", 1500) { Engine.shared.balanceTone(ramp, st, faces: []) }
            let after = Engine.shared.toneStats(ramp, rep.settings, faces: [])
            log.check("Balance Tone recovers blown highlights", after.clipHigh < before.clipHigh * 0.6,
                      String(format: "clipped %.1f%% → %.1f%% (%@)", before.clipHigh * 100, after.clipHigh * 100, rep.notes.joined(separator: ", ")))
            // an underexposed scene with a real band of near-black shadow (a dark suit, hair) next to the ramp
            let shadowBand = CIImage(color: CIColor(red: 0.003, green: 0.003, blue: 0.003, alpha: 1, colorSpace: lin)!)
                .cropped(to: CGRect(x: 0, y: 0, width: 300, height: 800))
            let darkScene = shadowBand.composited(over: ramp)
            var dark = DevelopSettings(); dark.exposure = -2.5
            let d0 = Engine.shared.toneStats(darkScene, dark, faces: [])
            let drep = Engine.shared.balanceTone(darkScene, dark, faces: [])
            let d1 = Engine.shared.toneStats(darkScene, drep.settings, faces: [])
            log.check("Balance Tone opens crushed shadows", d1.crushed < d0.crushed && drep.settings.shadows > 0,
                      String(format: "black %.1f%% → %.1f%%", d0.crushed * 100, d1.crushed * 100))
            let clean = Engine.shared.balanceTone(ramp, rep.settings, faces: [])
            log.check("Balance Tone is stable (running it again changes little)", abs(clean.settings.highlights - rep.settings.highlights) <= 20 && abs(clean.settings.shadows - rep.settings.shadows) <= 20)
        }
        let presetsBefore = lib.presets.count
        savePreset(name: "Test Look", folder: "Test", groups: Set(SettingGroups.all.map(\.name)))
        log.check("save your own preset", lib.presets.count == presetsBefore + 1)

        // installing Lightroom presets (.xmp and .lrtemplate)
        let pdir = FileManager.default.temporaryDirectory.appendingPathComponent("bildfang-test-presets-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: pdir, withIntermediateDirectories: true)
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
         <rdf:Description xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+0.50" crs:Contrast2012="-12"
          crs:HueAdjustmentOrange="-8" crs:SaturationAdjustmentBlue="-20" crs:SplitToningShadowHue="210" crs:SplitToningShadowSaturation="15" crs:ConvertToGrayscale="False">
          <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Test XMP Look</rdf:li></rdf:Alt></crs:Name>
          <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">Test Pack</rdf:li></rdf:Alt></crs:Group>
          <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 20</rdf:li><rdf:li>128, 128</rdf:li><rdf:li>255, 240</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
         </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        let lua = """
        s = { id = "X", internalName = "Lua Look", title = "Lua Look", type = "Develop",
          value = { settings = { Clarity2012 = 15, IncrementalTemperature = 12, Vibrance = 20,
            ToneCurvePV2012 = { 0, 0, 128, 140, 255, 255, }, }, uuid = "X", }, version = 0, }
        """
        try? xmp.write(to: pdir.appendingPathComponent("look.xmp"), atomically: true, encoding: .utf8)
        try? lua.write(to: pdir.appendingPathComponent("look.lrtemplate"), atomically: true, encoding: .utf8)
        let installed = importPresets([pdir])
        let xp = lib.presets.first { $0.name == "Test XMP Look" }
        let lp = lib.presets.first { $0.name == "Lua Look" }
        log.check("install Lightroom presets (.xmp + .lrtemplate)", installed == 2 && xp != nil && lp != nil, "\(installed) installed")
        if let xp {
            let t = SettingsDict.apply(xp.dict, to: DevelopSettings())
            log.check("XMP preset values read correctly", xp.folder == "Imported / Test Pack" && t.exposure == 0.5 && t.contrast == -12
                      && t.hsl.hue[1] == -8 && t.hsl.sat[5] == -20 && t.grading.shadows.hue == 210 && t.curveRGB.count == 3 && !t.bw)
        }
        if let lp {
            let t = SettingsDict.apply(lp.dict, to: DevelopSettings())
            log.check("lrtemplate preset values read correctly", t.clarity == 15 && t.temp == 12 && t.vibrance == 20 && t.curveRGB.count == 3)
        }
        lib.presets.removeAll { $0.name == "Test XMP Look" || $0.name == "Lua Look" }
        try? FileManager.default.removeItem(at: pdir)

        // ───────── Copy / paste / sync / previous / snapshots / virtual copy
        resetSettings(); settings.exposure = 0.7; settings.temp = 15; commit("Look")
        copySettings(Set(SettingGroups.all.map(\.name)))
        setActive(b.id)
        _ = await waitFor(20) { displayImage != nil }
        pasteSettings()
        log.check("copy & paste settings", lib.photo(b.id)?.settings.exposure == 0.7 && lib.photo(b.id)?.settings.temp == 15)
        resetSettings()
        applyPrevious()
        log.check("previous settings", settings.exposure == 0.7)
        module = .library
        setActive(a.id); selection = [a.id, b.id, c.id]
        syncSettings(Set(SettingGroups.all.map(\.name)))
        log.check("sync to selected photos", [b, c].allSatisfy { lib.photo($0.id)?.settings.exposure == 0.7 })
        setModule(.develop)
        newSnapshot("Before colour")
        log.check("snapshot", lib.photo(a.id)?.snapshots.last?.name == "Before colour")
        let countBeforeVC = lib.photos.count
        virtualCopy()
        log.check("virtual copy", lib.photos.count == countBeforeVC + 1 && active?.virtualCopy != nil)
        let vc = activeID

        // ───────── Export: every format, resize and watermark
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("sbh-fulltest-export", isDirectory: true)
        try? FileManager.default.removeItem(at: outDir)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        if let p = lib.photo(a.id) {
            for f in Engine.ExportOptions.Format.allCases {
                var o = Engine.ExportOptions(); o.format = f
                o.resize = f == .jpeg; o.longEdge = 1200
                o.watermark = f == .jpeg
                o.space = f == .heic ? .p3 : .srgb
                let ext = f.fileExtension
                let dest = outDir.appendingPathComponent("export.\(ext)")
                do {
                    try log.time("export \(f.rawValue)", 6000) { try Engine.shared.export(p, sourceURL: lib.url(for: p), maskDir: lib.masksDir, to: dest, options: o) }
                    let src = CGImageSourceCreateWithURL(dest as CFURL, nil)
                    let props = src.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
                    let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
                    let srcProps = CGImageSourceCreateWithURL(lib.url(for: p) as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
                    let sw = srcProps?[kCGImagePropertyPixelWidth] as? Int ?? 0, sh = srcProps?[kCGImagePropertyPixelHeight] as? Int ?? 0
                    let ok = w > 0 && h > 0 && (f == .jpeg ? max(w, h) == 1200 : (w == sw && h == sh))
                    log.check("export \(f.rawValue) makes a readable file at the right size", ok, "\(w)×\(h), original \(sw)×\(sh)")
                } catch { log.check("export \(f.rawValue)", false, error.localizedDescription) }
            }
        }

        // ───────── Instagram story size with a logo watermark
        if let p = lib.photo(a.id) {
            let logoURL = outDir.appendingPathComponent("logo.png")
            if let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
                if let cg = ctx.makeImage(), let d = CGImageDestinationCreateWithURL(logoURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(d, cg, nil); CGImageDestinationFinalize(d)
                }
            }
            var o = Engine.ExportOptions(); o.social = 2; o.socialFit = 1; o.watermark = true; o.watermarkText = ""
            o.logoPath = logoURL.path; o.logoSize = 20; o.watermarkOpacity = 100; o.watermarkPos = 4; o.outputSharpen = 1
            let dest = outDir.appendingPathComponent("story.jpg")
            do {
                try Engine.shared.export(p, sourceURL: lib.url(for: p), maskDir: lib.masksDir, to: dest, options: o)
                let cg = CGImageSourceCreateWithURL(dest as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                log.check("story export is 1080×1920", cg?.width == 1080 && cg?.height == 1920, "\(cg?.width ?? 0)×\(cg?.height ?? 0)")
                var px = [UInt8](repeating: 0, count: 4)
                if let cg, let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    // pixel (148, 94) from the top left: inside the logo
                    c.draw(cg, in: CGRect(x: -148, y: -(1920 - 1 - 94), width: 1080, height: 1920))
                }
                log.check("logo is drawn at the top left", px[0] > 200 && px[1] < 60 && px[2] < 60, "\(px)")
            } catch { log.check("story export", false, error.localizedDescription) }
        }

        // ───────── People: face model and grouping
        let fc = FaceID.shared.selfCheck()
        log.check("face model (Core ML) gives the same prints as the original", fc > 0.98, String(format: "%.4f", fc))
        log.check("face prints survive saving (encode / decode)", FaceGroups.cos(FaceGroups.decode(FaceGroups.encode([0.6, -0.8, 0, 0])), [0.6, -0.8, 0, 0]) > 0.999)

        // ───────── Multi-camera sync
        log.check("camera clock offsets are read", CameraSync.parse("+1:02:03") == 3723 && CameraSync.parse("-0:00:30") == -30 && CameraSync.parse("90") == 90 && CameraSync.parse("-5m") == -300 && CameraSync.parse("abc") == nil)
        do {
            let t0 = Date()
            var pa = Photo(file: "a.jpg", name: "a"); pa.captured = t0
            var pb = Photo(file: "b.jpg", name: "b"); pb.captured = t0.addingTimeInterval(-3715)
            let sh = CameraSync.shiftFromPair(reference: pa, other: pb)
            CameraSync.setShift(&pb, sh); CameraSync.setShift(&pb, sh)
            log.check("two photos of the same moment line the clocks up", abs(pb.captured.timeIntervalSince(pa.captured)) < 0.5, CameraSync.format(sh))
            let ref = CameraSync.Stats(r: 0.3, g: 0.3, b: 0.3, lum: 0.3, sat: 0.1), blue = CameraSync.Stats(r: 0.2, g: 0.25, b: 0.3, lum: 0.2, sat: 0.2)
            let d = CameraSync.match(ref, blue)
            log.check("colour match warms and brightens a cool, dark camera", d.temp > 0 && d.exposure > 0, "temp \(d.temp), exp \(d.exposure)")
        }

        // ───────── Client gallery (proofing)
        do {
            let tpl = Proofing.template()
            log.check("client gallery page is in the app", tpl?.contains("/*DATA*/") == true)
            let order = lib.photos.map(\.id)
            let g = Proofing.remember(lib, title: "Self test", ids: order)
            let page = tpl.flatMap { Proofing.page(template: $0, id: g.id.uuidString, title: "A </script> B", by: "Studio", srcs: order.indices.map { String(format: "photos/%03d.jpg", $0 + 1) }) }
            log.check("client gallery page carries its data safely", page?.contains("\"photos/001.jpg\"") == true && page?.contains("A </script> B") == false)
            log.check("number ranges are written compactly", Proofing.ranges([1, 2, 3, 5, 7, 8]) == "1-3,5,7,8")
            let parsed = Proofing.parse("hi\n[BILDFANG-PICKS|\(g.id.uuidString)|Ayesha|1,3-3]")
            log.check("client selection code is read back", parsed.count == 1 && parsed[0].who == "Ayesha" && parsed[0].numbers == [1, 3])
            for id in order { lib.update(id) { $0.flag = 0 } }
            let res = Proofing.apply(lib, text: "[BILDFANG-PICKS|\(g.id.uuidString)|Ayesha|1,2,999]")
            log.check("client picks become Picks and a collection", res.count == 1 && res[0].found == min(2, order.count) && res[0].missing >= 1 && lib.photo(order[0])?.flag == 1 && res[0].collection != nil,
                      "\(res.first?.found ?? 0) found")
            log.check("unknown gallery codes change nothing", Proofing.apply(lib, text: "[BILDFANG-PICKS|nope|x|1]").first?.collection == nil)
        }

        // ───────── Night Mode
        do {
            func noisy(_ sigma: Double) -> (px: [Float], w: Int, h: Int) {
                var g = SystemRandomNumberGenerator(); let w = 600, h = 400
                var px = [Float](repeating: 1, count: w * h * 4)
                for y in 0..<h { for x in 0..<w {
                    let base = 0.2 + 0.5 * Double(x) / Double(w)
                    var n = 0.0; for _ in 0..<12 { n += Double.random(in: 0..<1, using: &g) }; n = (n - 6) * sigma
                    let v = Float(pow(min(max(base + n, 0), 1), 2.2))
                    let i = (y * w + x) * 4; px[i] = v; px[i + 1] = v; px[i + 2] = v
                } }
                return (px, w, h)
            }
            let c = noisy(0), m = noisy(0.01), hi = noisy(0.03)
            let nc = Night.noise(rgba: c.px, w: c.w, h: c.h), nm = Night.noise(rgba: m.px, w: m.w, h: m.h), nh = Night.noise(rgba: hi.px, w: hi.w, h: hi.h)
            log.check("Night Mode measures noise", nc < 0.003 && abs(nm - 0.01) < 0.004 && abs(nh - 0.03) < 0.008, String(format: "clean %.4f, 0.01 → %.4f, 0.03 → %.4f", nc, nm, nh))
            if let p = lib.photo(a.id), let src = Engine.shared.source(url: lib.url(for: p), isRaw: p.isRaw, maxPixels: 1600, settings: p.settings) {
                let r = Night.apply(Engine.shared, src: src, base: p.settings, fullLong: Double(max(p.width, p.height)), iso: p.exif.iso)
                log.check("Night Mode on a photo", r.settings.nrLuminance >= 0 && r.settings.nrLuminance <= 60, r.note)
            }
        }

        // ───────── Update check (menu + automatic)
        do {
            let j = #"{"mac":{"version":"1.10","download":"http://bad"},"windows":{"version":"1.6.0","download":""},"notes":"n"}"#.data(using: .utf8)!
            let m = UpdateCheck.parse(j, platform: "mac", current: "1.9.2")
            log.check("update check compares versions and keeps only https links", m?.newer == true && m?.download == "" && UpdateCheck.compare("1.6", "1.6.0") == 0
                      && UpdateCheck.parse(Data("x".utf8), platform: "mac", current: "1") == nil && UpdateCheck.parse(j, platform: "windows", current: "1.6")?.newer == false)
            // automatic check: announces only a newer, not-skipped version; at most once every 20 hours; can be off
            let ud = UserDefaults.standard, oldAuto = ud.object(forKey: "update.auto"), oldLast = ud.object(forKey: "update.last")
            let skipOK = m.map { UpdateCheck.shouldAnnounce($0, skipped: "") && !UpdateCheck.shouldAnnounce($0, skipped: "1.10.0") } ?? false
            ud.set(Date().timeIntervalSince1970 - 3600, forKey: "update.last"); UpdateCheck.auto = true
            let notYet = !UpdateCheck.autoDue()
            ud.set(Date().timeIntervalSince1970 - 21 * 3600, forKey: "update.last")
            let due = UpdateCheck.autoDue()
            UpdateCheck.auto = false; let off = !UpdateCheck.autoDue()
            if let v = oldAuto { ud.set(v, forKey: "update.auto") } else { ud.removeObject(forKey: "update.auto") }
            if let v = oldLast { ud.set(v, forKey: "update.last") } else { ud.removeObject(forKey: "update.last") }
            log.check("automatic update check: once a day, skip a version, can be turned off", skipOK && notYet && due && off)
        }

        // ───────── Studio branding and the welcome screen
        do {
            let oldName = Branding.name, oldTag = Branding.tagline, hadLogo = Branding.logo() != nil
            Branding.name = "  SBH – Shot by Haris "; Branding.tagline = "Wedding Photography"
            log.check("studio name is saved (trimmed)", Branding.name == "SBH – Shot by Haris" && Branding.tagline == "Wedding Photography")
            let png = FileManager.default.temporaryDirectory.appendingPathComponent("sbh-test-logo.png")
            let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            try? big.representation(using: .png, properties: [:])?.write(to: png)
            if !hadLogo {
                let ok = Branding.setLogo(from: png)
                let l = Branding.logo()
                let px = l.flatMap { $0.representations.first }.map { max($0.pixelsWide, $0.pixelsHigh) } ?? 0
                log.check("studio logo is stored, at most 512 px", ok && l != nil && px > 0 && px <= 512, "\(px) px")
                Branding.removeLogo()
                log.check("studio logo can be removed", Branding.logo() == nil)
            }
            let q1 = Branding.nextQuote(), q2 = Branding.nextQuote()
            log.check("welcome screen shows a different line each start", !q1.isEmpty && q1 != q2 && Branding.quotes.count >= 20)
            log.check("no welcome screen or branding question during automatic tests", Branding.automated && splashQuote == nil && !showBranding)
            Branding.name = oldName; Branding.tagline = oldTag
            brandChanged()
        }

        // ───────── Album design
        do {
            var shapes: [Photo] = []
            for (w, h) in [(6000, 4000), (4000, 6000), (4000, 6000), (6000, 4000), (6000, 4000), (4000, 6000), (6000, 4000), (6000, 4000), (4000, 6000), (6000, 2000), (6000, 4000)] {
                var p = Photo(file: "x.jpg", name: "x"); p.width = w; p.height = h; shapes.append(p)
            }
            let d = Album.autoLayout(shapes, size: 0, perSpread: 3)
            let placed = d.spreads.flatMap(\.photos)
            log.check("album: every photo is placed once", placed.count == shapes.count && Set(placed).count == shapes.count && d.spreads.allSatisfy { Album.templates[$0.template].count == $0.photos.count },
                      d.spreads.map { "\($0.photos.count)" }.joined(separator: " "))
            let worst = d.spreads.map { s in Album.score(s.template, s.photos.map { id in Album.photoAspect(shapes.first { $0.id.uuidString == id }!) }, d.aspect) }.max() ?? 9
            log.check("album: photos keep their shape", worst < 0.45, String(format: "worst %.2f", worst))
            let px = Album.pixels(d, dpi: 300)
            log.check("album: 12×36 at 300 dpi is 10800×3600", px.w == 10800 && px.h == 3600)
            if let p = lib.photo(a.id) {
                var real = Album.Design(); real.spreads = [Album.Spread(template: 2, photos: [p.id.uuidString, p.id.uuidString])]
                let img = Album.render(real, real.spreads[0], W: 900, H: 300) { _, le in Album.photoImage(p, url: lib.url(for: p), maskDir: lib.masksDir, longEdge: le) }
                let dest = outDir.appendingPathComponent("spread.jpg")
                do {
                    try Album.writeJPEG(img, to: dest, dpi: 25)
                    let cg = CGImageSourceCreateWithURL(dest as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                    log.check("album spread renders and saves", cg?.width == 900 && cg?.height == 300, "\(cg?.width ?? 0)×\(cg?.height ?? 0)")
                } catch { log.check("album spread renders and saves", false, error.localizedDescription) }
            }
            newAlbum(lib.photos.map(\.id))
            log.check("album opens from the library", album != nil && albums.contains { $0.id == album?.id })
            if let al = album { Album.delete(lib, al) }
            album = nil
        }

        // ───────── Thumbnails
        if let p = lib.photo(c.id) {
            Engine.shared.forget(url: lib.url(for: p))
            let th = log.time("make a grid thumbnail", 800) { Engine.shared.thumbnail(for: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 480) }
            log.check("thumbnail", th != nil)
            let key = Engine.thumbKey(p, size: 480)
            log.time("thumbnail again (from memory)", 5) { _ = Engine.shared.cachedThumbnail(key: key) }
        }

        // ───────── Survey and AI Cull
        module = .library
        selection = [a.id, b.id, c.id]
        startSurvey([a.id, b.id, c.id])
        log.check("survey opens", surveyIDs?.count == 3)
        setActive(a.id, keepSelection: true); step(1)
        log.check("survey: next photo", activeID == b.id)
        setRating(5); log.check("survey: rating acts on the photo in focus", lib.photo(b.id)?.rating == 5 && lib.photo(a.id)?.rating != 5)
        surveyRemove(c.id); log.check("survey: take one out", surveyIDs?.count == 2)
        endSurvey(); log.check("survey closes", surveyIDs == nil)

        var cullDone = false
        var o = CullOptions(); o.keepManual = false
        t0 = CFAbsoluteTimeGetCurrent()
        runCull(ids: lib.photos.map(\.id), options: o) { _ in cullDone = true }
        let culled = await waitFor(120) { cullDone }
        let perPhoto = (CFAbsoluteTimeGetCurrent() - t0) * 1000 / Double(max(lib.photos.count, 1))
        log.check("AI Cull finishes", culled)
        log.record("AI Cull, time per photo", ms: perPhoto, limit: 1500)
        log.check("AI Cull scores every photo", lib.photos.filter { FileManager.default.fileExists(atPath: lib.url(for: $0).path) }.allSatisfy { $0.cull != nil })
        filter = LibraryFilter(); filter.source = "cull-best"
        log.check("AI Cull: best shots filter", !visible.isEmpty, "\(visible.count) keepers")
        filter = LibraryFilter()
        clearCull(lib.photos.map(\.id))
        log.check("AI Cull: clear results", lib.photos.allSatisfy { $0.cull == nil })

        // ───────── Claude connector tools (same calls the Claude app makes)
        let aid = a.id.uuidString, bid = b.id.uuidString
        var calls: [(String, [String: Any])] = []
        calls.append(("sbh_status", [:]))
        calls.append(("list_photos", ["scope": "all"]))
        calls.append(("get_photo", ["id": aid]))
        calls.append(("list_presets", [:]))
        calls.append(("edit_photo", ["ids": [aid], "settings": ["exposure": 0.2], "label": "test"]))
        calls.append(("apply_preset", ["ids": [aid], "name": "Moody Matte"]))
        calls.append(("undo", [:]))
        calls.append(("set_metadata", ["ids": [aid], "rating": 2]))
        calls.append(("show_photo", ["id": aid]))
        calls.append(("select_photos", ["ids": [aid, bid]]))
        calls.append(("reset_edits", ["ids": [aid]]))
        // client privacy: Claude must never get photos, names, camera details, dates, keywords or paths
        do {
            lib.update(a.id) { $0.keywords = ["ClientSecretKeyword"]; $0.caption = "ClientSecretCaption" }
            let v = await claudeTool("view_photo", ["id": aid])
            log.check("Privacy: Claude cannot view a client photo", v.isError && !v.content.contains { ($0["type"] as? String) == "image" })
            var leaked: [String] = []
            for (t, args) in [("sbh_status", [:]), ("list_photos", ["scope": "all"]), ("get_photo", ["id": aid])] as [(String, [String: Any])] {
                let r = await claudeTool(t, args)
                let text = r.content.compactMap { $0["text"] as? String }.joined()
                for secret in [a.name, "ClientSecretKeyword", "ClientSecretCaption", lib.root.path, a.exif.camera].filter({ $0.count > 2 }) where text.contains(secret) { leaked.append("\(t): \(secret)") }
            }
            log.check("Privacy: no names, keywords, captions, camera or paths reach Claude", leaked.isEmpty, leaked.joined(separator: ", "))
            let byName = await claudeTool("get_photo", ["id": a.name])
            log.check("Privacy: photos cannot be looked up by file name", byName.isError)
            let lr = await claudeTool("view_image_file", ["path": lib.url(for: a).path])
            log.check("Privacy: Claude cannot open library files as a reference", lr.isError)
            let etc = await claudeTool("view_image_file", ["path": "/etc/hosts"])
            log.check("Privacy: Claude cannot open other files", etc.isError)
            lib.update(a.id) { $0.keywords = []; $0.caption = "" }
        }
        for (tool, args) in calls {
            let t = CFAbsoluteTimeGetCurrent()
            let r = await claudeTool(tool, args)
            let ms = (CFAbsoluteTimeGetCurrent() - t) * 1000
            let text = (r.content.first?["text"] as? String).map { String($0.prefix(80)).replacingOccurrences(of: "\n", with: " ") } ?? (r.content.first?["type"] as? String ?? "")
            log.check("Claude tool \(tool)", !r.isError, String(format: "%.0f ms%@", ms, r.isError ? " — " + text : ""))
        }

        // ───────── Claude: preset from a screenshot (values as Claude reads them off Lightroom)
        do {
            let r = await claudeTool("save_preset", ["name": "Test Screenshot Look", "ids": [aid],
                "settings": ["Exposure": 0.35, "Contrast": -12, "kelvin": 5200, "tint": 6,
                             "hsl": ["hue": [0, -8, -10], "sat": [0, -15, -20, -30, 0, -10, 0, 0], "lum": [0, 10]],
                             "curveRGB": [["x": 0, "y": 20], ["x": 255, "y": 240]], "NotASetting": 3] as [String: Any]])
            let p = lib.presets.first { $0.name == "Test Screenshot Look" }
            let t = p.map { SettingsDict.apply($0.dict, to: DevelopSettings()) }
            log.check("Claude save_preset (from screenshot values)", !r.isError && p?.folder == AppState.claudePresetFolder
                      && t?.exposure == 0.35 && t?.contrast == -12 && t?.hsl.hue.count == 8 && (t?.curveRGB.first?.y ?? 0) > 0.07 && (t?.curveRGB.first?.y ?? 1) < 0.09)
            let applied = lib.photo(a.id).map { a.id == activeID ? settings : $0.settings }
            log.check("save_preset applies it, kelvin turned into Temp", applied?.exposure == 0.35 && applied?.temp != 0)

            // match_look: a warm, faded reference picture on disk
            // Claude may only open pictures in the screenshot folders, so the reference goes where a screenshot would
            let shotDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Screenshots")
            let madeShotDir = !FileManager.default.fileExists(atPath: shotDir.path)
            try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
            let refURL = shotDir.appendingPathComponent("bildfang-ref-\(UUID().uuidString).png")
            _ = await waitFor(20) { proxy != nil }
            if let src = proxy {
                var warm = DevelopSettings(); warm.temp = 45; warm.curveRGB = [CurvePoint(0, 0.14), CurvePoint(1, 0.9)]; warm.saturation = -30
                let refImg = Engine.shared.output(src, warm, Engine.Options())
                try? Engine.shared.context.writePNGRepresentation(of: refImg, to: refURL, format: .RGBA8, colorSpace: Engine.shared.srgb)
            }
            let m = await claudeTool("match_look", ["reference_path": refURL.path, "ids": [aid], "name": "Test Matched"])
            let ms = lib.photo(a.id).map { a.id == activeID ? settings : $0.settings }
            log.check("Claude match_look copies a reference look", !m.isError && (ms?.temp ?? 0) > 10 && (ms?.curveRGB.first?.y ?? 0) > 0.05 && (ms?.saturation ?? 0) < 0,
                      ms.map { String(format: "temp %.0f, black lift %.2f, sat %.0f", $0.temp, $0.curveRGB.first?.y ?? 0, $0.saturation) } ?? "")
            let f = await claudeTool("find_screenshots", ["limit": 3])
            log.check("Claude find_screenshots", !f.isError)
            let v = await claudeTool("view_image_file", ["path": refURL.path, "size": 300])
            log.check("Claude view_image_file", !v.isError && v.content.first?["type"] as? String == "image")
            let tmpRef = FileManager.default.temporaryDirectory.appendingPathComponent("bildfang-ref.png")
            try? FileManager.default.removeItem(at: tmpRef); try? FileManager.default.copyItem(at: refURL, to: tmpRef)
            let outside = await claudeTool("view_image_file", ["path": tmpRef.path])
            log.check("Privacy: Claude cannot open pictures outside the screenshot folders", outside.isError)
            try? FileManager.default.removeItem(at: tmpRef)
            // a camera photo (it names the camera) is refused even inside the screenshot folder
            let camURL = shotDir.appendingPathComponent("bildfang-cam-\(UUID().uuidString).jpg")
            if let cg = NSImage(contentsOf: refURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let dst = CGImageDestinationCreateWithURL(camURL as CFURL, "public.jpeg" as CFString, 1, nil) {
                CGImageDestinationAddImage(dst, cg, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Canon", kCGImagePropertyTIFFModel: "EOS R5"]] as CFDictionary)
                CGImageDestinationFinalize(dst)
            }
            let cam = await claudeTool("view_image_file", ["path": camURL.path])
            log.check("Privacy: Claude cannot open a camera photo, even among screenshots", FileManager.default.fileExists(atPath: camURL.path) && cam.isError)
            try? FileManager.default.removeItem(at: camURL)
            try? FileManager.default.removeItem(at: refURL)
            if madeShotDir { try? FileManager.default.removeItem(at: shotDir) }
            lib.presets.removeAll { $0.name == "Test Screenshot Look" || $0.name == "Test Matched" }
            resetSettings([a.id])
        }

        // ───────── Keyboard
        module = .library; setActive(c.id)
        _ = KeyMap.handle(Shortcut("5"), self)
        log.check("key 5 gives five stars", lib.photo(c.id)?.rating == 5)
        _ = KeyMap.handle(Shortcut("x"), self)
        log.check("key X rejects", lib.photo(c.id)?.flag == -1)
        _ = KeyMap.handle(Shortcut("u"), self)
        log.check("key U unflags", lib.photo(c.id)?.flag == 0)

        // ───────── Light / dark look
        for m in AppearanceMode.allCases { appearance = m }
        log.check("light / dark / system appearance switch", appearance == AppearanceMode.allCases.last)

        // ───────── Remove the virtual copy (catalog only, never the original file)
        if let vc {
            let file = lib.url(for: a)
            lib.remove([vc], deleteFiles: false)
            log.check("remove a virtual copy", lib.photos.count == originalCount && FileManager.default.fileExists(atPath: file.path))
        }
        // put the library back the way it was for later screenshots
        for p in lib.photos { lib.update(p.id) { $0.rating = 0; $0.flag = 0; $0.keywords = []; $0.settings = p.name == "lights.jpg" ? $0.settings : DevelopSettings() } }
        lib.collections.removeAll { $0.id == col.id }
        lib.presets.removeAll { $0.name == "Test Look" }

        // ───────── Catalog survives a save and a reopen
        lib.saveNow()
        let reopened = try? Library(root: lib.root)
        log.check("catalog saves and reopens", reopened?.photos.count == lib.photos.count)
    }
}
