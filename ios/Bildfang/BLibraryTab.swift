import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// A photo picked from the Photos app, copied into Bildfang's library (RAW and HEIC kept as they are).
struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bildfang-in", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dst = dir.appendingPathComponent(String(UUID().uuidString.prefix(6)) + "-" + received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: dst)
            return PickedPhoto(url: dst)
        }
    }
}

struct BLibraryTab: View {
    @EnvironmentObject var state: AppState
    @Binding var tabRaw: String
    @State private var picks: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var selecting = false
    @State private var showFilter = false

    private let cols = [GridItem(.adaptive(minimum: 100, maximum: 170), spacing: 4)]

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                BCard {
                    HStack(spacing: 8) {
                        PhotosPicker(selection: $picks, maxSelectionCount: 500, matching: .images, preferredItemEncoding: .current) {
                            Label("Photos", systemImage: "photo.stack")
                        }.buttonStyle(BPill(prominent: true))
                        Button { showFiles = true } label: { Label("Files / NAS", systemImage: "folder") }.buttonStyle(BPill())
                    }
                    Text("RAW (DNG, ARW, CR3, NEF…), HEIC and JPEG. Originals are never changed.").font(.caption).foregroundStyle(B.dim)
                }
                filterBar
                if let lib = state.library {
                    let list = state.visible
                    HStack {
                        Text("\(list.count) of \(lib.photos.count)").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(selecting ? "Done" : "Select") { selecting.toggle(); if !selecting { state.selection = [] } }
                    }.padding(.horizontal, 4)
                    LazyVGrid(columns: cols, spacing: 4) {
                        ForEach(list) { p in tile(p, lib) }
                    }
                    if list.isEmpty { Text(lib.photos.isEmpty ? "Add photos to start" : "No photos match the filter").foregroundStyle(B.dim).padding(.top, 30) }
                }
            }
            .padding(10)
        }
        .safeAreaInset(edge: .bottom) { if selecting && !state.selection.isEmpty { selectionBar } }
        .onChange(of: picks) { _, items in importPicks(items) }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .rawImage, .folder], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            var local: [URL] = []
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bildfang-in", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for u in urls {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                let dst = dir.appendingPathComponent(u.lastPathComponent)
                try? FileManager.default.removeItem(at: dst)
                if (try? FileManager.default.copyItem(at: u, to: dst)) != nil { local.append(dst) }
            }
            state.importURLs(local, copy: true)
        }
    }

    var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                let c = state.counts
                BChip(title: "All \(c.all)", on: state.filter.source == "all" && state.filter.flag == 0 && state.filter.minRating == 0) {
                    state.filter = LibraryFilter()
                }
                BChip(title: "Picks \(c.picks)", icon: "flag.fill", on: state.filter.source == "picks") { state.filter.source = "picks" }
                BChip(title: "Edited \(c.edited)", icon: "slider.horizontal.3", on: state.filter.source == "edited") { state.filter.source = "edited" }
                BChip(title: "★★★+", on: state.filter.minRating == 3) { state.filter.minRating = state.filter.minRating == 3 ? 0 : 3 }
                BChip(title: "Hide rejects", icon: "xmark", on: state.filter.flag == 3) { state.filter.flag = state.filter.flag == 3 ? 0 : 3 }
                if c.raw > 0 { BChip(title: "RAW \(c.raw)", on: state.filter.source == "raw") { state.filter.source = "raw" } }
                Menu {
                    ForEach(SortOrder.allCases, id: \.self) { s in Button { state.sort = s } label: { Label(s.rawValue, systemImage: state.sort == s ? "checkmark" : "") } }
                } label: { Label("Sort", systemImage: "arrow.up.arrow.down").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 7).background(Color.white.opacity(0.08), in: Capsule()) }
            }
        }
    }

    func tile(_ p: Photo, _ lib: Library) -> some View {
        let sel = state.selection.contains(p.id)
        return BThumb(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 360)
            .aspectRatio(1, contentMode: .fill)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 2) {
                    if p.flag == 1 { Image(systemName: "flag.fill").foregroundStyle(B.good) }
                    if p.flag == -1 { Image(systemName: "xmark.circle.fill").foregroundStyle(B.bad) }
                    if p.rating > 0 { Text(String(repeating: "★", count: p.rating)).foregroundStyle(B.warn) }
                    if p.cull?.keeper == true { Image(systemName: "checkmark.seal.fill").foregroundStyle(B.accent) }
                    if p.isRaw { Text("RAW").font(.system(size: 8, weight: .heavy)) }
                }
                .font(.system(size: 10)).padding(3).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4)).padding(3)
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(sel ? B.accent : (p.id == state.activeID ? Color.white.opacity(0.6) : .clear), lineWidth: sel ? 3 : 1))
            .opacity(p.flag == -1 ? 0.55 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                if selecting { if sel { state.selection.remove(p.id) } else { state.selection.insert(p.id) } }
                else { state.setActive(p.id); tabRaw = BTab.develop.rawValue }
            }
            .contextMenu {
                Button { state.setActive(p.id); state.setFlag(1) } label: { Label("Pick", systemImage: "flag") }
                Button { state.setActive(p.id); state.setFlag(-1) } label: { Label("Reject", systemImage: "xmark") }
                Menu("Rating") { ForEach(0...5, id: \.self) { r in Button(r == 0 ? "None" : String(repeating: "★", count: r)) { state.setActive(p.id); state.setRating(r) } } }
                Button { state.setActive(p.id); state.virtualCopy() } label: { Label("Virtual copy", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { state.removeTargets([p.id], deleteFiles: true) } label: { Label("Delete", systemImage: "trash") }
            }
    }

    var selectionBar: some View {
        HStack(spacing: 6) {
            Button { state.setFlag(1) } label: { Image(systemName: "flag.fill") }.buttonStyle(BPill())
            Button { state.setFlag(-1) } label: { Image(systemName: "xmark") }.buttonStyle(BPill())
            Menu { ForEach(0...5, id: \.self) { r in Button(r == 0 ? "No rating" : String(repeating: "★", count: r)) { state.setRating(r) } } } label: { Image(systemName: "star.fill") }.buttonStyle(BPill())
            Menu {
                ForEach(Presets.builtin) { p in Button(p.folder + " · " + p.name) { state.applyPreset(p.dict, name: p.name, look: false, ids: Array(state.selection)) } }
            } label: { Image(systemName: "camera.filters") }.buttonStyle(BPill())
            Button { state.balanceTone(Array(state.selection)) } label: { Image(systemName: "wand.and.rays") }.buttonStyle(BPill())
            Button(role: .destructive) { state.removeTargets(state.selection, deleteFiles: true); selecting = false } label: { Image(systemName: "trash") }.buttonStyle(BPill())
        }
        .padding(8).background(.ultraThinMaterial)
    }

    func importPicks(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        state.busyMessage = "Copying \(items.count) photo(s)…"
        Task {
            var urls: [URL] = []
            for it in items { if let p = try? await it.loadTransferable(type: PickedPhoto.self) { urls.append(p.url) } }
            picks = []
            state.busyMessage = nil
            state.importURLs(urls, copy: true)
        }
    }
}
