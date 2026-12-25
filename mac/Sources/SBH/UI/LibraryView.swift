import SwiftUI
import AppKit

struct LibraryView: View {
    @EnvironmentObject var state: AppState
    let hideLeft: Bool
    let hideRight: Bool

    var body: some View {
        AdaptiveColumns(hideLeft: hideLeft, hideRight: hideRight,
                        leftWidth: 230, rightWidth: 290, leftBreak: 960, rightBreak: 1180,
                        left: { LibrarySidebar() },
                        center: {
                            if state.surveyIDs != nil { SurveyView() }
                            else { VStack(spacing: 0) { FilterBar(); PhotoGrid() } }
                        },
                        right: { LibraryRight() })
    }
}

// MARK: - Left: sources, collections, keywords

struct LibrarySidebar: View {
    @EnvironmentObject var state: AppState
    @State private var newCollection = ""
    @State private var adding = false
    @State private var showAllPeople = false

    var body: some View {
        let n = state.counts
        ScrollView {
            VStack(spacing: 0) {
                LibrariesPanel()
                Panel("Lightroom", startOpen: Edition.isCull) {
                    SmallButton("Import to Lightroom Classic", prominent: true) { state.sendToLightroom(classic: true) }
                    SmallButton("Import to Lightroom") { state.sendToLightroom(classic: false) }
                    Toggle("Move them into a “Selected” folder first", isOn: Binding(
                        get: { UserDefaults.standard.object(forKey: "lr.moveSelected") as? Bool ?? true },
                        set: { UserDefaults.standard.set($0, forKey: "lr.moveSelected"); state.objectWillChange.send() }))
                        .font(.system(size: 10.5)).toggleStyle(.checkbox)
                    Text("Selected photos (or all picks) are moved (cut, not copied) into a “Selected” folder where they are, then go into Lightroom in one click: original quality, with flags and stars.")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                Panel("Catalog") {
                    source("All Photographs", "photo.on.rectangle", "all", n.all)
                    source("Picks", "flag", "picks", n.picks)
                    source("Edited", "slider.horizontal.3", "edited", n.edited)
                    source("Previous Import", "clock.arrow.circlepath", "last", state.library?.lastImport.count ?? 0)
                    source("RAW Files", "camera", "raw", n.raw)
                    source("Virtual Copies", "square.on.square", "vc", n.vc)
                }
                Panel("People") {
                    if let lib = state.library {
                        let all = lib.people.map { p in (p, lib.photos.filter { $0.faces?.contains { $0.person == p.id } == true }.count) }
                            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
                        // people seen in one photo only are usually guests in the background: listed only when asked
                        let people = showAllPeople ? all : all.filter { $0.1 >= 2 || !$0.0.name.hasPrefix("Person ") }
                        if !all.isEmpty {
                            Text("Each face is a person Bildfang found. Right-click to name, merge or fix.")
                                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(people.prefix(60), id: \.0.id) { item in
                            let person = item.0
                            source(person.name, "person.crop.circle", "person:" + person.id, item.1, face: person.id)
                                .contextMenu {
                                    Button("Rename…") { renamePerson(person) }
                                    Menu("Same person as…") {
                                        ForEach(people.filter { $0.0.id != person.id }.prefix(30), id: \.0.id) { o in
                                            Button(o.0.name) {
                                                FaceGroups.merge(lib, from: person.id, into: o.0.id)
                                                if state.filter.source == "person:" + person.id { state.filter.source = "person:" + o.0.id }
                                                lib.scheduleSave()
                                            }
                                        }
                                    }
                                    Button("Not this person in the selected photos") {
                                        for id in state.selection { FaceGroups.remove(lib, photo: id, person: person.id) }
                                        lib.scheduleSave()
                                    }
                                    Button("Make a Collection of these photos") {
                                        lib.collections.append(PhotoCollection(name: person.name, photoIDs: FaceGroups.photos(of: person.id, in: lib).map(\.id)))
                                        lib.scheduleSave()
                                    }
                                }
                        }
                        if all.count > people.count || showAllPeople {
                            Button(showAllPeople ? "Show main people only" : "Show \(all.count - people.count) more (seen once)") { showAllPeople.toggle() }
                                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.accent)
                        }
                        let unscanned = lib.photos.filter { $0.faces == nil }.count
                        SmallButton(unscanned > 0 ? "Find People (\(unscanned) new photos)" : "Find People") { state.findPeopleInLibrary() }
                            .help("On-device AI groups the faces in your photos into people. Right-click a person to name them.")
                    }
                }
                Panel("Collections") {
                    if let lib = state.library {
                        ForEach(lib.collections) { c in
                            source(c.name, "rectangle.stack", c.id.uuidString, c.photoIDs.count)
                                .contextMenu {
                                    Button("Add Selected Photos") { addSelected(to: c.id) }
                                    Button("Remove Selected Photos") { lib.collections.indices.forEach { i in if lib.collections[i].id == c.id { lib.collections[i].photoIDs.removeAll { state.selection.contains($0) } } }; lib.scheduleSave() }
                                    Divider()
                                    Button("Delete Collection") {
                                        lib.collections.removeAll { $0.id == c.id }
                                        if state.filter.source == c.id.uuidString { state.filter.source = "all" }
                                        lib.scheduleSave()
                                    }
                                }
                                .dropDestination(for: String.self) { _, _ in addSelected(to: c.id); return true }
                        }
                        if adding {
                            TextField("Collection name", text: $newCollection)
                                .textFieldStyle(.roundedBorder).font(.system(size: 11))
                                .onSubmit {
                                    let n = newCollection.trimmingCharacters(in: .whitespaces)
                                    if !n.isEmpty {
                                        lib.collections.append(PhotoCollection(name: n, photoIDs: Array(state.selection)))
                                        lib.scheduleSave()
                                    }
                                    newCollection = ""; adding = false
                                }
                        }
                        SmallButton("+ New Collection (with selected)") { adding = true }
                        SmallButton("Client Gallery (with selected)…") { state.showProofing = true }
                            .help("A page your client opens on any phone to heart the photos they want – no internet or account needed.")
                        SmallButton("Import Client Picks…") { state.showImportPicks = true }
                    }
                }
                Panel("Albums") {
                    ForEach(state.albums) { a in
                        HStack {
                            Text(a.name).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Text("\(a.spreads.count) spreads").font(.system(size: 11)).foregroundStyle(Theme.dim)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { state.album = a }
                        .contextMenu {
                            Button("Open") { state.album = a }
                            Button("Delete Album…") {
                                let al = NSAlert(); al.messageText = "Delete the album “\(a.name)”?"; al.informativeText = "Your photos stay in the library."
                                al.addButton(withTitle: "Delete"); al.addButton(withTitle: "Cancel")
                                if al.runModal() == .alertFirstButtonReturn, let lib = state.library { Album.delete(lib, a); state.refreshAlbums() }
                            }
                        }
                    }
                    SmallButton("+ New Album (with selected)") { state.newAlbum() }
                        .help("Lays the selected photos out on album spreads automatically. Swap photos, try other layouts, export for print.")
                }
                .onAppear { state.refreshAlbums() }
                Panel("Keywords") {
                    let counts = n.keywords
                    let words = counts.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                    if words.isEmpty { Text("No keywords yet. Add them in the Keywording panel.").font(.system(size: 11)).foregroundStyle(Theme.dim) }
                    ForEach(words, id: \.self) { w in
                        let k = (key: w, value: counts[w] ?? 0)
                        HStack {
                            Image(systemName: state.filter.keyword == k.key ? "tag.fill" : "tag").font(.system(size: 10))
                            Text(k.key).font(.system(size: 11.5))
                            Spacer()
                            Text("\(k.value)").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                        }
                        .contentShape(Rectangle())
                        .foregroundStyle(state.filter.keyword == k.key ? Theme.accent : Theme.text)
                        .onTapGesture { state.filter.keyword = state.filter.keyword == k.key ? "" : k.key }
                    }
                }
                if let lib = state.library {
                    Panel("Library Folder", startOpen: false) {
                        Text(lib.root.path).font(.system(size: 10)).foregroundStyle(Theme.dim).textSelection(.enabled)
                        SmallButton("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.root]) }
                        SmallButton("Change Location…") { state.needsLibraryChoice = true }
                    }
                }
            }
        }
        .glassPanel(edge: .trailing)
    }

    func renamePerson(_ person: PersonName) {
        let a = NSAlert()
        a.messageText = "Name this person"
        a.informativeText = "For example Bride, Groom or Ali."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); f.stringValue = person.name
        a.accessoryView = f
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn, let lib = state.library else { return }
        let n = f.stringValue.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = lib.people.firstIndex(where: { $0.id == person.id }) else { return }
        lib.people[i].name = n
        lib.scheduleSave()
    }

    func source(_ title: String, _ icon: String, _ key: String, _ count: Int, face: String? = nil) -> some View {
        let on = state.filter.source == key
        return HStack(spacing: 7) {
            if let face { PersonFace(personID: face) }
            else { Image(systemName: icon).font(.system(size: 11)).frame(width: 16) }
            Text(title).font(.system(size: 12)).lineLimit(1)
            Spacer()
            Text("\(count)").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Theme.dim)
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Theme.accent.opacity(0.22) : .clear))
        .foregroundStyle(on ? Theme.strong : Theme.text)
        .contentShape(Rectangle())
        .onTapGesture { state.filter.source = key }
    }

