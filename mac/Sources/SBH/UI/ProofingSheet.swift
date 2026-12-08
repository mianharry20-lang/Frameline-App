import SwiftUI
import AppKit

/// Client Gallery: a page the client opens on any phone or computer to heart the photos they want.
struct ProofingSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @AppStorage("proof.title") private var title = ""
    @AppStorage("proof.by") private var by = ""
    @AppStorage("proof.size") private var size = 1600
    @AppStorage("proof.onefile") private var oneFile = true
    @AppStorage("proof.wm") private var mark = true
    @State private var running = false
    @State private var done = 0
    @State private var error = ""

    var ids: [UUID] { state.targets }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Client Gallery").font(.title2.bold())
            Text("Makes a page with \(ids.count) photo\(ids.count == 1 ? "" : "s"). Your client opens it on any phone or computer, taps ♥ on the photos they want and sends you a short code (WhatsApp, email). Paste it in Import Client Picks.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Title", text: $title, prompt: Text("e.g. Ayesha & Bilal – Mehndi"))
                TextField("Photographer", text: $by, prompt: Text("Your name or studio"))
                Picker("Photo size", selection: $size) { Text("1200 px (smallest)").tag(1200); Text("1600 px").tag(1600); Text("2048 px").tag(2048) }
                Toggle("One file with the photos inside (easiest to send on WhatsApp)", isOn: $oneFile)
                Toggle("Add my watermark (text / logo from Export settings)", isOn: $mark)
            }
            Text("Without “one file”, you get a folder (index.html + photos) and a .zip of it – good for Google Drive or your website.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if running { ProgressView(value: Double(done), total: Double(max(ids.count, 1))) { Text("Making gallery \(done) of \(ids.count)…").font(.caption) } }
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                Button("Make Gallery…") { make() }.keyboardShortcut(.defaultAction).disabled(running || ids.isEmpty)
            }
        }
        .padding(20).frame(width: 520)
    }

    func make() {
        guard let lib = state.library else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = "Choose where to save the client gallery"; panel.prompt = "Save Here"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        var t = title.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { t = "Photos " + Date().formatted(date: .abbreviated, time: .omitted) }
        var o = ExportSheet.loadOptions()
        o.format = .jpeg; o.quality = 82; o.resize = true; o.longEdge = Double(size); o.outputSharpen = 1; o.social = 0; o.space = .srgb; o.keepMetadata = false
        o.watermark = mark && (!o.watermarkText.trimmingCharacters(in: .whitespaces).isEmpty || FileManager.default.fileExists(atPath: o.logoPath))
        running = true; done = 0; error = ""
        ProofingSheet.make(lib: lib, ids: ids, dest: dest, title: t, by: by.trimmingCharacters(in: .whitespaces), oneFile: oneFile, options: o,
                           progress: { done = $0 }) { result in
            running = false
            switch result {
            case .success(let url): state.flash("Client gallery ready"); NSWorkspace.shared.activateFileViewerSelecting([url]); dismiss()
            case .failure(let e): error = e.localizedDescription
            }
        }
    }

    /// Renders the gallery in the background; finish gets the file to send (the .html or the .zip).
    @MainActor static func make(lib: Library, ids: [UUID], dest: URL, title: String, by: String, oneFile: Bool, options o: Engine.ExportOptions,
                                progress: @escaping (Int) -> Void = { _ in }, finish: @escaping (Result<URL, Error>) -> Void) {
        guard let tpl = Proofing.template() else { finish(.failure(SBHError("The gallery page is missing from the app"))); return }
        let jobs: [(Photo, URL)] = ids.compactMap { id in lib.photo(id).map { ($0, lib.url(for: $0)) } }
        let g = Proofing.remember(lib, title: title, ids: jobs.map(\.0.id))
        let maskDir = lib.masksDir
        var safe = String(title.map { "/\\:".contains($0) ? "_" : $0 }).trimmingCharacters(in: .whitespaces)
        while safe.hasPrefix(".") { safe.removeFirst() }
        if safe.isEmpty { safe = "Client gallery" }
        let name = safe
        Task.detached(priority: .userInitiated) {
            do {
                let fm = FileManager.default
                let tmp = fm.temporaryDirectory.appendingPathComponent("bildfang-gallery-" + UUID().uuidString)
                try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: tmp) }
                var folder = dest.appendingPathComponent(name)
                if !oneFile {
                    var k = 2; while fm.fileExists(atPath: folder.path) { folder = dest.appendingPathComponent("\(name) \(k)"); k += 1 }
                    try fm.createDirectory(at: folder.appendingPathComponent("photos"), withIntermediateDirectories: true)
                }
                var srcs: [String] = []
                for (i, (p, src)) in jobs.enumerated() {
                    let file = String(format: "%03d.jpg", i + 1)
                    let out = oneFile ? tmp.appendingPathComponent(file) : folder.appendingPathComponent("photos").appendingPathComponent(file)
                    try? Engine.shared.export(p, sourceURL: src, maskDir: maskDir, to: out, options: o)
                    if oneFile { srcs.append((try? Data(contentsOf: out)).map { "data:image/jpeg;base64," + $0.base64EncodedString() } ?? "") }
                    else { srcs.append("photos/" + file) }
                    let d = i + 1
                    await MainActor.run { progress(d) }
                }
                guard let html = Proofing.page(template: tpl, id: g.id.uuidString, title: title, by: by, srcs: srcs) else { throw SBHError("Could not write the gallery page") }
                var result: URL
                if oneFile {
                    result = dest.appendingPathComponent(name + ".html"); var k = 2
                    while fm.fileExists(atPath: result.path) { result = dest.appendingPathComponent("\(name) \(k).html"); k += 1 }
                    try html.write(to: result, atomically: true, encoding: .utf8)
                } else {
                    try html.write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
                    result = folder.appendingPathExtension("zip")
                    try? fm.removeItem(at: result)
                    let zip = Process()
                    zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    zip.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, result.path]
                    try zip.run(); zip.waitUntilExit()
                    if zip.terminationStatus != 0 { result = folder }
                }
                let r = result
                await MainActor.run { finish(.success(r)) }
            } catch {
                let e = error
                await MainActor.run { finish(.failure(e)) }
            }
        }
    }
}

struct ImportPicksSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var text = ""
    @State private var report = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Client Picks").font(.title2.bold())
            Text("Paste the message your client sent (it contains a code like [BILDFANG-PICKS|…]). You can paste several messages at once.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).frame(height: 140)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            if !report.isEmpty { Text(report).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(report.isEmpty ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") { run() }.keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 520)
    }

    func run() {
        guard let lib = state.library else { return }
        let res = Proofing.apply(lib, text: text)
        if res.isEmpty { report = "No selection code found. It looks like [BILDFANG-PICKS|…] – ask your client to press “Send my selection” and copy everything."; return }
        report = res.map { r in
            r.collection == nil ? "• \(r.who): this gallery was made in another library or deleted – nothing changed."
                : "• \(r.who) – \(r.gallery): \(r.found) photo\(r.found == 1 ? "" : "s") marked as Picks" + (r.missing > 0 ? " (\(r.missing) no longer in the library)" : "")
        }.joined(separator: "\n")
        if let c = res.last(where: { $0.collection != nil })?.collection { state.filter.source = c.uuidString }
        text = ""
    }
}
