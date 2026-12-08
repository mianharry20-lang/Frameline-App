import Foundation
import AppKit

/// What Claude can do in SBH. Every call runs inside the app on the main thread, exactly like a click,
/// so edits show up live, go into the photo's history and can be undone. Nothing here deletes files.
///
/// CLIENT PRIVACY: Claude never receives a client's photo (no pixels, previews or files), file names,
/// camera / lens / GPS details, capture dates, keywords, captions or folder paths. It works only with
/// anonymous photo ids, the develop sliders, ratings / flags and AI-cull scores. See PrivacyTests in FullTest.
extension AppState {
    typealias ToolResult = (content: [[String: Any]], isError: Bool)

    func claudeTool(_ tool: String, _ a: [String: Any]) async -> ToolResult {
        guard let lib = library else { return fail("No Frameline library is open yet. Open Frameline and choose a library first.") }
        switch tool {
        case "sbh_status":
            let act = active
            var o: [String: Any] = [
                "module": module == .develop ? "develop" : "library",
                "privacy": Self.privacyNote,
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
            o["develop_settings"] = SettingsDict.encode(p.id == activeID ? settings : p.settings)
            let h = p.id == activeID ? history.map(\.label) : lib.history(for: p.id).map(\.label)
            o["history"] = Array(h.suffix(15))
            return json(o)

        case "view_photo":
            // Client photos never leave this Mac: Claude cannot see them.
            return fail(Self.privacyNote)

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
            return json(["showing": p.id.uuidString])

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

    static let privacyNote = "Client privacy: Frameline never shows Claude the photographer's photos, file names, camera or location details, dates, keywords or captions. Work with the photo ids, the develop settings, ratings / flags and AI-cull scores, and ask the photographer how the photo looks."

    func brief(_ p: Photo) -> [String: Any] {
        // anonymous on purpose: no file name, date, size, keywords, caption or camera details
        var o: [String: Any] = ["id": p.id.uuidString, "rating": p.rating,
                                "flag": p.flag == 1 ? "pick" : p.flag == -1 ? "reject" : "none",
                                "edited": p.edited, "raw": p.isRaw,
                                "orientation": p.width >= p.height ? "landscape" : "portrait"]
        if !p.label.isEmpty { o["label"] = p.label }
        if p.id == activeID { o["active"] = true }
        if let c = p.cull {
            o["ai"] = ["score": Int(c.score), "issues": c.issues, "faces": c.faces, "eyes_closed": c.eyesClosed,
                       "group": c.group, "best_of_group": c.best, "keeper": c.keeper]
        }
        return o
    }

    /// Accepts an id (UUID); nil means the photo open in SBH. (No look-up by file name: names are private.)
    func resolveOne(_ v: Any?) -> Photo? {
        guard let lib = library else { return nil }
        if let s = v as? String, !s.isEmpty {
            if let u = UUID(uuidString: s), let p = lib.photo(u) { return p }
            return nil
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
