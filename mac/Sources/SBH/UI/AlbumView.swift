import SwiftUI
import AppKit

/// Album design: spreads laid out automatically; click two photos to swap them, try another layout, move a
/// photo to the spread before or after, then export print-ready JPEGs (one per spread).
struct AlbumView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State var design: Album.Design
    @State private var cur = 0
    @State private var picked: Pick?
    @State private var exporting = false
    @State private var done = 0
    @AppStorage("album.per") private var per = 3.0

    struct Pick: Equatable { var s: Int; var c: Int }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Album name", text: $design.name).frame(width: 220).onSubmit(save)
                Picker("", selection: $design.size) { ForEach(Album.sizes, id: \.id) { Text($0.title).tag($0.id) } }.frame(width: 240)
                    .onChange(of: design.size) { _, _ in UserDefaults.standard.set(design.size, forKey: "album.size"); relayoutAll() }
                Picker("", selection: $design.dark) { Text("White pages").tag(false); Text("Black pages").tag(true) }.frame(width: 130)
                    .onChange(of: design.dark) { _, _ in save() }
                Picker("", selection: $design.gap) { Text("No gaps").tag(0.0); Text("Thin gaps").tag(0.1); Text("Gaps").tag(0.15); Text("Wide gaps").tag(0.3) }.frame(width: 110)
                    .onChange(of: design.gap) { _, g in design.margin = g == 0 ? 0 : 0.25; save() }
                Picker("", selection: $per) { ForEach([2.0, 3, 4, 5], id: \.self) { Text("~\(Int($0)) per spread").tag($0) } }.frame(width: 130)
                Button("Lay Out Again") { relayoutAll() }.help("Puts all the album's photos on spreads again")
                Spacer()
                if exporting { ProgressView(value: Double(done), total: Double(max(design.spreads.count, 1))).frame(width: 120) }
                Button("Export Spreads…") { export() }.buttonStyle(.borderedProminent).disabled(exporting || design.spreads.isEmpty)
                Button("Done") { save(); dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Text("Click a photo, then click another (on any spread) to swap them.").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 6)
            HStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(design.spreads.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 3) {
                                spread(i, width: 200, interactive: false)
                                    .overlay(Rectangle().stroke(i == cur ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: i == cur ? 2 : 1))
                                Text("Spread \(i + 1) · \(design.spreads[i].photos.count) photo\(design.spreads[i].photos.count == 1 ? "" : "s")").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle()).onTapGesture { cur = i }
                        }
                    }.padding(10)
                }
                .frame(width: 230).background(.black.opacity(0.15))
                GeometryReader { g in
                    ZStack {
                        Color.black.opacity(0.25)
                        if design.spreads.indices.contains(cur) {
                            let W = min(g.size.width - 40, (g.size.height - 40) * design.aspect)
                            spread(cur, width: max(100, W), interactive: true)
                        } else { Text("The album is empty").foregroundStyle(.secondary) }
                    }
                }
            }
            HStack(spacing: 8) {
                Button { go(cur - 1) } label: { Image(systemName: "chevron.left") }
                Text(design.spreads.isEmpty ? "" : "Spread \(cur + 1) of \(design.spreads.count) · \(design.spreads.reduce(0) { $0 + $1.photos.count }) photos").foregroundStyle(.secondary).font(.callout)
                Button { go(cur + 1) } label: { Image(systemName: "chevron.right") }
                Button("Another Layout") {
                    guard design.spreads.indices.contains(cur) else { return }
                    design.spreads[cur].template = Album.nextTemplate(design.spreads[cur].template, count: design.spreads[cur].photos.count); save()
                }
                Button("Delete Spread") { deleteSpread() }.disabled(design.spreads.isEmpty)
                Spacer()
                if picked != nil {
                    Button("◀ To Previous Spread") { move(-1) }
                    Button("To Next Spread ▶") { move(1) }
                    Button("Remove from Album") { removePicked() }
                }
            }
            .padding(12)
        }
        .frame(minWidth: 1100, minHeight: 740)
        .onAppear { if let lib = state.library { Album.save(lib, design) } }
    }

    @ViewBuilder func spread(_ si: Int, width W: CGFloat, interactive: Bool) -> some View {
        let s = design.spreads[si], H = W / design.aspect
        let rects = Album.cells(design, template: s.template, W: Double(W), H: Double(H))
        ZStack(alignment: .topLeading) {
            Rectangle().fill(design.dark ? Color.black : Color.white)
            ForEach(Array(rects.enumerated()), id: \.offset) { i, r in
                if i < s.photos.count, let lib = state.library, let id = UUID(uuidString: s.photos[i]), let p = lib.photo(id) {
                    ThumbView(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, fill: true)
                        .frame(width: r.width, height: r.height).clipped()
                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: interactive && picked == Pick(s: si, c: i) ? 3 : 0))
                        .contentShape(Rectangle())
                        .onTapGesture { if interactive { click(si, i) } }
                        .offset(x: r.minX, y: r.minY)
                }
            }
            if interactive {
                Path { p in p.move(to: CGPoint(x: W / 2, y: 0)); p.addLine(to: CGPoint(x: W / 2, y: H)) }
                    .stroke(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false)
            }
        }
        .frame(width: W, height: H)
    }

    func save() { if let lib = state.library { Album.save(lib, design) } }
    func go(_ i: Int) { guard !design.spreads.isEmpty else { return }; cur = min(max(i, 0), design.spreads.count - 1) }

    func photo(_ id: String) -> Photo? { UUID(uuidString: id).flatMap { state.library?.photo($0) } }

    func relayoutAll() {
        let photos = design.spreads.flatMap(\.photos).compactMap(photo)
        let n = Album.autoLayout(photos, size: design.size, perSpread: per, name: design.name)
        design.spreads = n.spreads; cur = min(cur, max(0, design.spreads.count - 1)); picked = nil; save()
    }

    func click(_ s: Int, _ c: Int) {
        if let pk = picked, pk != Pick(s: s, c: c) {
            let a = design.spreads[pk.s].photos[pk.c]
            design.spreads[pk.s].photos[pk.c] = design.spreads[s].photos[c]
            design.spreads[s].photos[c] = a
            picked = nil; save()
        } else { picked = picked == Pick(s: s, c: c) ? nil : Pick(s: s, c: c) }
    }

    func deleteSpread() {
        guard design.spreads.indices.contains(cur) else { return }
        design.spreads.remove(at: cur); cur = min(cur, max(0, design.spreads.count - 1)); picked = nil; save()
    }

    func move(_ dir: Int) {
        guard var pk = picked else { return }
        let id = design.spreads[pk.s].photos[pk.c]
        var to = pk.s + dir
        if to < 0 { design.spreads.insert(Album.Spread(), at: 0); to = 0; pk.s += 1 }
        if to >= design.spreads.count { design.spreads.append(Album.Spread()) }
        if design.spreads[to].photos.count >= 7 { state.flash("That spread is full (7 photos)"); return }
        design.spreads[pk.s].photos.remove(at: pk.c)
        if dir < 0 { design.spreads[to].photos.append(id) } else { design.spreads[to].photos.insert(id, at: 0) }
        let d = design
        Album.relayout(d, &design.spreads[to], photo: photo)
        Album.relayout(d, &design.spreads[pk.s], photo: photo)
        let target = design.spreads[to]
        design.spreads.removeAll { $0.photos.isEmpty }
        cur = design.spreads.firstIndex(of: target) ?? 0; picked = nil; save()
    }

    func removePicked() {
        guard let pk = picked else { return }
        design.spreads[pk.s].photos.remove(at: pk.c)
        if design.spreads[pk.s].photos.isEmpty { design.spreads.remove(at: pk.s) }
        else { let d = design; Album.relayout(d, &design.spreads[pk.s], photo: photo) }
        cur = min(cur, max(0, design.spreads.count - 1)); picked = nil; save()
    }

    func export() {
        guard let lib = state.library else { return }
        let a = NSAlert(); a.messageText = "Export Spreads"
        a.informativeText = "Print quality. Album printers usually ask for 300 dpi JPEGs, one file per spread."
        a.addButton(withTitle: "300 dpi (print)"); a.addButton(withTitle: "150 dpi (preview)"); a.addButton(withTitle: "Cancel")
        let r = a.runModal()
        guard r != .alertThirdButtonReturn else { return }
        let dpi = r == .alertFirstButtonReturn ? 300 : 150
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = "Choose the folder for the spreads"; panel.prompt = "Export Here"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        save()
        let d = design, (W, H) = Album.pixels(design, dpi: dpi)
        var jobs: [String: (Photo, URL)] = [:]
        for id in d.spreads.flatMap(\.photos) { if let p = photo(id) { jobs[id] = (p, lib.url(for: p)) } }
        let maskDir = lib.masksDir
        let name = String(d.name.map { "/\\:".contains($0) ? "_" : $0 }).trimmingCharacters(in: .whitespaces)
        exporting = true; done = 0
        Task.detached(priority: .userInitiated) {
            var files: [URL] = []; var err: String?
            for (i, s) in d.spreads.enumerated() {
                let img = Album.render(d, s, W: W, H: H) { id, le in jobs[id].flatMap { Album.photoImage($0.0, url: $0.1, maskDir: maskDir, longEdge: le) } }
                let f = dest.appendingPathComponent(String(format: "%@ - spread %02d.jpg", name.isEmpty ? "Album" : name, i + 1))
                do { try Album.writeJPEG(img, to: f, dpi: dpi); files.append(f) } catch { err = error.localizedDescription }
                let n = i + 1
                await MainActor.run { done = n }
            }
            let fs = files, e = err
            await MainActor.run {
                exporting = false
                state.flash(e ?? "Exported \(fs.count) spreads at \(W)×\(H)")
                if !fs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(fs) }
            }
        }
    }
}