    func addSelected(to id: UUID) {
        guard let lib = state.library, let i = lib.collections.firstIndex(where: { $0.id == id }) else { return }
        let ids = state.targets
        lib.collections[i].photoIDs = Array(Set(lib.collections[i].photoIDs).union(ids))
        lib.scheduleSave()
        state.flash("Added \(ids.count) to “\(lib.collections[i].name)”")
    }
}

// MARK: - Filter bar

struct FilterBar: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        // Three layouts, widest first: SwiftUI picks the first one that fits, so nothing is ever cut off.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                search(width: 220); rating; flagPicker.frame(width: 120); labelDots
                Spacer(minLength: 8)
                surveyButton
                sortPicker.frame(width: 170)
                Image(systemName: "square.grid.3x3").foregroundStyle(Theme.dim); sizeSlider.frame(width: 90)
            }
            HStack(spacing: 10) {
                search(width: 150); rating; labelDots
                Spacer(minLength: 6)
                surveyButton
                filtersMenu
                sizeSlider.frame(width: 70)
            }
            HStack(spacing: 8) {
                search(width: nil)
                surveyButton
                filtersMenu
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Theme.panelHeader).background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    var surveyButton: some View {
        Button { state.startSurvey() } label: {
            Label(state.selection.count > 1 ? "Survey (\(state.selection.count))" : "Survey", systemImage: "rectangle.grid.2x2")
                .labelStyle(.titleAndIcon).fixedSize()
        }
        .controlSize(.small)
        .help("Compare the selected photos side by side (N)")
    }

    func search(width: CGFloat?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
            TextField("Search name, camera, lens, keyword", text: $state.filter.text).textFieldStyle(.plain)
                .frame(width: width).frame(minWidth: width == nil ? 80 : nil)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(Theme.well))
        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.7))
    }
    var rating: some View {
        HStack(spacing: 4) {
            Text("Rating ≥").font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize()
            StarsView(rating: state.filter.minRating, size: 11) { state.filter.minRating = $0 }
        }
    }
    var flagPicker: some View {
        Picker("", selection: $state.filter.flag) {
            Text("All flags").tag(0); Text("Picks").tag(1); Text("Unflagged").tag(2); Text("Hide rejected").tag(3); Text("Rejected").tag(4)
        }.labelsHidden().controlSize(.small)
    }
    var labelDots: some View {
        HStack(spacing: 4) {
            ForEach(Theme.labels.indices, id: \.self) { i in
                let l = Theme.labels[i]
                Circle().fill(l.1).frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Theme.strong, lineWidth: state.filter.label == l.0 ? 2 : 0))
                    .onTapGesture { state.filter.label = state.filter.label == l.0 ? "" : l.0 }
            }
        }
    }
    var sortPicker: some View {
        Picker("Sort", selection: $state.sort) {
            ForEach(SortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.controlSize(.small)
            .onChange(of: state.sort) { _, v in UserDefaults.standard.set(v.rawValue, forKey: "sort") }
    }
    var sizeSlider: some View {
        Slider(value: $state.gridSize, in: 110...380).controlSize(.small)
            .onChange(of: state.gridSize) { _, v in UserDefaults.standard.set(v, forKey: "gridSize") }
    }
    /// Everything in one menu, for narrow windows.
    var filtersMenu: some View {
        Menu {
            Picker("Rating", selection: $state.filter.minRating) {
                Text("Any rating").tag(0)
                ForEach(1...5, id: \.self) { n in Text(String(repeating: "★", count: n) + " and up").tag(n) }
            }
            Picker("Flags", selection: $state.filter.flag) {
                Text("All flags").tag(0); Text("Picks").tag(1); Text("Unflagged").tag(2); Text("Hide rejected").tag(3); Text("Rejected").tag(4)
            }
            Picker("Colour label", selection: $state.filter.label) {
                Text("Any label").tag("")
                ForEach(Theme.labels.indices, id: \.self) { i in Text(Theme.labels[i].0.capitalized).tag(Theme.labels[i].0) }
            }
            Picker("Sort", selection: $state.sort) {
                ForEach(SortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
        }
        .menuStyle(.borderlessButton).fixedSize()
    }
}

// MARK: - Grid

struct PhotoGrid: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let list = state.visible
        GeometryReader { geo in
            let cell = min(state.gridSize, max(90, geo.size.width - 24))
            let cols = max(1, Int((geo.size.width - 16) / (cell + 8)))
            ScrollViewReader { proxy in
                ScrollView {
                    if list.isEmpty {
                        EmptyLibrary().frame(width: geo.size.width, height: geo.size.height)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 8), count: cols), spacing: 8) {
                        ForEach(list.indices, id: \.self) { i in
                            let p = list[i]
                            GridCell(photo: p, index: i + 1, size: cell, list: list)
                                .id(p.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: state.activeID) { _, id in if let id { withAnimation { proxy.scrollTo(id) } } }
            }
            .onAppear { state.gridColumns = cols }
            .onChange(of: cols) { _, c in state.gridColumns = c }
        }
        .background(Theme.bg)
    }
}

struct EmptyLibrary: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.badge.plus").font(.system(size: 48)).foregroundStyle(Theme.dim)
            Text(state.photos.isEmpty ? "Your library is empty" : "No photos match the filter").font(.title3)
            Text(state.photos.isEmpty ? "Drag photos or folders here, or click Import (⇧⌘I).\nJPEG, HEIC, TIFF, PNG and RAW files from most cameras are supported." : "Change the filter or choose All Photographs.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.dim).font(.callout)
            if state.photos.isEmpty { Button("Import Photos…") { state.importPanel() }.buttonStyle(.borderedProminent) }
            else { Button("Clear Filter") { state.filter = LibraryFilter() } }
        }
    }
}

