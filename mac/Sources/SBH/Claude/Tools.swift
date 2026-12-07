import Foundation
import AppKit

/// What Claude can do in SBH. Every call runs inside the app on the main thread, exactly like a click,
/// so edits show up live, go into the photo's history and can be undone. Nothing here deletes files.
extension AppState {
    typealias ToolResult = (content: [[String: Any]], isError: Bool)

    func claudeTool(_ tool: String, _ a: [String: Any]) async -> ToolResult {
        guard let lib = library else { return fail("No Frameline library is open yet. Open Frameline and choose a library first.") }
        switch tool {
        case "sbh_status":
            let act = active
            var o: [String: Any] = [
                "library": lib.root.path, "module": module == .develop ? "develop" : "library",
                "photos_total": lib.photos.count, "photos_in_view": visible.count, "selected": selection.count,
                "view_filter": filter.source, "presets": userPresetNames().count + Presets.builtin.count,
            ]
            if let act { o["active_photo"] = brief(act) }
            return json(o)

        case "list_photos":
            let scope = a["scope"] as? String ?? "view"
            let limit = min(max(a["limit"] as? Int ?? 60, 1), 500), offset = max(a["offset"] as? Int ?? 0, 0)
            var list: [Photo]
            switch scope {
            case "all": list = lib.photos
            case "selected": list = lib.photos.filter { selection.contains($0.id) }
            case "picks": list = lib.photos.filter { $0.flag == 1 }
            case "rejected": list = lib.photos.filter { $0.flag == -1 }
            case "unflagged": list = lib.photos.filter { $0.flag == 0 }
            case "edited": list = lib.photos.filter(\.edited)
            default: list = visible
            }
            let page = list.dropFirst(offset).prefix(limit).map { brief($0) }
            return json(["scope": scope, "total": list.count, "offset": offset, "photos": Array(page)])

        case "get_photo":
            guard let p = resolveOne(a["id"]) else { return fail("Photo not found. Use list_photos to get ids.") }
            var o = brief(p)
            o["exif"] = ["camera": p.exif.camera, "lens": p.exif.lens]
            o["develop_settings"] = SettingsDict.encode(p.id == activeID ? settings : p.settings)
            let h = p.id == activeID ? history.map(\.label) : lib.history(for: p.id).map(\.label)
            o["history"] = Array(h.suffix(15))
            return json(o)

        case "view_photo":
            guard let p = resolveOne(a["id"]) else { return fail("Photo not found. Use list_photos to get ids.") }
            let size = min(max(a["size"] as? Int ?? 1024, 256), 1568)
            let original = (a["version"] as? String) == "original"
            var ph = p
            if p.id == activeID { ph.settings = settings }
            if original { ph.settings = DevelopSettings() }
            let url = lib.url(for: p), masks = lib.masksDir
            let jpeg: Data? = await Task.detached(priority: .userInitiated) {
                guard let img = Engine.shared.thumbnail(for: ph, url: url, maskDir: masks, size: size),
                      let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
                return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
            }.value
            guard let jpeg else { return fail("Could not render \(p.name).") }
            return ([["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"],
                     ["type": "text", "text": "\(p.name) (\(original ? "original, no edits" : "with current edits")), id \(p.id.uuidString)"]], false)

        case "edit_photo":
            let ids = resolveMany(a["ids"])
            guard !ids.isEmpty else { return fail("No photo to edit. Pass ids, or select a photo in Frameline.") }
            guard let partial = a["settings"] as? [String: Any], !partial.isEmpty else { return fail("Pass the settings to change, e.g. {\"exposure\": 0.3}.") }
            let fresh = (a["mode"] as? String) == "replace"
            let label = "Claude: " + ((a["label"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(40)) } ?? "edit")
            apply(to: ids, label: label) { s in s = fresh ? SettingsDict.applyLook(partial, to: s) : SettingsDict.apply(partial, to: s) }
            flash(label)
            let p = ids.count == 1 ? library?.photo(ids[0]) : nil
            var o: [String: Any] = ["edited": ids.count, "label": label]
            if let p { o["develop_settings"] = SettingsDict.encode(p.id == activeID ? settings : p.settings) }
            return json(o)

        case "apply_preset":
            guard let name = a["name"] as? String else { return fail("Pass the preset name (see list_presets).") }
            let ids = targetIDs(a)
            guard !ids.isEmpty else { return fail("No photo selected.") }
            if let u = lib.presets.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                applyPreset(u.dict, name: u.name, look: false, ids: ids)
            } else if let b = Presets.builtin.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                applyPreset(b.dict, name: b.name, look: true, ids: ids)
            } else { return fail("No preset called \(name).") }
            return json(["applied": name, "photos": ids.count])

        case "list_presets":
            return json(["built_in": Presets.builtin.map { ["name": $0.name, "folder": $0.folder] },
                         "mine": lib.presets.map { ["name": $0.name, "folder": $0.folder] }])

