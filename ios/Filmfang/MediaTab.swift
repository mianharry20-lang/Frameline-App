import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

/// A video picked from Photos, copied into Filmfang's own folder (iOS only lends the file for a moment).
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            PickedMovie(url: try MediaInbox.keep(received.file, move: false))
        }
    }
}

enum MediaInbox {
    /// Documents/Footage – visible in the Files app as "On My iPhone › Filmfang".
    static var folder: URL {
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Footage", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }
    /// Copies (or moves) a file into the footage folder under a free name and returns the new place.
    static func keep(_ src: URL, move: Bool) throws -> URL {
        let fm = FileManager.default
        var dst = folder.appendingPathComponent(src.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dst.path) {
            dst = folder.appendingPathComponent("\(src.deletingPathExtension().lastPathComponent) \(n).\(src.pathExtension)"); n += 1
        }
        if move { try fm.moveItem(at: src, to: dst) } else { try fm.copyItem(at: src, to: dst) }
        return dst
    }
}

struct MediaTab: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var thumbs = Thumbs.shared
    @State private var picks: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var selecting = false

    private let cols = [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Card {
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $picks, matching: .videos, preferredItemEncoding: .current) {
                            Label("Photos", systemImage: "photo.stack")
                        }.buttonStyle(PillButtonStyle(prominent: true))
                        Button { showFiles = true } label: { Label("Files / NAS", systemImage: "folder") }
                            .buttonStyle(PillButtonStyle())
                    }
                    Text("Original quality is kept (10-bit HDR, ProRes, S-Log3 and Apple Log are read as they are).")
                        .font(.caption).foregroundStyle(FF.dim)
                }
                if app.project.media.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "film.stack").font(.system(size: 40)).foregroundStyle(FF.dim)
                        Text("Add videos to start").foregroundStyle(FF.dim)
                    }.padding(.top, 40)
                } else {
                    HStack {
                        Text("\(app.project.media.count) clip(s)").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(selecting ? "Done" : "Select") { selecting.toggle(); if !selecting { app.selectedMedia = [] } }
                    }.padding(.horizontal, 4)
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach(app.project.media) { m in tile(m) }
                    }
                    if selecting && !app.selectedMedia.isEmpty { selectionActions }
                }
            }
            .padding(12)
        }
        .onChange(of: picks) { _, items in importPicks(items) }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .video, .audio, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { importFiles(urls) }
        }
    }

    func tile(_ m: Media) -> some View {
        let sel = app.selectedMedia.contains(m.id)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(FF.well).frame(maxWidth: .infinity).frame(height: 92)
                    .overlay { CGImageView(image: thumbs.image(m)).aspectRatio(contentMode: .fill) }
                    .clipped()
                Text(String(format: "%d:%02d", Int(m.duration) / 60, Int(m.duration) % 60))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).padding(.horizontal, 4).padding(.vertical, 1)
                    .background(.black.opacity(0.6), in: Capsule()).padding(4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? FF.tint(.media) : .clear, lineWidth: 2.5))
            HStack(spacing: 4) {
                if m.input.isLog { badge(m.input.short, FF.warn) }
                if m.bitDepth > 8 { badge("\(m.bitDepth)-bit", FF.accent) }
                if m.isPortrait { badge("9:16", FF.dim) }
                if m.cull != nil { Image(systemName: "checkmark.seal.fill").font(.system(size: 10)).foregroundStyle(FF.good) }
            }
            Text(m.name).font(.system(size: 11)).foregroundStyle(FF.dim).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selecting { if sel { app.selectedMedia.remove(m.id) } else { app.selectedMedia.insert(m.id) } }
            else { app.appendToTimeline([m.id]); app.status = "Added \(m.name) to the timeline." }
        }
        .contextMenu {
            Button { app.appendToTimeline([m.id]) } label: { Label("Add to timeline", systemImage: "plus.rectangle.on.rectangle") }
            Button { app.newSequence(from: m) } label: { Label("New timeline from this clip", systemImage: "film.stack") }
            Button { app.analyze([m.id]); app.page = .cut } label: { Label("AI Cull this clip", systemImage: "wand.and.stars") }
            Menu("Colour format") {
                Button("Automatic (\(m.detectedInput.short))") { app.setInput(nil, for: [m.id]) }
                ForEach(ColorInput.allCases) { c in Button(c.label) { app.setInput(c, for: [m.id]) } }
            }
            Button(role: .destructive) { app.removeMedia([m.id]) } label: { Label("Remove from project", systemImage: "trash") }
        }
    }

    var selectionActions: some View {
        let ids = app.project.media.map(\.id).filter { app.selectedMedia.contains($0) }
        return VStack(spacing: 8) {
            Button { app.appendToTimeline(ids) } label: { Label("Add \(ids.count) to timeline", systemImage: "plus.rectangle.on.rectangle") }
                .buttonStyle(PillButtonStyle(prominent: true))
            HStack(spacing: 8) {
                Button { app.analyze(ids); app.page = .cut } label: { Label("AI Cull", systemImage: "wand.and.stars") }.buttonStyle(PillButtonStyle())
                Button(role: .destructive) { app.removeMedia(Set(ids)); selecting = false } label: { Label("Remove", systemImage: "trash") }.buttonStyle(PillButtonStyle())
            }
        }
    }

    func badge(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
            .background(c.opacity(0.22), in: Capsule()).foregroundStyle(c)
    }

    func importPicks(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        app.busy = "Copying \(items.count) video(s) from Photos…"; app.progress = 0
        Task {
            var urls: [URL] = []
            for (i, it) in items.enumerated() {
                if let mv = try? await it.loadTransferable(type: PickedMovie.self) { urls.append(mv.url) }
                app.progress = Double(i + 1) / Double(items.count)
            }
            picks = []
            app.busy = nil
            if urls.isEmpty { app.status = "Could not read those videos." } else { app.importURLs(urls) }
        }
    }

    func importFiles(_ urls: [URL]) {
        app.busy = "Copying from Files…"; app.progress = 0
        Task.detached(priority: .userInitiated) {
            var out: [URL] = []
            for u in urls {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                    let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                    while let f = en?.nextObject() as? URL { if MediaProbe.isMedia(f), let k = try? MediaInbox.keep(f, move: false) { out.append(k) } }
                } else if let k = try? MediaInbox.keep(u, move: false) { out.append(k) }
            }
            await MainActor.run {
                app.busy = nil
                if out.isEmpty { app.status = "Nothing could be copied." } else { app.importURLs(out) }
            }
        }
    }
}