struct GridCell: View {
    @EnvironmentObject var state: AppState
    let photo: Photo
    let index: Int
    let size: Double
    let list: [Photo]

    var body: some View {
        let selected = state.selection.contains(photo.id)
        let active = state.activeID == photo.id
        VStack(spacing: 0) {
            HStack {
                Text("\(index)").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.faint.opacity(0.5))
                Spacer()
                if photo.virtualCopy != nil { Image(systemName: "square.on.square").font(.system(size: 9)).foregroundStyle(Theme.dim) }
                if photo.isRaw { Text("RAW").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim) }
                FlagView(flag: photo.flag).font(.system(size: 10))
            }.frame(height: 18).padding(.horizontal, 6)
            if let lib = state.library {
                ThumbView(photo: photo, url: lib.url(for: photo), maskDir: lib.masksDir, size: size > 260 ? 640 : 400)
                    .frame(width: size - 16, height: size - 52)
                    .opacity(photo.flag == -1 ? 0.35 : 1)
            }
            HStack(spacing: 4) {
                StarsView(rating: photo.rating, size: 8.5) { r in state.selection = [photo.id]; state.activeID = photo.id; state.setRating(r) }
                Spacer(minLength: 2)
                if let c = photo.cull, size >= 150 { CullBadges(cull: c) }
                if photo.edited { Image(systemName: "slider.horizontal.3").font(.system(size: 9)).foregroundStyle(Theme.dim).help("Edited") }
                if let c = Theme.label(photo.label) { Circle().fill(c).frame(width: 8, height: 8) }
            }.frame(height: 18).padding(.horizontal, 6)
        }
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Theme.cardSelected : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(active ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.line), lineWidth: active ? 2 : 0.7))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.setActive(photo.id); state.setModule(.develop) }
        .onTapGesture { click() }
        .draggable(photo.id.uuidString) {
            if let lib = state.library { ThumbView(photo: photo, url: lib.url(for: photo), maskDir: lib.masksDir, size: 200).frame(width: 90, height: 90) }
        }
        .contextMenu {
            Menu("Rating") { ForEach(0...5, id: \.self) { r in Button(r == 0 ? "None" : String(repeating: "★", count: r)) { ensureSelected(); state.setRating(r) } } }
            Menu("Flag") {
                Button("Pick") { ensureSelected(); state.setFlag(1) }
                Button("Reject") { ensureSelected(); state.setFlag(-1) }
                Button("Unflag") { ensureSelected(); state.setFlag(0) }
            }
            Menu("Colour Label") {
                ForEach(Theme.labels.indices, id: \.self) { i in let l = Theme.labels[i]; Button(l.0.capitalized) { ensureSelected(); state.setLabel(l.0) } }
            }
            if let lib = state.library, !lib.collections.isEmpty {
                Menu("Add to Collection") {
                    ForEach(lib.collections) { c in
                        Button(c.name) {
                            ensureSelected()
                            if let i = lib.collections.firstIndex(where: { $0.id == c.id }) {
                                lib.collections[i].photoIDs = Array(Set(lib.collections[i].photoIDs).union(state.targets)); lib.scheduleSave()
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Edit in Develop") { state.setActive(photo.id); state.setModule(.develop) }
            Button("Compare in Survey") { ensureSelected(); state.startSurvey() }
            Button("Auto Tone") { ensureSelected(); state.autoTone() }
            Button("Night Mode (noise reduction)") { ensureSelected(); state.nightMode() }
            Button("Portrait Retouch…") { ensureSelected(); state.showRetouch = true }
            Button("Multi-Camera Sync…") { state.showCameraSync = true }
            Button("Client Gallery…") { ensureSelected(); state.showProofing = true }
            Button("Make Album…") { ensureSelected(); state.newAlbum() }
            Button("AI Cull Selected…") { ensureSelected(); UserDefaults.standard.set("selected", forKey: "cull.scope"); state.showCull = true }
            if photo.cull != nil { Button("Clear AI Cull Results") { ensureSelected(); state.clearCull(state.targets) } }
            Button("Reset Settings") { ensureSelected(); state.resetSettings() }
            Button("Create Virtual Copy") { state.setActive(photo.id); state.virtualCopy() }
            Button("Show in Finder") { if let lib = state.library { NSWorkspace.shared.activateFileViewerSelecting([lib.url(for: photo)]) } }
            Divider()
            Button("Export…") { ensureSelected(); state.showExport = true }
            Button("Remove…") { ensureSelected(); state.removeSelected() }
        }
    }

    func ensureSelected() {
        if !state.selection.contains(photo.id) { state.selection = [photo.id]; state.activeID = photo.id }
    }

    func click() {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if state.selection.contains(photo.id) { state.selection.remove(photo.id) } else { state.selection.insert(photo.id) }
            state.setActive(photo.id, keepSelection: true)
        } else if mods.contains(.shift), let a = list.firstIndex(where: { $0.id == state.activeID }), let b = list.firstIndex(where: { $0.id == photo.id }) {
            state.selection.formUnion(list[min(a, b)...max(a, b)].map(\.id))
            state.setActive(photo.id, keepSelection: true)
        } else {
            state.setActive(photo.id)
        }
    }
}

// MARK: - Right: histogram, quick develop, keywords, metadata

struct LibraryRight: View {
    @EnvironmentObject var state: AppState
    @State private var keywordText = ""
    @State private var caption = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let p = state.active, let lib = state.library {
                    ThumbView(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 400)
                        .frame(height: 170).padding(10).background(Theme.well)
                }
                Panel("Quick Develop") {
                    Text(state.targets.count > 1 ? "Applies to \(state.targets.count) selected photos" : "Applies to the selected photo")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                    PresetMenu { dict, name in state.applyPreset(dict, name: name, look: true) }
                    quick("Exposure", { $0.exposure += 1.0 / 3 }, { $0.exposure -= 1.0 / 3 }, big: ({ $0.exposure += 1 }, { $0.exposure -= 1 }))
                    quick("Contrast", { $0.contrast += 10 }, { $0.contrast -= 10 })
                    quick("Highlights", { $0.highlights += 10 }, { $0.highlights -= 10 })
                    quick("Shadows", { $0.shadows += 10 }, { $0.shadows -= 10 })
                    quick("Whites", { $0.whites += 10 }, { $0.whites -= 10 })
                    quick("Blacks", { $0.blacks += 10 }, { $0.blacks -= 10 })
                    quick("Clarity", { $0.clarity += 10 }, { $0.clarity -= 10 })
                    quick("Vibrance", { $0.vibrance += 10 }, { $0.vibrance -= 10 })
                    quick("Temperature", { $0.temp += 5 }, { $0.temp -= 5 })
                    HStack {
                        SmallButton("Auto Tone") { state.autoTone() }
                        SmallButton("B&W") { state.apply(to: state.targets, label: "Black & White") { $0.bw.toggle() } }
                        SmallButton("Reset") { state.resetSettings() }
                    }
                    HStack {
                        SmallButton("Copy…") { state.groupDialog = .copy }
                        SmallButton("Paste") { state.pasteSettings() }
                        SmallButton("Previous") { state.applyPrevious() }
                    }
                }
                Panel("Keywording") {
                    if let p = state.active {
                        FlowTags(tags: p.keywords) { state.removeKeyword($0) }
                    }
                    TextField("Add keywords, separated by commas", text: $keywordText)
                        .textFieldStyle(.roundedBorder).font(.system(size: 11))
                        .onSubmit {
                            let w = keywordText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                            if !w.isEmpty { state.addKeywords(w) }
                            keywordText = ""
                        }
                }
                Panel("Metadata") {
                    if let p = state.active {
                        HStack { StarsView(rating: p.rating, size: 12) { state.setRating($0) }; Spacer(); FlagView(flag: p.flag) }
                        meta("File", p.name)
                        if let v = p.virtualCopy { meta("Copy", v) }
                        meta("Size", "\(p.width) × \(p.height) · \(ByteCountFormatter.string(fromByteCount: Int64(p.fileSize), countStyle: .file))")
                        meta("Captured", p.captured.formatted(date: .abbreviated, time: .shortened))
                        if !p.exif.camera.isEmpty { meta("Camera", p.exif.camera) }
                        if !p.exif.lens.isEmpty { meta("Lens", p.exif.lens) }
                        if !p.exif.summary.isEmpty { meta("Exposure", p.exif.summary) }
                        SectionLabel("Caption")
                        TextField("Caption", text: $caption, axis: .vertical)
                            .textFieldStyle(.roundedBorder).font(.system(size: 11)).lineLimit(2...5)
                            .onSubmit { saveCaption() }
                            .onChange(of: state.activeID) { _, _ in caption = state.active?.caption ?? "" }
                            .onAppear { caption = p.caption }
                        SmallButton("Save Caption") { saveCaption() }
                    } else {
                        Text("No photo selected").font(.system(size: 11)).foregroundStyle(Theme.dim)
                    }
                }
            }
        }
        .glassPanel(edge: .leading)
    }

    func saveCaption() {
        guard let lib = state.library else { return }
        let c = caption
        for id in state.targets { lib.update(id) { $0.caption = c } }
        state.flash("Caption saved")
    }

    func meta(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.system(size: 10.5)).foregroundStyle(Theme.dim).frame(width: 64, alignment: .leading)
            Text(v).font(.system(size: 11)).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    func quick(_ name: String, _ up: @escaping (inout DevelopSettings) -> Void, _ down: @escaping (inout DevelopSettings) -> Void,
               big: ((inout DevelopSettings) -> Void, (inout DevelopSettings) -> Void)? = nil) -> some View {
        HStack(spacing: 3) {
            Text(name).font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
            if let big { qb("◀◀") { state.apply(to: state.targets, label: "Quick \(name)", big.1) } }
            qb("◀") { state.apply(to: state.targets, label: "Quick \(name)", down) }
            qb("▶") { state.apply(to: state.targets, label: "Quick \(name)", up) }
            if let big { qb("▶▶") { state.apply(to: state.targets, label: "Quick \(name)", big.0) } }
        }
    }
    func qb(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).font(.system(size: 8)).frame(width: 24, height: 17).background(RoundedRectangle(cornerRadius: 4).fill(Theme.fillStrong)) }
            .buttonStyle(.plain)
    }
}

