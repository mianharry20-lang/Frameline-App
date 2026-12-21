import SwiftUI
import UniformTypeIdentifiers

/// More: portrait retouch, people, client proofing gallery, preset install and about.
struct BMoreTab: View {
    @EnvironmentObject var state: AppState
    @AppStorage("BTab") private var tabRaw = BTab.more.rawValue
    @State private var skin = 40.0
    @State private var eyes = 30.0
    @State private var teeth = 30.0
    @State private var importing = false
    @State private var galleryTitle = "Wedding"
    @State private var galleryBy = Branding.name.isEmpty ? "Bildfang" : Branding.name
    @State private var galleryBusy = 0
    @State private var galleryTotal = 0
    @State private var galleryFile: URL?
    @State private var picksText = ""
    @State private var renaming: PersonName?
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                retouch
                people
                proofing
                BCard(title: "Presets") {
                    Text("Install Lightroom presets (.xmp, .lrtemplate or DNG) from Files. They appear under Develop › Presets › Imported.")
                        .font(.footnote).foregroundStyle(B.dim)
                    Button { importing = true } label: { Label("Install presets", systemImage: "square.and.arrow.down") }.buttonStyle(BPill())
                }
                BCard(title: "About") {
                    Text("Bildfang for iPhone · no licence needed").font(.subheadline)
                    Text("Library: Files › On My iPhone › Bildfang. Photos, AI Cull and AI masks run on this iPhone; nothing is uploaded.")
                        .font(.footnote).foregroundStyle(B.dim)
                    Text("\(state.photos.count) photos · \(state.counts.edited) edited").font(.footnote).foregroundStyle(B.dim)
                }
            }
            .padding().frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .foregroundStyle(B.text)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .item], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory.appendingPathComponent("presets-" + UUID().uuidString)
            try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            var local: [URL] = []
            for u in urls {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                let d = tmp.appendingPathComponent(u.lastPathComponent)
                if (try? fm.copyItem(at: u, to: d)) != nil { local.append(d) }
            }
            _ = state.importPresets(local)
            try? fm.removeItem(at: tmp)
        }
        .alert("Name this person", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let r = renaming, let lib = state.library, let i = lib.people.firstIndex(where: { $0.id == r.id }) {
                    lib.people[i].name = newName; lib.saveNow(); state.objectWillChange.send()
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    var retouch: some View {
        BCard(title: "Portrait retouch") {
            Text(state.selection.isEmpty ? "Works on the photo open in Develop." : "Works on the \(state.selection.count) selected photos, each with its own AI masks.")
                .font(.footnote).foregroundStyle(B.dim)
            BSlider(label: "Smooth skin", value: $skin, range: 0...100, format: "%.0f", reset: 40)
            BSlider(label: "Brighten eyes", value: $eyes, range: 0...100, format: "%.0f", reset: 30)
            BSlider(label: "Whiten teeth", value: $teeth, range: 0...100, format: "%.0f", reset: 30)
            Button { state.portraitRetouch(state.selection.isEmpty ? (state.activeID.map { [$0] } ?? []) : Array(state.selection), skin: skin, eyes: eyes, teeth: teeth) } label: {
                Label("Retouch", systemImage: "face.smiling")
            }.buttonStyle(BPill(prominent: true)).disabled(state.activeID == nil && state.selection.isEmpty)
        }
    }

    var people: some View {
        BCard(title: "People") {
            let lib = state.library
            let list: [(PersonName, Int)] = (lib?.people ?? []).compactMap { p in
                let n = lib?.photos.filter { $0.faces?.contains { $0.person == p.id } == true }.count ?? 0
                return n > 0 ? (p, n) : nil
            }.sorted { $0.1 > $1.1 }
            Text("Finds the same faces across all photos on this iPhone, so you can show every photo of the bride, a guest or the family.")
                .font(.footnote).foregroundStyle(B.dim)
            Button { state.findPeopleInLibrary() } label: { Label(state.findingPeople ? "Looking…" : "Find people", systemImage: "person.2.crop.square.stack") }
                .buttonStyle(BPill()).disabled(state.findingPeople)
            ForEach(list, id: \.0.id) { p, n in
                HStack {
                    Image(systemName: "person.crop.circle")
                    Text(p.name.isEmpty ? "Unnamed person" : p.name)
                    Spacer()
                    Text("\(n)").foregroundStyle(B.dim).monospacedDigit()
                    Button { newName = p.name; renaming = p } label: { Image(systemName: "pencil") }.buttonStyle(.plain)
                }
                .font(.subheadline)
                .contentShape(Rectangle())
                .onTapGesture { state.filter = LibraryFilter(); state.filter.source = "person:" + p.id; tabRaw = BTab.library.rawValue }
            }
        }
    }

    var proofing: some View {
        BCard(title: "Client gallery") {
            Text("Makes one web page with the chosen photos. Send it on WhatsApp or email; the client hearts favourites on any phone and sends back a code.")
                .font(.footnote).foregroundStyle(B.dim)
            TextField("Title", text: $galleryTitle).textFieldStyle(.roundedBorder)
            TextField("By", text: $galleryBy).textFieldStyle(.roundedBorder)
            let ids = galleryIDs
            if galleryTotal > 0 && galleryBusy < galleryTotal {
                ProgressView(value: Double(galleryBusy), total: Double(galleryTotal)) { Text("Preparing \(galleryBusy) of \(galleryTotal)").font(.caption) }
            } else {
                Button { makeGallery(ids) } label: { Label("Make gallery (\(ids.count) photos)", systemImage: "heart.text.square") }
                    .buttonStyle(BPill(prominent: true)).disabled(ids.isEmpty)
            }
            if let f = galleryFile {
                ShareLink(item: f) { Label("Send \(f.lastPathComponent)", systemImage: "square.and.arrow.up") }.buttonStyle(BPill())
            }
            Divider().overlay(Color.white.opacity(0.2))
            Text("Client's code").font(.subheadline)
            TextField("[BILDFANG-PICKS|…]", text: $picksText, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...4)
            Button("Mark their picks") {
                guard let lib = state.library else { return }
                let r = Proofing.apply(lib, text: picksText)
                state.flash(r.isEmpty ? "No gallery code found" : r.map { "\($0.who): \($0.found) picks" }.joined(separator: " · "))
                if let c = r.first?.collection { state.filter = LibraryFilter(); state.filter.source = c.uuidString; tabRaw = BTab.library.rawValue }
                picksText = ""
            }.buttonStyle(BPill()).disabled(picksText.isEmpty)
        }
        .font(.subheadline)
    }

    var galleryIDs: [UUID] {
        if !state.selection.isEmpty { return state.visible.map(\.id).filter { state.selection.contains($0) } }
        let picks = state.photos.filter { $0.flag == 1 }.map(\.id)
        return picks.isEmpty ? state.visible.map(\.id) : picks
    }

    func makeGallery(_ ids: [UUID]) {
        guard let lib = state.library else { return }
        guard let tpl = Proofing.template() else { state.flash("The gallery page is missing from the app"); return }
        let jobs: [(Photo, URL)] = ids.compactMap { id in lib.photo(id).map { ($0, lib.url(for: $0)) } }
        let g = Proofing.remember(lib, title: galleryTitle, ids: jobs.map(\.0.id))
        let maskDir = lib.masksDir, title = galleryTitle, by = galleryBy, folder = BExportTab.folder
        var o = Engine.ExportOptions(); o.format = .jpeg; o.quality = 78; o.resize = true; o.longEdge = 1600
        galleryTotal = jobs.count; galleryBusy = 0; galleryFile = nil
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory.appendingPathComponent("gallery-" + UUID().uuidString)
            try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            var srcs: [String] = []
            for (i, (p, src)) in jobs.enumerated() {
                let out = tmp.appendingPathComponent(String(format: "%03d.jpg", i + 1))
                try? Engine.shared.export(p, sourceURL: src, maskDir: maskDir, to: out, options: o)
                srcs.append((try? Data(contentsOf: out)).map { "data:image/jpeg;base64," + $0.base64EncodedString() } ?? "")
                let d = i + 1
                await MainActor.run { galleryBusy = d }
            }
            try? fm.removeItem(at: tmp)
            var safe = String(title.map { "/\\:".contains($0) ? "_" : $0 }).trimmingCharacters(in: .whitespaces)
            if safe.isEmpty { safe = "Client gallery" }
            var result = folder.appendingPathComponent(safe + ".html"); var k = 2
            while fm.fileExists(atPath: result.path) { result = folder.appendingPathComponent("\(safe) \(k).html"); k += 1 }
            let ok = Proofing.page(template: tpl, id: g.id.uuidString, title: title, by: by, srcs: srcs).map { (try? $0.write(to: result, atomically: true, encoding: .utf8)) != nil } ?? false
            let file = result
            await MainActor.run {
                galleryBusy = galleryTotal
                if ok { galleryFile = file; state.flash("Client gallery ready") } else { state.flash("Could not write the gallery page") }
            }
        }
    }
}
