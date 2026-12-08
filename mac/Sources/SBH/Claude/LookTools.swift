import Foundation
import AppKit
import CoreImage
import ImageIO

/// Claude tools for "make a preset like this screenshot and put it on my photos".
/// - save_preset: Claude has read the slider values from a screenshot (Lightroom, Camera Raw, Frameline …)
///   and passes them; the preset is saved and applied, each photo fitted to its own light.
/// - find_screenshots / view_image_file / match_look: when the reference is a picture of an edited photo on
///   this Mac, Frameline measures its look and builds the settings itself.
extension AppState {
    /// Folder for presets Claude makes.
    static let claudePresetFolder = "From Claude"

    func lookTool(_ tool: String, _ a: [String: Any]) async -> ToolResult? {
        guard let lib = library else { return nil }
        switch tool {
        case "save_preset":
            guard let name = (a["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
                return toolFail("Pass a name for the preset.")
            }
            guard var settings = a["settings"] as? [String: Any], !settings.isEmpty else {
                return toolFail("Pass the settings read from the screenshot, e.g. {\"exposure\": 0.3, \"contrast\": -10, …}.")
            }
            settings = cleanPresetSettings(settings)
            let sub = (a["folder"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let folder = sub.map { "\(Self.claudePresetFolder) / \($0)" } ?? Self.claudePresetFolder
            guard let data = try? JSONSerialization.data(withJSONObject: settings), let js = String(data: data, encoding: .utf8) else {
                return toolFail("Those settings could not be stored.")
            }
            if let i = lib.presets.firstIndex(where: { $0.folder == folder && $0.name == name }) {
                lib.presets[i].json = js
            } else {
                lib.presets.append(UserPreset(name: name, folder: folder, json: js))
            }
            lib.saveNow()
            var o: [String: Any] = ["saved": name, "folder": folder, "keys": settings.keys.sorted()]
            let ids = targetIDs(a)
            if (a["apply"] as? Bool ?? true), !ids.isEmpty {
                let look = (a["mode"] as? String ?? "replace") == "replace"
                let adapt = a["fit_each_photo"] as? Bool ?? adaptPresets
                applyPreset(settings, name: name, look: look, ids: ids, adapt: adapt)
                o["applied_to"] = ids.count
                o["fitted_to_each_photo"] = adapt
                o["tip"] = "Ask the photographer how it looks; adjust with edit_photo, or call save_preset again with the same name to update it."
            }
            flash("Claude made the preset “\(name)”")
            objectWillChange.send()
            return toolJSON(o)

        case "find_screenshots":
            let limit = min(max(a["limit"] as? Int ?? 12, 1), 40)
            let files = recentImageFiles(limit: limit)
            let fmt = ISO8601DateFormatter()
            return toolJSON(["files": files.map { ["path": $0.url.path, "name": $0.url.lastPathComponent, "modified": fmt.string(from: $0.date)] },
                             "tip": "view_image_file shows one; match_look builds a preset from it."])

        case "view_image_file":
            guard let path = a["path"] as? String else { return toolFail("Pass the path of the image.") }
            guard let url = allowedReference(path) else { return toolFail(Self.referenceRule) }
            guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return toolFail("Could not open \(path).") }
            let size = Double(min(max(a["size"] as? Int ?? 1024, 256), 1568))
            let jpeg: Data? = await Task.detached(priority: .userInitiated) {
                let k = min(1, size / max(img.extent.width, img.extent.height))
                let s = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
                return Engine.shared.context.jpegRepresentation(of: s, colorSpace: Engine.shared.srgb, options: [:])
            }.value
            guard let jpeg else { return toolFail("Could not render \(path).") }
            return ([["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"],
                     ["type": "text", "text": "\(url.lastPathComponent), \(Int(img.extent.width))×\(Int(img.extent.height)) px"]], false)

        case "match_look":
            guard let path = a["reference_path"] as? String else { return toolFail("Pass reference_path (see find_screenshots).") }
            guard let url = allowedReference(path) else { return toolFail(Self.referenceRule) }
            guard let refImg = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return toolFail("Could not open \(path).") }
            var crop: CGRect? = nil
            if let c = a["crop"] as? [String: Any], let x = c["x"] as? Double, let y = c["y"] as? Double, let w = c["w"] as? Double, let h = c["h"] as? Double {
                crop = CGRect(x: x, y: y, width: w, height: h)
            }
            let ids = targetIDs(a)
            guard !ids.isEmpty else { return toolFail("No photos to match. Select photos in Frameline or pass ids / scope.") }
            let name = (a["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Look from \(url.deletingPathExtension().lastPathComponent)"
            let perPhoto = a["per_photo"] as? Bool ?? true
            let jobs: [(UUID, URL, Bool, DevelopSettings, CIImage?)] = ids.compactMap { id in
                guard let p = lib.photo(id) else { return nil }
                return (id, lib.url(for: p), p.isRaw, id == activeID ? settings : p.settings, id == activeID ? proxy : nil)
            }
            let results: [(UUID, [String: Any])] = await Task.detached(priority: .userInitiated) {
                let ref = Engine.shared.lookProfile(refImg, crop: crop)
                var out: [(UUID, [String: Any])] = []
                var first: [String: Any]? = nil
                for (id, u, raw, s, px) in jobs {
                    if !perPhoto, let f = first { out.append((id, f)); continue }
                    guard let src = px ?? Engine.shared.source(url: u, isRaw: raw, maxPixels: 900, settings: s) else { continue }
                    let d = Engine.shared.matchLook(reference: ref, target: src, base: s)
                    if first == nil { first = d }
                    out.append((id, d))
                }
                return out
            }.value
            guard let firstLook = results.first?.1 else { return toolFail("Could not read the photos.") }
            // save the look (as measured on the first photo) so it can be used again from the Presets panel
            if let data = try? JSONSerialization.data(withJSONObject: firstLook), let js = String(data: data, encoding: .utf8) {
                let folder = "\(Self.claudePresetFolder) / Matched Looks"
                if let i = lib.presets.firstIndex(where: { $0.folder == folder && $0.name == name }) { lib.presets[i].json = js }
                else { lib.presets.append(UserPreset(name: name, folder: folder, json: js)) }
                lib.saveNow()
            }
            for (id, d) in results {
                apply(to: [id], label: "Claude: match look") { s in s = SettingsDict.applyLook(d, to: s) }
            }
            flash("Matched the look of \(url.lastPathComponent) on \(results.count) photo\(results.count == 1 ? "" : "s")")
            objectWillChange.send()
            return toolJSON(["matched": results.count, "preset_saved": name, "settings_first_photo": firstLook,
                             "tip": "Ask the photographer to compare it with the reference and fine-tune with edit_photo (e.g. skin, HSL, curve)."])

        default:
            return nil
        }
    }

    // MARK: - helpers

    /// ids, or a scope (selected / view / all / picks / edited / unflagged), or the selection.
    func targetIDs(_ a: [String: Any]) -> [UUID] {
        guard let lib = library else { return [] }
        if let scope = a["scope"] as? String {
            switch scope {
            case "all": return lib.photos.map(\.id)
            case "view": return visible.map(\.id)
            case "picks": return lib.photos.filter { $0.flag == 1 }.map(\.id)
            case "edited": return lib.photos.filter(\.edited).map(\.id)
            case "unflagged": return lib.photos.filter { $0.flag == 0 }.map(\.id)
            case "active": return activeID.map { [$0] } ?? []
            default: break   // "selected"
            }
        }
        return resolveMany(a["ids"])
    }

    /// Keeps only known keys and fixes common shapes (8-value HSL arrays, 0…255 curves, Lightroom names).
    func cleanPresetSettings(_ raw: [String: Any]) -> [String: Any] {
        var d = raw
        let alias: [String: String] = ["temperature": "temp", "Temperature": "temp", "Exposure": "exposure", "Contrast": "contrast",
                                       "Highlights": "highlights", "Shadows": "shadows", "Whites": "whites", "Blacks": "blacks",
                                       "Texture": "texture", "Clarity": "clarity", "Dehaze": "dehaze", "Vibrance": "vibrance",
                                       "Saturation": "saturation", "Tint": "tint"]
        for (from, to) in alias where d[to] == nil { if let v = d.removeValue(forKey: from) { d[to] = v } }
        // HSL: always 8 values per array
        if var h = d["hsl"] as? [String: Any] {
            for k in ["hue", "sat", "lum"] {
                let arr = (h[k] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
                h[k] = (0..<8).map { $0 < arr.count ? arr[$0] : 0 }
            }
            d["hsl"] = h
        }
        // curves given in 0…255
        for k in ["curveRGB", "curveR", "curveG", "curveB"] {
            guard let pts = d[k] as? [[String: Any]] else { continue }
            let xy = pts.compactMap { p -> (Double, Double)? in
                guard let x = (p["x"] as? NSNumber)?.doubleValue, let y = (p["y"] as? NSNumber)?.doubleValue else { return nil }
                return (x, y)
            }
            let big = xy.contains { $0.0 > 1.5 || $0.1 > 1.5 }
            d[k] = xy.map { ["x": big ? $0.0 / 255 : $0.0, "y": big ? $0.1 / 255 : $0.1] }
        }
        // whatever is not a Frameline setting is dropped (kelvin stays: it is resolved per photo)
        let known = Set(SettingsDict.encode(DevelopSettings()).keys).union(["kelvin"])
        return d.filter { known.contains($0.key) }
    }

    static let referenceRule = "For privacy Frameline only opens reference pictures that sit directly on the Desktop, in Downloads or in the screenshot folder (see find_screenshots) – never photos from the Frameline library or other folders."

    /// Folders a reference screenshot may come from (not the library, not sub-folders).
    func referenceDirs() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = [home.appendingPathComponent("Desktop"), home.appendingPathComponent("Downloads"),
                    home.appendingPathComponent("Pictures/Screenshots"), home.appendingPathComponent("Documents/Screenshots")]
        if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            dirs.insert(URL(fileURLWithPath: (loc as NSString).expandingTildeInPath), at: 0)
        }
        return dirs.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
    }
    static let referenceExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp"]

    /// A reference picture Claude may open: an image file directly inside one of the screenshot folders,
    /// after resolving links, and never inside the Frameline library.
    func allowedReference(_ path: String) -> URL? {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        guard Self.referenceExts.contains(url.pathExtension.lowercased()) else { return nil }
        let parent = url.deletingLastPathComponent().path
        guard referenceDirs().contains(where: { $0.path == parent }) else { return nil }
        if let lib = library, Library.isInside(url, lib.root.resolvingSymlinksInPath()) { return nil }
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        guard !Self.isCameraPhoto(url) else { return nil }
        return url
    }

    /// A picture straight from a camera or phone (it names the camera that took it) is treated as a client
    /// photo and never shown to Claude, even if it sits in Downloads or on the Desktop. Screenshots carry no camera.
    static func isCameraPhoto(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return true }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake] as? String ?? "") + (tiff[kCGImagePropertyTIFFModel] as? String ?? "")
        return !make.trimmingCharacters(in: .whitespaces).isEmpty || exif[kCGImagePropertyExifLensModel] != nil || exif[kCGImagePropertyExifFNumber] != nil || p[kCGImagePropertyGPSDictionary] != nil
    }

    /// Recent pictures where screenshots and downloads land.
    func recentImageFiles(limit: Int) -> [(url: URL, date: Date)] {
        let fm = FileManager.default
        let dirs = referenceDirs()
        let exts = Self.referenceExts
        var seen = Set<String>()
        var out: [(URL, Date)] = []
        for d in dirs {
            let items = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
            for u in items where exts.contains(u.pathExtension.lowercased()) && seen.insert(u.path).inserted && allowedReference(u.path) != nil {
                let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                out.append((u, date))
            }
        }
        return Array(out.sorted { $0.1 > $1.1 }.prefix(limit)).map { (url: $0.0, date: $0.1) }
    }

    func toolFail(_ s: String) -> ToolResult { ([["type": "text", "text": s]], true) }
    func toolJSON(_ o: Any) -> ToolResult {
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return ([["type": "text", "text": String(decoding: d, as: UTF8.self)]], false)
    }
}