struct FlowTags: View {
    let tags: [String]
    let remove: (String) -> Void
    var body: some View {
        if tags.isEmpty {
            Text("No keywords").font(.system(size: 11)).foregroundStyle(Theme.dim)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 4)], alignment: .leading, spacing: 4) {
                ForEach(tags, id: \.self) { t in
                    HStack(spacing: 3) {
                        Text(t).font(.system(size: 10.5)).lineLimit(1)
                        Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).onTapGesture { remove(t) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accent.opacity(0.25)))
                }
            }
        }
    }
}

/// Menu of built-in and user presets.
struct PresetMenu: View {
    @EnvironmentObject var state: AppState
    let apply: ([String: Any], String) -> Void
    var body: some View {
        Menu {
            let tops = Presets.sortTops(Presets.sortedUnique(Presets.builtin.map { Presets.split($0.folder).top }))
            ForEach(tops, id: \.self) { top in
                Menu(top) {
                    let subs = Presets.sortedUnique(Presets.builtin.filter { Presets.split($0.folder).top == top }.map(\.folder))
                    ForEach(subs, id: \.self) { f in
                        Menu(Presets.split(f).sub ?? f) {
                            ForEach(Presets.builtin.filter { $0.folder == f }) { p in Button(p.name) { apply(p.dict, p.name) } }
                        }
                    }
                }
            }
            if let lib = state.library, !lib.presets.isEmpty {
                Divider()
                let uf = Array(Set(lib.presets.map(\.folder))).sorted()
                ForEach(uf, id: \.self) { f in
                    Menu(f) { ForEach(lib.presets.filter { $0.folder == f }) { p in Button(p.name) { apply(p.dict, p.name) } } }
                }
            }
            Divider()
            Button("Install Presets…") { state.importPresetsPanel() }
        } label: { Label("Apply Preset", systemImage: "wand.and.stars") }
        .controlSize(.small)
    }
}

