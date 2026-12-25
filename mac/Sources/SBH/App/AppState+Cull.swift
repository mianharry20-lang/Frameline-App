import SwiftUI
#if os(macOS)
import AppKit
#endif

struct CullProgress: Equatable {
    var done: Int
    var total: Int
    var stage: String
}

extension AppState {
    /// Runs the on-device culler over `ids`, stores what it found and flags/rates photos as the options say.
    func runCull(ids: [UUID], options: CullOptions, completion: ((String) -> Void)? = nil) {
        guard let lib = library, cullJob == nil else { return }
        let photos = ids.compactMap { lib.photo($0) }
        // virtual copies share the file of their master: analyse each file once
        var seen = Set<String>()
        let jobs = photos.filter { seen.insert($0.file).inserted }.map { (id: $0.id, file: $0.file, url: lib.url(for: $0), date: $0.captured) }
        guard !jobs.isEmpty else { return }
        let job = CullJob()
        cullJob = job
        cullProgress = CullProgress(done: 0, total: jobs.count, stage: "Looking at photos")
        let results = CullResults()
        let total = jobs.count
        let strict = options.strictness
        // A few photos at a time, at utility priority: the Mac stays responsive (a MacBook Air has no fan,
        // and Vision + RAW decoding on every core at once can starve the Mac's own screen drawing).
        // how many depends on the Mac (MacBook Air: 2–3, MacBook Pro: more) and drops while it is hot
        let workers = DeviceProfile.shared.maxWorkers
        Task.detached(priority: .utility) { [weak self] in
            DispatchQueue.concurrentPerform(iterations: workers) { w in
                var i = w
                while i < total {
                    if job.cancelled { return }
                    // the Mac got hot, short of memory or went to Low Power Mode: this worker waits
                    while w >= DeviceProfile.shared.workersNow && !job.cancelled { Thread.sleep(forTimeInterval: 0.4) }
                    autoreleasepool {
                        if let r = Culler.analyze(url: jobs[i].url, date: jobs[i].date) { results.set(i, r) }
                    }
                    let d = job.tick()
                    if d % 3 == 0 || d == total {
                        Task { @MainActor [weak self] in
                            if self?.cullJob === job { self?.cullProgress = CullProgress(done: d, total: total, stage: "Looking at photos") }
                        }
                    }
                    i += workers
                }
            }
            let all = results.all
            let order = all.keys.sorted()
            let infos = Culler.finish(order.map { all[$0]! }, strictness: strict)
            var byFile: [String: CullInfo] = [:]
            for (k, i) in order.enumerated() { byFile[jobs[i].file] = infos[k] }
            let cancelled = job.cancelled
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.cullJob = nil
                self.cullProgress = nil
                if cancelled { self.flash("Culling cancelled"); completion?("Culling was cancelled in Editwise."); return }
                let summary = self.applyCull(byFile, ids: ids, options: options, analysed: total, failed: total - all.count)
                self.flash(summary)
                completion?(summary)
            }
        }
    }

    func cancelCull() { cullJob?.cancel() }

    @discardableResult
    private func applyCull(_ byFile: [String: CullInfo], ids: [UUID], options: CullOptions, analysed: Int, failed: Int) -> String {
        guard let lib = library else { return "" }
        let idSet = Set(ids)
        // keep group numbers unique across separate culling runs
        let offset = lib.photos.filter { !idSet.contains($0.id) }.compactMap { $0.cull?.group }.max() ?? 0
        var picks = 0, rejects = 0, blur = 0, eyes = 0, groups = Set<Int>()
        for id in ids {
            guard let p = lib.photo(id), var info = byFile[p.file] else { continue }
            if info.group > 0 { info.group += offset; groups.insert(info.group) }
            if info.issues.contains("blur") { blur += 1 }
            if info.issues.contains("eyes") { eyes += 1 }
            let d = Culler.decision(info, options)
            lib.update(id) { ph in
                ph.cull = info
                if let f = d.flag, !(options.keepManual && ph.flag != 0) { ph.flag = f }
                if let s = d.stars, !(options.keepManual && ph.rating != 0) { ph.rating = s }
            }
            if let f = lib.photo(id)?.flag { if f == 1 { picks += 1 } else if f == -1 { rejects += 1 } }
        }
        lib.scheduleSave()
        var parts = ["Culled \(analysed - failed) photos", "\(picks) picks", "\(rejects) rejects"]
        if !groups.isEmpty { parts.append("\(groups.count) similar groups") }
        if blur > 0 { parts.append("\(blur) blurry") }
        if eyes > 0 { parts.append("\(eyes) closed eyes") }
        if failed > 0 { parts.append("\(failed) could not be read") }
        return parts.joined(separator: " · ")
    }

    func clearCull(_ ids: [UUID]) {
        guard let lib = library else { return }
        for id in ids { lib.update(id) { $0.cull = nil } }
        lib.scheduleSave()
        flash("Culling results cleared")
    }

    /// Build-machine check (-SBHCullTest YES): culls the sample library and writes what it found.
    func runCullSelfTest() {
        guard let lib = library else { return }
        var o = CullOptions(); o.keepManual = false
        let ids = lib.photos.map(\.id)
        runCull(ids: ids, options: o) { [weak self] summary in
            guard let self, let lib = self.library else { return }
            var out = "SUMMARY \(summary)\n"
            for p in lib.photos.sorted(by: { $0.name < $1.name }) {
                guard let c = p.cull else { out += "\(p.name) no result\n"; continue }
                out += String(format: "%@ score=%.0f sharp=%.1f subj=%.1f bright=%.2f clip=%.3f faces=%d closed=%d fq=%.2f aes=%@ group=%d best=%@ keeper=%@ issues=%@ flag=%d\n",
                              p.name, c.score, c.sharpness, c.subjectSharpness, c.brightness, c.clipped, c.faces, c.eyesClosed, c.faceQuality,
                              c.aesthetic.map { String(format: "%.2f", $0) } ?? "n/a", c.group, c.best ? "y" : "n", c.keeper ? "y" : "n",
                              c.issues.joined(separator: ","), p.flag)
            }
            // feature-print distances, to calibrate the similar-shot threshold
            let named = lib.photos.filter { Library.isSafeRelativePath($0.file) }.sorted { $0.name < $1.name }
            let prints = named.map { Culler.analyze(url: lib.url(for: $0), date: $0.captured)?.print }
            for a in named.indices { for b in named.indices where b > a {
                out += String(format: "DIST %@ ~ %@ = %.3f\n", named[a].name, named[b].name, Culler.distance(prints[a], prints[b]))
            } }
            let byName = Dictionary(lib.photos.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            func check(_ name: String, _ ok: Bool) { out += "\(ok ? "PASS" : "FAIL") \(name)\n" }
            if let b = byName["blurred.jpg"] { check("blurred copy is marked blurry", b.cull?.issues.contains("blur") == true) }
            if let a = byName["sample1.jpg"], let d = byName["duplicate.jpg"] {
                check("duplicate is grouped with its original", (a.cull?.group ?? 0) > 0 && a.cull?.group == d.cull?.group)
                check("only one of the pair is best", (a.cull?.best == true) != (d.cull?.best == true))
            }
            try? out.write(toFile: NSTemporaryDirectory() + "sbh-culltest.txt", atomically: true, encoding: .utf8)
            lib.saveNow()
            exit(0)
        }
    }
}