        case "reset_edits":
            let ids = resolveMany(a["ids"])
            guard !ids.isEmpty else { return fail("No photo selected.") }
            resetSettings(ids)
            return json(["reset": ids.count])

        case "undo":
            guard module == .develop || activeID != nil else { return fail("Nothing to undo.") }
            undo()
            return json(["ok": true, "develop_settings": SettingsDict.encode(settings)])

        case "set_metadata":
            let ids = resolveMany(a["ids"])
            guard !ids.isEmpty else { return fail("No photo selected.") }
            for id in ids {
                lib.update(id) { p in
                    if let r = a["rating"] as? Int { p.rating = max(0, min(5, r)) }
                    if let f = a["flag"] as? String { p.flag = f == "pick" ? 1 : f == "reject" ? -1 : 0 }
                    if let l = a["label"] as? String { p.label = Theme.label(l) != nil ? l : "" }
                    if let k = a["add_keywords"] as? [String] { for w in k where !w.isEmpty && !p.keywords.contains(w) { p.keywords.append(w) } }
                    if let c = a["caption"] as? String { p.caption = c }
                }
            }
            lib.scheduleSave()
            return json(["updated": ids.count])

        case "show_photo":
            guard let p = resolveOne(a["id"]) else { return fail("Photo not found.") }
            NSApp.activate(ignoringOtherApps: true)
            setActive(p.id)
            setModule((a["module"] as? String) == "library" ? .library : .develop)
            return json(["showing": p.name])

        case "select_photos":
            let ids = resolveMany(a["ids"], fallback: false)
            selection = Set(ids); if let f = ids.first { setActive(f, keepSelection: true) }
            return json(["selected": ids.count])

        case "ai_cull":
            let scope = a["scope"] as? String ?? "view"
            let ids = scope == "selected" ? Array(selection) : scope == "all" ? lib.photos.map(\.id) : visible.map(\.id)
            guard !ids.isEmpty else { return fail("No photos to cull.") }
            guard cullProgress == nil else { return fail("A cull is already running.") }
            var o = CullOptions()
            if let v = a["reject_duplicates"] as? Bool { o.rejectDupes = v }
            if let v = a["reject_exposure"] as? Bool { o.rejectExposure = v }
            if let v = a["stars"] as? Bool { o.starsFromScore = v }
            if let v = a["strictness"] as? String { o.strictness = v == "relaxed" ? 0 : v == "strict" ? 2 : 1 }
            let summary: String = await withCheckedContinuation { cont in
                runCull(ids: ids, options: o) { cont.resume(returning: $0) }
                if cullJob == nil { cont.resume(returning: "Culling did not start.") }
            }
            return json(["summary": summary, "tip": "Use list_photos with scope picks/rejected, or get_photo to read each photo's cull scores."])

        default:
            if let r = await lookTool(tool, a) { return r }
            return fail("Unknown tool \(tool).")
        }
    }

    // MARK: helpers

    private func fail(_ s: String) -> ToolResult { ([["type": "text", "text": s]], true) }
    private func json(_ o: Any) -> ToolResult {
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return ([["type": "text", "text": String(decoding: d, as: UTF8.self)]], false)
    }
    private func userPresetNames() -> [String] { library?.presets.map(\.name) ?? [] }

    func brief(_ p: Photo) -> [String: Any] {
        var o: [String: Any] = ["id": p.id.uuidString, "name": p.name, "rating": p.rating,
                                "flag": p.flag == 1 ? "pick" : p.flag == -1 ? "reject" : "none",
                                "edited": p.edited, "raw": p.isRaw, "size": "\(p.width)x\(p.height)",
                                "captured": ISO8601DateFormatter().string(from: p.captured)]
        if !p.label.isEmpty { o["label"] = p.label }
        if !p.keywords.isEmpty { o["keywords"] = p.keywords }
        if p.id == activeID { o["active"] = true }
        if let c = p.cull {
            o["ai"] = ["score": Int(c.score), "issues": c.issues, "faces": c.faces, "eyes_closed": c.eyesClosed,
                       "group": c.group, "best_of_group": c.best, "keeper": c.keeper]
        }
        return o
    }

    /// Accepts an id (UUID) or a file name; nil means the photo open in SBH.
    func resolveOne(_ v: Any?) -> Photo? {
        guard let lib = library else { return nil }
        if let s = v as? String, !s.isEmpty {
            if let u = UUID(uuidString: s), let p = lib.photo(u) { return p }
            return lib.photos.first { $0.name.caseInsensitiveCompare(s) == .orderedSame }
        }
        return active
    }

    /// Ids or names; empty means the current selection (or the open photo).
    func resolveMany(_ v: Any?, fallback: Bool = true) -> [UUID] {
        if let arr = v as? [String], !arr.isEmpty { return arr.compactMap { resolveOne($0)?.id } }
        if let s = v as? String, let p = resolveOne(s) { return [p.id] }
        guard fallback else { return [] }
        if !selection.isEmpty { return Array(selection) }
        return activeID.map { [$0] } ?? []
    }
}