// MARK: - Filmstrip

struct Filmstrip: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let list = state.visible
        VStack(spacing: 0) {
            HStack {
                Text("\(list.count) of \(state.photos.count) photos" + (state.selection.count > 1 ? " · \(state.selection.count) selected" : ""))
                Spacer()
                if let p = state.active { Text(p.name + (p.virtualCopy.map { " (\($0))" } ?? "")) }
            }
            .font(.system(size: 10.5)).foregroundStyle(Theme.dim)
            .padding(.horizontal, 10).frame(height: 20)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 4) {
                        ForEach(list) { p in
                            let sel = state.selection.contains(p.id), act = state.activeID == p.id
                            ZStack(alignment: .bottomTrailing) {
                                if let lib = state.library {
                                    ThumbView(photo: p, url: lib.url(for: p), maskDir: lib.masksDir, size: 240)
                                        .frame(width: 92, height: 70)
                                        .opacity(p.flag == -1 ? 0.35 : 1)
                                }
                                if p.rating > 0 { Text(String(repeating: "★", count: p.rating)).font(.system(size: 7)).foregroundStyle(Theme.gold).padding(2) }
                            }
                            .frame(width: 100, height: 76)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(sel ? Theme.cardSelected : Theme.card))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(act ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), lineWidth: 2))
                            .id(p.id)
                            .onTapGesture {
                                let m = NSEvent.modifierFlags
                                if m.contains(.command) {
                                    if sel { state.selection.remove(p.id) } else { state.selection.insert(p.id) }
                                    state.setActive(p.id, keepSelection: true)
                                } else { state.setActive(p.id) }
                            }
                        }
                    }.padding(.horizontal, 6)
                }
                .onChange(of: state.activeID) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
            }
            .frame(height: 84)
        }
        .glassPanel()
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

