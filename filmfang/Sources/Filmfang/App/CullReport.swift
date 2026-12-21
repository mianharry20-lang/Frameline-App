import Foundation
import AVFoundation

/// `Filmfang --cull-report <folder> <report.txt> [selects.mp4]`: runs the real engine on every clip in a folder
/// (probe, AI cull, keep-whole for talking) and exports all good parts as one portrait/landscape timeline.
enum CullReport {
    static func runAndExit(folder: String, report: String, movie: String?) {
        setvbuf(stdout, nil, _IOLBF, 0)
        Task.detached {
            var out: [String] = []
            func log(_ s: String) { out.append(s); print(s) }
            let exts: Set<String> = ["mov", "mp4", "m4v", "mxf", "mts"]
            // Same as importing a folder in the app: subfolders are included (cards and shoots are usually sorted into folders).
            let root = URL(fileURLWithPath: folder)
            let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            let files = ((en?.allObjects as? [URL]) ?? []).filter { exts.contains($0.pathExtension.lowercased()) }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            log("Filmfang cull report — \(files.count) clips")
            var media: [Media] = []
            let t0 = Date()
            for url in files {
                let f = url.lastPathComponent
                do {
                    var m = try await MediaProbe.probe(url)
                    let t1 = Date()
                    m.cull = try await VideoCull.analyze(m, settings: CullSettings())
                    let c = m.cull!
                    log(String(format: "\n== %@  %.1f s  %d×%d %@ %.2f fps %@ %@  (analysed in %.1f s)", f, m.duration, m.displayWidth, m.displayHeight,
                               m.isPortrait ? "portrait" : "landscape", m.fps, m.codec, m.input.rawValue, Date().timeIntervalSince(t1)))
                    log("   frames checked: \(c.frames) (every frame)   talking: \(c.speechDetected ? "yes" : "no")\(c.keptWhole ? " → kept whole" : "")   keep \(String(format: "%.1f", c.keepSeconds)) s of \(String(format: "%.1f", m.duration)) s")
                    // numbers behind the verdict (focus: below 0.54 is soft; shake: above 0.007 is shaky)
                    let det = c.detail.filter { $0 >= 0 }.sorted(), sh = c.shake.sorted()
                    func pct(_ v: [Float], _ q: Double) -> Float { v.isEmpty ? -1 : v[min(v.count - 1, Int(Double(v.count) * q))] }
                    log(String(format: "   focus median %.2f (worst 10%% %.2f)   shake median %.4f (worst 10%% %.4f)", pct(det, 0.5), pct(det, 0.1), pct(sh, 0.5), pct(sh, 0.9)))
                    for s in c.segments {
                        // focus and shake inside this part (median / worst), so a wrong verdict can be traced to its numbers
                        let idx = c.times.indices.filter { Double(c.times[$0]) >= s.start && Double(c.times[$0]) < s.end }
                        let d = idx.map { c.detail.indices.contains($0) ? c.detail[$0] : -1 }.filter { $0 >= 0 }.sorted()
                        let j = idx.map { c.shake[$0] }.sorted()
                        let nums = String(format: "[focus %.2f/%.2f shake %.4f/%.4f]", pct(d, 0.5), pct(d, 0.1), pct(j, 0.5), pct(j, 0.9))
                        log(String(format: "   %@ %5.2f – %5.2f  %@  %@", s.good ? "KEEP" : "drop", s.start, s.end, nums, s.reasons.joined(separator: ", ")))
                    }
                    media.append(m)
                } catch { log("\n== \(f): ERROR \(error.localizedDescription)") }
            }
            log(String(format: "\nTotal analysis time %.1f s", Date().timeIntervalSince(t0)))
            if let movie, let first = media.first {
                var seq = Sequence.make(from: first, name: "Selects")
                var at = 0
                for m in media { for s in m.cull!.segments where s.good {
                    _ = seq.place(m, from: s.start, to: min(s.end, m.duration), at: at, overwrite: true)
                    at += max(1, seq.rate.frame(min(s.end, m.duration) - s.start))
                } }
                let dict = Dictionary(uniqueKeysWithValues: media.map { ($0.id, $0) })
                let portrait = seq.height > seq.width
                let preset = ExportPreset(name: "test", detail: "", avPreset: AVAssetExportPresetHighestQuality, fileType: .mp4, ext: "mp4",
                                          width: portrait ? 540 : 960, height: portrait ? 960 : 540)
                do {
                    let t2 = Date()
                    try await Exporter.export(seq, media: dict, preset: preset, to: URL(fileURLWithPath: movie)) { _ in }
                    let d = try await AVURLAsset(url: URL(fileURLWithPath: movie)).load(.duration).seconds
                    log(String(format: "Selects timeline: %d parts, %.1f s, %d×%d → exported %.1f s in %.1f s", seq.clips.filter { $0.kind == .video }.count,
                               seq.rate.seconds(seq.duration), seq.width, seq.height, d, Date().timeIntervalSince(t2)))
                } catch { log("Selects export FAILED: \(error.localizedDescription)") }
            }
            try? out.joined(separator: "\n").write(toFile: report, atomically: true, encoding: .utf8)
            exit(0)
        }
        dispatchMain()
    }
}
