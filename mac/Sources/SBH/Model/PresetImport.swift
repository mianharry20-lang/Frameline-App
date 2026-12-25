import Foundation

/// Reads Lightroom / Camera Raw presets (.xmp, .lrtemplate, DNG "mobile presets", or a .zip of them)
/// and turns them into Editwise presets. Only the settings a preset really contains are kept, so
/// applying it changes just those sliders, like in Lightroom.
enum PresetImport {
    struct Found { var name: String; var group: String?; var dict: [String: Any] }
    struct Outcome { var presets: [Found] = []; var skipped: [String] = [] }

    static let fileExtensions: Set<String> = ["xmp", "lrtemplate", "dng", "zip"]

    static func load(_ urls: [URL]) -> Outcome {
        var out = Outcome()
        for u in urls { collect(u, parentGroup: nil, into: &out) }
        return out
    }

    private static func collect(_ url: URL, parentGroup: String?, into out: inout Outcome) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        // never follow links: a preset zip could point a link at private files elsewhere on the Mac
        if parentGroup != nil, let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]), v.isSymbolicLink == true { return }
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        if isDir.boolValue {
            let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for i in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                collect(i, parentGroup: url.lastPathComponent, into: &out)
            }
            return
        }
        let ext = url.pathExtension.lowercased()
        guard fileExtensions.contains(ext) else { return }
        if ext == "zip" {
            // zips are only opened at the top level (no zip-in-zip bombs) and only when reasonably small
            guard parentGroup == nil || !url.path.hasPrefix(fm.temporaryDirectory.path),
                  ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 200_000_000 else { out.skipped.append(url.lastPathComponent); return }
            #if os(macOS)
            let tmp = fm.temporaryDirectory.appendingPathComponent("bildfang-presets-\(UUID().uuidString)")
            try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", url.path, tmp.path]
            do { try p.run(); p.waitUntilExit() } catch { try? fm.removeItem(at: tmp); out.skipped.append(url.lastPathComponent); return }
            let before = out.presets.count
            collect(tmp, parentGroup: url.deletingPathExtension().lastPathComponent, into: &out)
            // the zip's own name is the better group than the temp folder
            for i in before..<out.presets.count where out.presets[i].group == tmp.lastPathComponent {
                out.presets[i].group = url.deletingPathExtension().lastPathComponent
            }
            try? fm.removeItem(at: tmp)
            #else
            out.skipped.append(url.lastPathComponent)   // on iPhone: unzip in the Files app first
            #endif
            return
        }
        guard ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 120_000_000,
              let data = try? Data(contentsOf: url) else { out.skipped.append(url.lastPathComponent); return }
        // DNG files carry their XMP as plain text inside the binary; only the text matters here
        let text = ext == "dng" ? String(decoding: data.prefix(4_000_000), as: UTF8.self) : String(decoding: data, as: UTF8.self)
        let fallback = url.deletingPathExtension().lastPathComponent
        if var f = parse(text, fallbackName: fallback, lua: ext == "lrtemplate") {
            if f.group == nil { f.group = parentGroup }
            out.presets.append(f)
        } else {
            out.skipped.append(url.lastPathComponent)
        }
    }

    // MARK: - Parsing

    static func parse(_ text: String, fallbackName: String, lua: Bool) -> Found? {
        let r = Reader(text: text, lua: lua)
        var d: [String: Any] = [:]

        func num(_ key: String, _ to: String, scale: Double = 1) {
            if let v = r.number(key) { d[to] = v * scale }
        }
        if let v = r.number("Exposure2012") ?? r.number("Exposure") { d["exposure"] = v }
        num("Contrast2012", "contrast"); num("Highlights2012", "highlights"); num("Shadows2012", "shadows")
        num("Whites2012", "whites"); num("Blacks2012", "blacks")
        num("Texture", "texture")
        if let v = r.number("Clarity2012") ?? r.number("Clarity") { d["clarity"] = v }
        num("Dehaze", "dehaze"); num("Vibrance", "vibrance"); num("Saturation", "saturation")
        num("IncrementalTemperature", "temp"); num("IncrementalTint", "tint")
        if let g = r.bool("ConvertToGrayscale") { d["bw"] = g }

        num("ParametricHighlights", "pcHighlights"); num("ParametricLights", "pcLights")
        num("ParametricDarks", "pcDarks"); num("ParametricShadows", "pcShadows")
        for (k, to) in [("ToneCurvePV2012", "curveRGB"), ("ToneCurvePV2012Red", "curveR"),
                        ("ToneCurvePV2012Green", "curveG"), ("ToneCurvePV2012Blue", "curveB")] {
            if let c = r.curve(k), c.count >= 2 { d[to] = c.map { ["x": $0.0 / 255, "y": $0.1 / 255] } }
        }

        let bands = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]
        var hsl: [String: Any] = [:]
        for (kind, to) in [("Hue", "hue"), ("Saturation", "sat"), ("Luminance", "lum")] {
            let vals = bands.map { r.number("\(kind)Adjustment\($0)") }
            if vals.contains(where: { $0 != nil }) { hsl[to] = vals.map { $0 ?? 0 } }
        }
        if !hsl.isEmpty {
            if hsl["hue"] == nil { hsl["hue"] = Array(repeating: 0.0, count: 8) }
            if hsl["sat"] == nil { hsl["sat"] = Array(repeating: 0.0, count: 8) }
            if hsl["lum"] == nil { hsl["lum"] = Array(repeating: 0.0, count: 8) }
            d["hsl"] = hsl
        }

        var grading: [String: Any] = [:]
        func wheel(_ name: String, hue: [String], sat: [String], lum: [String]) {
            var w: [String: Any] = [:]
            if let v = hue.lazy.compactMap({ r.number($0) }).first { w["hue"] = v }
            if let v = sat.lazy.compactMap({ r.number($0) }).first { w["sat"] = v }
            if let v = lum.lazy.compactMap({ r.number($0) }).first { w["lum"] = v }
            if !w.isEmpty { grading[name] = w }
        }
        wheel("shadows", hue: ["SplitToningShadowHue", "ColorGradeShadowHue"], sat: ["SplitToningShadowSaturation", "ColorGradeShadowSat"], lum: ["ColorGradeShadowLum"])
        wheel("midtones", hue: ["ColorGradeMidtoneHue"], sat: ["ColorGradeMidtoneSat"], lum: ["ColorGradeMidtoneLum"])
        wheel("highlights", hue: ["SplitToningHighlightHue", "ColorGradeHighlightHue"], sat: ["SplitToningHighlightSaturation", "ColorGradeHighlightSat"], lum: ["ColorGradeHighlightLum"])
        wheel("global", hue: ["ColorGradeGlobalHue"], sat: ["ColorGradeGlobalSat"], lum: ["ColorGradeGlobalLum"])
        if let v = r.number("ColorGradeBlending") { grading["blending"] = v }
        if let v = r.number("SplitToningBalance") { grading["balance"] = v }
        if !grading.isEmpty { d["grading"] = grading }

        var cal: [String: Any] = [:]
        for (k, to) in [("ShadowTint", "shadowTint"), ("RedHue", "redHue"), ("RedSaturation", "redSat"),
                        ("GreenHue", "greenHue"), ("GreenSaturation", "greenSat"), ("BlueHue", "blueHue"), ("BlueSaturation", "blueSat")] {
            if let v = r.number(k) { cal[to] = v }
        }
        if !cal.isEmpty { d["calibration"] = cal }

        if let v = r.number("Sharpness") { d["sharpenAmount"] = v }
        num("SharpenRadius", "sharpenRadius"); num("SharpenDetail", "sharpenDetail"); num("SharpenEdgeMasking", "sharpenMasking")
        num("LuminanceSmoothing", "nrLuminance"); num("ColorNoiseReduction", "nrColor")
        num("PostCropVignetteAmount", "vignetteAmount"); num("PostCropVignetteMidpoint", "vignetteMidpoint")
        num("PostCropVignetteFeather", "vignetteFeather")
        num("GrainAmount", "grainAmount"); num("GrainSize", "grainSize"); num("GrainFrequency", "grainRoughness")

        guard !d.isEmpty else { return nil }
        let name = r.title() ?? fallbackName
        return Found(name: name, group: r.group(), dict: d)
    }

    /// Finds values written either as XMP (attribute or element) or as Lua (.lrtemplate).
    private struct Reader {
        let text: String
        let lua: Bool

        func raw(_ key: String) -> String? {
            let k = NSRegularExpression.escapedPattern(for: key)
            let patterns = lua
                ? ["(?<![A-Za-z0-9_])\(k)\\s*=\\s*([^,\\n}]+)"]
                : ["crs:\(k)=\"([^\"]*)\"", "<crs:\(k)>([^<]*)</crs:\(k)>"]
            for p in patterns {
                if let m = Reader.first(p, in: text) { return m.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            return nil
        }
        func number(_ key: String) -> Double? {
            guard var s = raw(key) else { return nil }
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            if s.hasPrefix("+") { s.removeFirst() }
            return Double(s)
        }
        func bool(_ key: String) -> Bool? {
            guard let s = raw(key)?.lowercased() else { return nil }
            if s.contains("true") { return true }
            if s.contains("false") { return false }
            return nil
        }
        func curve(_ key: String) -> [(Double, Double)]? {
            let k = NSRegularExpression.escapedPattern(for: key)
            var nums: [Double] = []
            if lua {
                guard let body = Reader.first("(?<![A-Za-z0-9_])\(k)\\s*=\\s*\\{([^}]*)\\}", in: text) else { return nil }
                nums = body.split(whereSeparator: { ",\n\t ".contains($0) }).compactMap { Double($0) }
            } else {
                guard let body = Reader.first("<crs:\(k)>\\s*<rdf:Seq>([\\s\\S]*?)</rdf:Seq>", in: text) else { return nil }
                for li in Reader.all("<rdf:li>([^<]*)</rdf:li>", in: body) {
                    nums += li.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                }
            }
            guard nums.count >= 4, nums.count % 2 == 0 else { return nil }
            return stride(from: 0, to: nums.count, by: 2).map { (nums[$0], nums[$0 + 1]) }
        }
        func title() -> String? {
            if lua {
                return Reader.first("(?<![A-Za-z0-9_])title\\s*=\\s*\"([^\"]+)\"", in: text)
                    ?? Reader.first("(?<![A-Za-z0-9_])title\\s*=\\s*ZSTR\\s*\"[^\"]*=([^\"]+)\"", in: text)
            }
            return Reader.first("<crs:Name>\\s*<rdf:Alt>\\s*<rdf:li[^>]*>([^<]+)</rdf:li>", in: text)
        }
        func group() -> String? {
            if lua { return nil }
            return Reader.first("<crs:Group>\\s*<rdf:Alt>\\s*<rdf:li[^>]*>([^<]+)</rdf:li>", in: text)
        }

        static func first(_ pattern: String, in s: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
            return String(s[r])
        }
        static func all(_ pattern: String, in s: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
            return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
                guard $0.numberOfRanges > 1, let r = Range($0.range(at: 1), in: s) else { return nil }
                return String(s[r])
            }
        }
    }
}
