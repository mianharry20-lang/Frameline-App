import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ExportSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var opts = ExportSheet.loadOptions()
    @State private var folder: URL? = UserDefaults.standard.string(forKey: "exportFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
    @State private var running = false
    @State private var done = 0
    @State private var errors: [String] = []
    @State private var finished = false
    @State private var revealAfter = true

    var ids: [UUID] { state.targets }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export \(ids.count) Photo\(ids.count == 1 ? "" : "s")").font(.title2.bold())
            Form {
                Section("Location") {
                    HStack {
                        Text(folder?.path ?? "Choose a folder…").lineLimit(1).truncationMode(.middle).foregroundStyle(folder == nil ? .secondary : .primary)
                        Spacer()
                        Button("Choose…") { choose() }
                    }
                    Toggle("Show in Finder when done", isOn: $revealAfter)
                }
                Section("File naming") {
                    Picker("Name", selection: $opts.naming) {
                        Text("Original file name").tag(0); Text("File name + “-edit”").tag(1); Text("Custom name + sequence").tag(2)
                    }
                    if opts.naming == 2 { TextField("Custom name", text: $opts.custom) }
                }
                Section("File settings") {
                    Picker("Format", selection: $opts.format) { ForEach(Engine.ExportOptions.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    if opts.format == .heicHDR {
                        Text("Bright highlights stay HDR on HDR screens (iPhone, MacBook Pro, iPad). Turn on HDR in the Basic panel to set how bright. Camera details are not copied into HDR files.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if opts.format == .jpeg || opts.format == .heic || opts.format == .heicHDR {
                        HStack { Text("Quality"); Slider(value: $opts.quality, in: 30...100, step: 1); Text("\(Int(opts.quality))").monospacedDigit().frame(width: 32) }
                    }
                    Picker("Colour space", selection: $opts.space) { ForEach(Engine.ExportOptions.Space.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                }
                Section("Image sizing") {
                    Toggle("Resize to fit (long edge)", isOn: $opts.resize)
                    if opts.resize {
                        Picker("Long edge", selection: $opts.longEdge) {
                            ForEach([1080.0, 1600, 2048, 2560, 3000, 4096, 6000], id: \.self) { Text("\(Int($0)) px").tag($0) }
                        }
                    }
                    Picker("Social size", selection: $opts.social) {
                        ForEach(Engine.ExportOptions.socialSizes, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    if opts.social > 0 {
                        Picker("Fit", selection: $opts.socialFit) {
                            ForEach(Engine.ExportOptions.socialFits.indices, id: \.self) { Text(Engine.ExportOptions.socialFits[$0]).tag($0) }
                        }
                    }
                    Picker("Output sharpening", selection: $opts.outputSharpen) { Text("None").tag(0); Text("Screen").tag(1); Text("Print").tag(2) }
                }
                Section("Metadata & watermark") {
                    Toggle("Keep camera metadata (EXIF; location is always removed)", isOn: $opts.keepMetadata)
                    TextField("Copyright", text: $opts.copyright)
                    Toggle("Add watermark", isOn: $opts.watermark)
                    if opts.watermark {
                        TextField("Watermark text", text: $opts.watermarkText)
                        HStack { Text("Size"); Slider(value: $opts.watermarkSize, in: 1...10); Text(String(format: "%.1f %%", opts.watermarkSize)).frame(width: 48) }
                        HStack { Text("Opacity"); Slider(value: $opts.watermarkOpacity, in: 10...100); Text("\(Int(opts.watermarkOpacity)) %").frame(width: 48) }
                        Picker("Position", selection: $opts.watermarkPos) {
                            ForEach(Engine.ExportOptions.positions.indices, id: \.self) { Text(Engine.ExportOptions.positions[$0]).tag($0) }
                        }
                        HStack {
                            Text(opts.logoPath.isEmpty ? "No logo" : (opts.logoPath as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(opts.logoPath.isEmpty ? .secondary : .primary)
                            Spacer()
                            if !opts.logoPath.isEmpty { Button("Remove") { opts.logoPath = "" } }
                            Button("Logo (PNG)…") { chooseLogo() }
                        }
                        if !opts.logoPath.isEmpty {
                            HStack { Text("Logo size"); Slider(value: $opts.logoSize, in: 4...40); Text("\(Int(opts.logoSize)) %").frame(width: 48) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 430)
            if running || finished {
                ProgressView(value: Double(done), total: Double(max(ids.count, 1)))
                Text(finished ? "Exported \(done - errors.count) of \(ids.count)" + (errors.isEmpty ? "" : " – \(errors.count) failed") : "Exporting \(min(done + 1, ids.count)) of \(ids.count)…")
                    .font(.callout)
                ForEach(errors, id: \.self) { Text($0).font(.caption).foregroundStyle(.red) }
            }
            HStack {
                Spacer()
                Button(finished ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                if !finished {
                    Button("Export") { run() }.keyboardShortcut(.defaultAction).disabled(running || ids.isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    static func loadOptions() -> Engine.ExportOptions {
        guard let d = UserDefaults.standard.data(forKey: "exportOptions"), let o = try? JSONDecoder().decode(Engine.ExportOptions.self, from: d) else { return Engine.ExportOptions() }
        return o
    }

    func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Export Here"
        if p.runModal() == .OK, let u = p.url { folder = u; UserDefaults.standard.set(u.path, forKey: "exportFolder") }
    }

    func chooseLogo() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .jpeg]
        p.message = "Choose your logo (a PNG with a transparent background looks best)"
        if p.runModal() == .OK, let u = p.url { opts.logoPath = u.path }
    }

    func run() {
        if folder == nil { choose() }
        guard let folder, let lib = state.library else { return }
        if let d = try? JSONEncoder().encode(opts) { UserDefaults.standard.set(d, forKey: "exportOptions") }
        let jobs: [(Photo, URL)] = ids.compactMap { id in lib.photo(id).map { ($0, lib.url(for: $0)) } }
        let maskDir = lib.masksDir, o = opts
        running = true; done = 0; errors = []
        Task.detached(priority: .userInitiated) {
            var written: [URL] = []
            for (i, job) in jobs.enumerated() {
                let (p, src) = job
                let ext: String
                ext = o.format.fileExtension
                let base = (p.name as NSString).deletingPathExtension
                var name: String
                switch o.naming {
                case 1: name = base + "-edit"
                case 2: name = String(format: "%@-%03d", o.custom.isEmpty ? "Bildfang" : o.custom, i + 1)
                default: name = base
                }
                if let vc = p.virtualCopy { name += "-" + vc.replacingOccurrences(of: " ", with: "") }
                var dest = folder.appendingPathComponent(name).appendingPathExtension(ext)
                var n = 2
                while FileManager.default.fileExists(atPath: dest.path) { dest = folder.appendingPathComponent("\(name)-\(n)").appendingPathExtension(ext); n += 1 }
                var err: String?
                do { try Engine.shared.export(p, sourceURL: src, maskDir: maskDir, to: dest, options: o); written.append(dest) }
                catch { err = "\(p.name): \(error.localizedDescription)" }
                let e = err
                await MainActor.run { done = i + 1; if let e { errors.append(e) } }
            }
            let w = written
            await MainActor.run {
                running = false; finished = true
                state.flash("Exported \(w.count) photo\(w.count == 1 ? "" : "s")")
                if revealAfter && !w.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(w) }
            }
        }
    }
}
