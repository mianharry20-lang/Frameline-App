import SwiftUI
import Photos

/// Export on the phone: same engine and options as the Mac. Files go to Bildfang/Exports (Files app),
/// and can be saved to Photos or shared (AirDrop, WhatsApp, Instagram…).
struct BExportTab: View {
    @EnvironmentObject var state: AppState
    @AppStorage("B.export") private var saved = Data()
    @State private var o = Engine.ExportOptions()
    @State private var which = 0          // 0 selection / active, 1 picks, 2 all shown
    @State private var running = false
    @State private var done = 0
    @State private var total = 0
    @State private var written: [URL] = []
    @State private var errors: [String] = []
    @State private var toPhotos = true

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                BCard(title: "Photos") {
                    Picker("", selection: $which) {
                        Text(state.selection.isEmpty ? "This photo" : "Selected (\(state.selection.count))").tag(0)
                        Text("Picks (\(state.counts.picks))").tag(1)
                        Text("All shown (\(state.visible.count))").tag(2)
                    }.pickerStyle(.segmented)
                }
                BCard(title: "Size for") {
                    ForEach(Engine.ExportOptions.socialSizes, id: \.id) { s in
                        Button { o.social = s.id } label: {
                            HStack { Text(s.title).font(.subheadline); Spacer(); if o.social == s.id { Image(systemName: "checkmark").foregroundStyle(B.accent) } }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if o.social != 0 {
                        Picker("Fit", selection: $o.socialFit) { Text("Fill").tag(0); Text("Blurred border").tag(1); Text("White border").tag(2) }.pickerStyle(.segmented)
                    }
                }
                BCard(title: "File") {
                    Picker("Format", selection: $o.format) { ForEach(Engine.ExportOptions.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    if o.format == .jpeg || o.format == .heic { BSlider(label: "Quality", value: $o.quality, range: 50...100, format: "%.0f") }
                    if o.social == 0 {
                        Toggle("Resize long edge", isOn: $o.resize)
                        if o.resize { BSlider(label: "Long edge (px)", value: $o.longEdge, range: 1000...6000, format: "%.0f", reset: 2048) }
                    }
                    Picker("Sharpen for", selection: $o.outputSharpen) { Text("None").tag(0); Text("Screen").tag(1); Text("Print").tag(2) }
                    Toggle("Keep camera data (EXIF/GPS)", isOn: $o.keepMetadata)
                }
                .font(.subheadline).tint(B.accent)
                BCard(title: "Watermark") {
                    Toggle("Text watermark", isOn: $o.watermark).tint(B.accent)
                    if o.watermark {
                        TextField("Text", text: $o.watermarkText).textFieldStyle(.roundedBorder)
                        BSlider(label: "Size", value: $o.watermarkSize, range: 1...10, format: "%.1f %%", reset: 3)
                        BSlider(label: "Opacity", value: $o.watermarkOpacity, range: 10...100, format: "%.0f %%", reset: 70)
                        Picker("Position", selection: $o.watermarkPos) {
                            Text("Bottom right").tag(0); Text("Bottom left").tag(1); Text("Bottom centre").tag(2)
                            Text("Top right").tag(3); Text("Top left").tag(4); Text("Centre").tag(5)
                        }
                    }
                }
                .font(.subheadline)
                BCard {
                    Toggle("Also save to Photos", isOn: $toPhotos).font(.subheadline).tint(B.accent)
                    if running {
                        ProgressView(value: Double(done), total: Double(max(total, 1))) { Text("Exporting \(done) of \(total)").font(.caption) }
                    } else {
                        Button { start() } label: { Label("Export \(ids.count) photo\(ids.count == 1 ? "" : "s")", systemImage: "square.and.arrow.up") }
                            .buttonStyle(BPill(prominent: true)).disabled(ids.isEmpty)
                    }
                    if !written.isEmpty && !running {
                        ShareLink(items: written) { Label("Share \(written.count) file\(written.count == 1 ? "" : "s")", systemImage: "square.and.arrow.up.on.square") }
                            .buttonStyle(BPill())
                        Text("Saved in Files › On My iPhone › Bildfang › Exports").font(.caption).foregroundStyle(B.dim)
                    }
                    ForEach(errors, id: \.self) { Text($0).font(.caption).foregroundStyle(B.bad) }
                }
            }
            .padding().frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .foregroundStyle(B.text)
        .onAppear { if let d = try? JSONDecoder().decode(Engine.ExportOptions.self, from: saved) { o = d } else { o.social = 1 } }
        .onChange(of: o) { _, v in if let d = try? JSONEncoder().encode(v) { saved = d } }
    }

    var ids: [UUID] {
        switch which {
        case 1: return state.visible.filter { $0.flag == 1 }.map(\.id).nilIfEmpty ?? state.photos.filter { $0.flag == 1 }.map(\.id)
        case 2: return state.visible.map(\.id)
        default: return state.selection.isEmpty ? (state.activeID.map { [$0] } ?? []) : state.visible.map(\.id).filter { state.selection.contains($0) }
        }
    }

    static var folder: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Bildfang/Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func start() {
        guard let lib = state.library else { return }
        let jobs = ids.compactMap { id in lib.photo(id).map { ($0, lib.url(for: $0)) } }
        let opts = o, maskDir = lib.masksDir, folder = Self.folder, photos = toPhotos
        running = true; done = 0; total = jobs.count; written = []; errors = []
        Task.detached(priority: .userInitiated) {
            var out: [URL] = []
            for (i, (p, src)) in jobs.enumerated() {
                let base = (p.name as NSString).deletingPathExtension
                var dest = folder.appendingPathComponent(base).appendingPathExtension(opts.format.fileExtension)
                var n = 2
                while FileManager.default.fileExists(atPath: dest.path) { dest = folder.appendingPathComponent("\(base)-\(n)").appendingPathExtension(opts.format.fileExtension); n += 1 }
                var err: String?
                do { try Engine.shared.export(p, sourceURL: src, maskDir: maskDir, to: dest, options: opts); out.append(dest) }
                catch { err = "\(p.name): \(error.localizedDescription)" }
                let e = err, d = i + 1
                await MainActor.run { done = d; if let e { errors.append(e) } }
            }
            let w = out
            if photos && !w.isEmpty {
                let ok = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                if ok == .authorized || ok == .limited {
                    try? await PHPhotoLibrary.shared().performChanges {
                        for u in w { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: u, options: nil) }
                    }
                }
            }
            await MainActor.run {
                written = w; running = false
                state.flash("Exported \(w.count) photo\(w.count == 1 ? "" : "s")" + (photos ? " · saved to Photos" : ""))
            }
        }
    }
}

extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