/// A small round picture of a person's clearest face, so "Person 3" can be recognised at a glance.
struct PersonFace: View {
    let personID: String
    @EnvironmentObject var state: AppState
    @State private var image: NSImage?
    static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 300; return c }()

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { Image(systemName: "person.crop.circle").font(.system(size: 14)).foregroundStyle(Theme.dim) }
        }
        .frame(width: 22, height: 22)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.6))
        .task(id: personID) { await load() }
    }

    private func load() async {
        if let c = PersonFace.cache.object(forKey: personID as NSString) { image = c; return }
        guard let lib = state.library else { return }
        var best: (url: URL, raw: Bool, face: FaceRef)?
        for p in lib.photos {
            for f in p.faces ?? [] where f.person == personID && f.w > (best?.face.w ?? 0) { best = (lib.url(for: p), p.isRaw, f) }
        }
        guard let pick = best else { return }
        let made: NSImage? = await Task.detached(priority: .utility) {
            let e = Engine.shared
            guard let src = e.source(url: pick.url, isRaw: pick.raw, maxPixels: 1024, settings: DevelopSettings()) else { return nil }
            let x = src.extent, f = pick.face, pad = 0.3
            // face boxes are 0…1 with a top-left origin; Core Image counts from the bottom
            var r = CGRect(x: x.minX + (f.x - f.w * pad) * x.width, y: x.minY + (1 - f.y - f.h * (1 + pad)) * x.height,
                           width: f.w * (1 + 2 * pad) * x.width, height: f.h * (1 + 2 * pad) * x.height).intersection(x)
            let side = min(r.width, r.height)
            r = CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side).integral.intersection(x)
            guard side > 4, let cg = e.background.createCGImage(src, from: r, format: .RGBA8, colorSpace: e.srgb) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: 44, height: 44))
        }.value
        if let made { PersonFace.cache.setObject(made, forKey: personID as NSString); image = made }
    }
}
