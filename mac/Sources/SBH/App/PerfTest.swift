import Foundation

extension AppState {
    /// Build-machine timing (-SBHPerfTest <library folder>): how long the common operations take on a big catalog.
    func runPerfSelfTest(_ path: String) {
        var out = ""
        func time(_ name: String, _ limitMs: Double, _ body: () -> Void) {
            let t0 = DispatchTime.now().uptimeNanoseconds
            body()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            out += String(format: "%@ %@: %.1f ms (limit %.0f)\n", ms <= limitMs ? "PASS" : "SLOW", name, ms, limitMs)
        }
        var lib: Library?
        time("open catalog", 6000) { lib = try? Library(root: URL(fileURLWithPath: path, isDirectory: true)) }
        guard let lib else { try? "FAIL could not open \(path)\n".write(toFile: NSTemporaryDirectory() + "sbh-perftest.txt", atomically: true, encoding: .utf8); exit(1) }
        library = lib
        out = "photos: \(lib.photos.count)\n" + out
        var n = 0
        time("grid list, first time", 1500) { n = visible.count }
        time("grid list, again (cached)", 5) { for _ in 0..<100 { n = visible.count } }
        time("filter: picks", 1500) { filter.source = "picks"; n = visible.count }
        time("search text", 1500) { filter.source = "all"; filter.text = "sample2"; n = visible.count }
        filter.text = ""
        time("sort by rating", 1500) { sort = .rating; n = visible.count }
        sort = .captured
        time("sidebar counts, first time", 1500) { n = counts.all }
        time("sidebar counts, again (cached)", 5) { for _ in 0..<100 { n = counts.all } }
        let ids = lib.photos.prefix(200).map(\.id)
        time("rate 200 photos", 1000) { for id in ids { lib.update(id) { $0.rating = 3 } } }
        time("save: time the window waits", 50) { lib.saveInBackground() }
        do {   // not something the photographer waits for (it runs in the background); only shown for comparison
            let t0 = DispatchTime.now().uptimeNanoseconds
            lib.saveNow()
            out += String(format: "INFO save: full write in the background: %.1f ms\n", Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        _ = n
        try? out.write(toFile: NSTemporaryDirectory() + "sbh-perftest.txt", atomically: true, encoding: .utf8)
        exit(0)
    }
}
