import Foundation

/// The Claude tools. CLIENT PRIVACY: nothing here returns file names, paths, camera serials, dates or pictures –
/// footage is "clip-N" (order in the project) and timeline pieces are "shot-N" (video clips by start time).
extension AppState {
    typealias ToolResult = (content: [[String: Any]], isError: Bool)

    private func ok(_ v: [[String: Any]]) -> ToolResult { okAny(v) }
    private func ok(_ v: [String: Any]) -> ToolResult { okAny(v) }
    private func okAny(_ v: Any) -> ToolResult {
        let data = (try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return ([["type": "text", "text": String(decoding: data, as: UTF8.self)]], false)
    }
    private func fail(_ s: String) -> ToolResult { ([["type": "text", "text": s]], true) }
    private func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    // MARK: anonymous ids

    func clipID(_ m: Media) -> String { "clip-\((project.media.firstIndex { $0.id == m.id } ?? 0) + 1)" }
    private func mediaFor(_ s: String) -> Media? {
        guard let n = Int(s.lowercased().replacingOccurrences(of: "clip-", with: "")), project.media.indices.contains(n - 1) else { return nil }
        return project.media[n - 1]
    }
    private var shots: [Clip] { (seq?.clips ?? []).filter { $0.kind == .video }.sorted { ($0.start, $0.track) < ($1.start, $1.track) } }
    private func shotFor(_ s: String) -> Clip? {
        guard let n = Int(s.lowercased().replacingOccurrences(of: "shot-", with: "")), shots.indices.contains(n - 1) else { return nil }
        return shots[n - 1]
    }
    /// Resolves "ids" for footage; nil/empty = all. Returns an error message for unknown ids.
    private func mediaList(_ a: [String: Any]) -> ([Media], String?) {
        guard let ids = a["ids"] as? [String], !ids.isEmpty else { return (project.media.filter(\.hasVideo), nil) }
        var out: [Media] = []
        for i in ids { guard let m = mediaFor(i) else { return ([], "Unknown footage id \(i). Use list_clips.") }; out.append(m) }
        return (out, nil)
    }
    private func shotList(_ a: [String: Any]) -> ([Clip], String?) {
        guard let ids = a["ids"] as? [String], !ids.isEmpty else { return (shots, nil) }
        var out: [Clip] = []
        for i in ids { guard let c = shotFor(i) else { return ([], "Unknown shot id \(i). Use list_timeline.") }; out.append(c) }
        return (out, nil)
    }

    private func clipInfo(_ m: Media) -> [String: Any] {
        var d: [String: Any] = ["id": clipID(m), "seconds": r2(m.duration), "fps": r2(m.fps), "width": m.displayWidth, "height": m.displayHeight,
                                "portrait": m.isPortrait, "codec": MediaProbe.codecLabel(m.codec), "bit_depth": m.bitDepth,
                                "colour": m.input.short, "log": m.input.isLog, "has_audio": m.hasAudio,
                                "keep_whole": m.keepWhole.map { $0 ? "whole" : "cut" } ?? "auto", "available": m.isAvailable]
        if let c = m.cull {
            d["cull"] = ["parts": c.segments.count, "kept_parts": c.segments.filter(\.good).count, "keep_seconds": r2(c.keepSeconds),
                         "talking": c.speechDetected, "kept_whole": c.keptWhole] as [String: Any]
        }
        return d
    }
    private func gradeInfo(_ g: Grade) -> [String: Any] {
        var d: [String: Any] = ["exposure": g.exposure, "convert_log": g.convertLog, "bypass": g.bypass,
                                "nodes": g.nodes.filter { !$0.isIdentity }.map { n in n.kind == .lut ? "\(n.name) (LUT)" : n.name }]
        if let n = g.nodes.first(where: { $0.name == "Claude" }) { d["claude_node"] = nodeDict(n) }
        return d
    }
    private func nodeDict(_ n: GradeNode) -> [String: Any] {
        func w(_ w: Wheel) -> [String: Double] { ["x": w.x, "y": w.y, "master": w.master] }
        return ["contrast": n.contrast, "pivot": n.pivot, "saturation": n.saturation, "hue": n.hue, "temp": n.temp, "tint": n.tint,
                "shadows": n.shadows, "highlights": n.highlights, "lift": w(n.lift), "gamma": w(n.gamma), "gain": w(n.gain), "offset": w(n.offset)]
    }

    // MARK: dispatcher

    func claudeTool(_ tool: String, _ a: [String: Any]) async -> ToolResult {
        switch tool {
        case "filmfang_status":
            var d: [String: Any] = ["page": page.rawValue, "clips": project.media.count, "timelines": project.sequences.count,
                                    "can_undo": canUndo, "exports": exportJobs.map { ["progress": r2($0.progress), "state": $0.state, "done": $0.done, "failed": $0.failed] as [String: Any] }]
            if let s = seq {
                d["timeline"] = ["width": s.width, "height": s.height, "fps": s.rate.label, "seconds": r2(s.rate.seconds(s.duration)),
                                 "shots": shots.count, "portrait": s.isPortrait] as [String: Any]
            }
            if !cullRunning.isEmpty { d["analysing"] = cullRunning.count }
            return ok(d)

        case "list_clips":
            return ok(project.media.map { clipInfo($0) })

        case "get_clip":
            guard let m = mediaFor(a["id"] as? String ?? "") else { return fail("Unknown footage id. Use list_clips.") }
            var d = clipInfo(m)
            if let c = m.cull {
                d["parts"] = c.segments.enumerated().map { i, s in
                    ["index": i, "start": r2(s.start), "end": r2(min(s.end, m.duration)), "keep": s.good, "reasons": s.reasons, "score": r2(s.score)] as [String: Any]
                }
            } else { d["note"] = "Not analysed yet – run analyze_clips." }
            return ok(d)

        case "analyze_clips":
            let (list, err) = mediaList(a); if let err { return fail(err) }
            if let s = a["strictness"] as? String, let v = CullSettings.Strictness(rawValue: s) { cullSettings.strictness = v }
            if let v = a["shortest_shot"] as? Double { cullSettings.minKeep = max(0.3, min(10, v)) }
            let settings = cullSettings
            var out: [[String: Any]] = []
            for m in list where m.hasVideo {
                cullRunning.insert(m.id)
                defer { cullRunning.remove(m.id) }
                do {
                    let r = try await VideoCull.analyze(m, settings: settings, keepWhole: m.keepWhole)
                    edit("Analyse (Claude)", rebuild: false) { p in if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].cull = r } }
                    if let fresh = media(m.id) { out.append(clipInfo(fresh)) }
                } catch {
                    out.append(["id": clipID(m), "error": "Could not read this clip (\(m.isAvailable ? "unreadable" : "drive not connected"))."])
                }
            }
            page = .cut
            status = "Claude analysed \(out.count) clip(s)."
            return ok(out)

        case "set_keep_whole":
            guard let m = mediaFor(a["id"] as? String ?? "") else { return fail("Unknown footage id. Use list_clips.") }
            let mode = a["mode"] as? String ?? "auto"
            let v: Bool? = mode == "whole" ? true : (mode == "cut" ? false : nil)
            edit("Keep whole (Claude)", rebuild: false) { p in if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].keepWhole = v } }
            if let fresh = media(m.id), fresh.hasVideo, let r = try? await VideoCull.analyze(fresh, settings: cullSettings, keepWhole: v) {
                edit("Analyse (Claude)", rebuild: false) { p in if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].cull = r } }
            }
            return ok(media(m.id).map { clipInfo($0) } ?? [String: Any]())

        case "set_part":
            guard let m = mediaFor(a["id"] as? String ?? "") else { return fail("Unknown footage id. Use list_clips.") }
            guard let idx = (a["index"] as? Int) ?? (a["index"] as? Double).map(Int.init), m.cull?.segments.indices.contains(idx) == true
            else { return fail("No such part. Use get_clip to see the parts.") }
            let keep = a["keep"] as? Bool ?? true
            edit("Keep/drop part (Claude)", rebuild: false) { p in
                if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].cull!.segments[idx].good = keep }
            }
            return ok(["id": clipID(m), "index": idx, "keep": keep, "keep_seconds": r2(media(m.id)?.cull?.keepSeconds ?? 0)])

        case "build_selects":
            let (list, err) = mediaList(a); if let err { return fail(err) }
            let ready = list.filter { $0.cull != nil }
            guard !ready.isEmpty else { return fail("Analyse the clips first (analyze_clips).") }
            sendGoodParts(ready.map(\.id), newSequence: a["new_timeline"] as? Bool ?? true)
            return ok(["timeline_seconds": r2(seq.map { $0.rate.seconds($0.duration) } ?? 0), "shots": shots.count,
                       "clips_used": ready.map(clipID)])

        case "list_timeline":
            guard let s = seq else { return fail("No timeline yet. Use build_selects.") }
            return ok(shots.enumerated().map { i, c -> [String: Any] in
                var d: [String: Any] = ["id": "shot-\(i + 1)", "track": "V\(c.track + 1)", "start": r2(s.rate.seconds(c.start)),
                                        "seconds": r2(s.rate.seconds(c.duration)), "source_in": r2(c.sourceIn), "speed": c.speed,
                                        "enabled": c.enabled, "grade": gradeInfo(c.grade)]
                if let m = media(c.mediaID) { d["from"] = clipID(m) }
                if let t = c.transitionIn { d["transition_in"] = ["kind": t.kind.name, "seconds": r2(s.rate.seconds(t.frames))] as [String: Any] }
                return d
            })

        case "grade_shots":
            let (list, err) = shotList(a); if let err { return fail(err) }
            guard !list.isEmpty else { return fail("No shots on the timeline.") }
            guard let st = a["settings"] as? [String: Any] else { return fail("settings is required.") }
            let replace = (a["mode"] as? String) == "replace"
            let ids = Set(list.map(\.id))
            func num(_ k: String, _ lo: Double, _ hi: Double) -> Double? { (st[k] as? Double ?? (st[k] as? Int).map(Double.init)).map { max(lo, min(hi, $0)) } }
            func wheel(_ k: String) -> Wheel? {
                guard let w = st[k] as? [String: Any] else { return nil }
                func c(_ s: String) -> Double { max(-1, min(1, w[s] as? Double ?? (w[s] as? Int).map(Double.init) ?? 0)) }
                return Wheel(x: c("x"), y: c("y"), master: c("master"))
            }
            editSeq("Grade (Claude)") { s in
                for i in s.clips.indices where ids.contains(s.clips[i].id) {
                    var g = s.clips[i].grade
                    if let v = num("exposure", -3, 3) { g.exposure = v }
                    if let v = st["convert_log"] as? Bool { g.convertLog = v }
                    var n: GradeNode
                    if let k = g.nodes.firstIndex(where: { $0.name == "Claude" }) { n = replace ? GradeNode(name: "Claude") : g.nodes.remove(at: k) }
                    else { n = GradeNode(name: "Claude") }
                    if replace { g.nodes.removeAll { $0.name == "Claude" } }
                    if let v = num("contrast", 0, 2) { n.contrast = v }
                    if let v = num("pivot", 0, 1) { n.pivot = v }
                    if let v = num("saturation", 0, 2) { n.saturation = v }
                    if let v = num("hue", -180, 180) { n.hue = v }
                    if let v = num("temp", -100, 100) { n.temp = v }
                    if let v = num("tint", -100, 100) { n.tint = v }
                    if let v = num("shadows", -100, 100) { n.shadows = v }
                    if let v = num("highlights", -100, 100) { n.highlights = v }
                    if let w = wheel("lift") { n.lift = w }
                    if let w = wheel("gamma") { n.gamma = w }
                    if let w = wheel("gain") { n.gain = w }
                    if let w = wheel("offset") { n.offset = w }
                    g.nodes.append(n)
                    s.clips[i].grade = g
                }
            }
            page = .color
            return ok(["graded": list.count, "shots": shotIDs(for: ids)])

        case "apply_look":
            let name = (a["name"] as? String ?? "").lowercased()
            guard let li = Looks.all.firstIndex(where: { $0.0.lowercased() == name }) ?? Looks.all.firstIndex(where: { $0.0.lowercased().contains(name) && !name.isEmpty })
            else { return fail("Unknown look. Looks: \(Looks.all.map(\.0).joined(separator: ", ")).") }
            let (list, err) = shotList(a); if let err { return fail(err) }
            let ids = Set(list.map(\.id))
            editSeq("Look (Claude)") { s in
                for i in s.clips.indices where ids.contains(s.clips[i].id) {
                    var n = GradeNode(name: Looks.all[li].0); Looks.all[li].1(&n)
                    s.clips[i].grade.nodes.append(n)
                }
            }
            page = .color
            return ok(["look": Looks.all[li].0, "shots": shotIDs(for: ids)])

        case "reset_grade":
            let (list, err) = shotList(a); if let err { return fail(err) }
            let ids = Set(list.map(\.id))
            editSeq("Reset grade (Claude)") { s in for i in s.clips.indices where ids.contains(s.clips[i].id) { s.clips[i].grade = Grade() } }
            return ok(["reset": list.count])

        case "add_transitions":
            let k = (a["kind"] as? String ?? "").lowercased()
            guard let kind = TransitionKind.allCases.first(where: { $0.name.lowercased() == k || $0.rawValue.lowercased() == k })
                ?? TransitionKind.allCases.first(where: { $0.name.lowercased().contains(k) && !k.isEmpty })
            else { return fail("Unknown transition. Kinds: \(TransitionKind.allCases.map(\.name).joined(separator: ", ")).") }
            guard let s = seq else { return fail("No timeline yet.") }
            let secs = max(0.1, min(5, a["seconds"] as? Double ?? (a["seconds"] as? Int).map(Double.init) ?? 1))
            let frames = max(2, s.rate.frame(secs))
            let (all, err) = shotList(a); if let err { return fail(err) }
            var list = all
            if a["ids"] == nil { list = list.filter { c in s.clips.contains { $0.kind == .video && $0.track == c.track && $0.end == c.start } } }
            editSeq("Transitions (Claude)") { sq in for c in list { sq.addTransition(Transition(kind: kind, frames: frames), at: c.id) } }
            return ok(["kind": kind.name, "seconds": r2(s.rate.seconds(frames)), "cuts": list.count])

        case "export":
            guard seq != nil, !shots.isEmpty else { return fail("The timeline is empty.") }
            let want = (a["preset"] as? String ?? "").lowercased()
            guard let p = ExportPreset.available.first(where: { $0.name.lowercased() == want }) ?? ExportPreset.available.first(where: { $0.name.lowercased().contains(want) && !want.isEmpty })
            else { return fail("Unknown preset. Presets: \(ExportPreset.available.map(\.name).joined(separator: " | ")).") }
            #if os(macOS)
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Filmfang Exports")
            #else
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Exports")
            #endif
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let url = dir.appendingPathComponent("Filmfang \(stamp).\(p.ext)")
            export(p, to: url, inOutOnly: false)
            page = .deliver
            return ok(["started": true, "preset": p.name, "folder": "Movies/Filmfang Exports", "note": "Check progress with filmfang_status."])

        case "undo":
            guard canUndo else { return fail("Nothing to undo.") }
            let n = undoName; undo()
            return ok(["undone": n])

        default:
            return fail("Unknown tool \(tool).")
        }
    }

    private func shotIDs(for ids: Set<UUID>) -> [String] {
        shots.enumerated().filter { ids.contains($0.element.id) }.map { "shot-\($0.offset + 1)" }
    }
}
