import SwiftUI
import AppKit

/// One key combination, e.g. "p", "⇧W" or "⌥⌘D".
struct Shortcut: Codable, Hashable {
    var key: String                 // lowercase letter/digit/symbol, or a name: left right up down esc return delete tab space f1…
    var cmd = false, opt = false, ctrl = false, shift = false

    init(_ key: String, cmd: Bool = false, opt: Bool = false, ctrl: Bool = false, shift: Bool = false) {
        self.key = key; self.cmd = cmd; self.opt = opt; self.ctrl = ctrl; self.shift = shift
    }

    private static let named: [UInt16: String] = [
        123: "left", 124: "right", 125: "down", 126: "up", 53: "esc", 36: "return", 76: "return",
        51: "delete", 117: "delete", 48: "tab", 49: "space",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
    ]

    /// The shortcut a key press means. Shift is kept for letters and named keys; for symbols the shifted
    /// character itself is the key (⇧/ is "?").
    init?(event e: NSEvent) {
        let f = e.modifierFlags
        if let n = Shortcut.named[e.keyCode] {
            self.init(n, cmd: f.contains(.command), opt: f.contains(.option), ctrl: f.contains(.control), shift: f.contains(.shift))
            return
        }
        guard let raw = e.charactersIgnoringModifiers, let ch = raw.first else { return nil }
        let isLetter = ch.isLetter
        let k = isLetter ? String(ch).lowercased() : String(ch)
        self.init(k, cmd: f.contains(.command), opt: f.contains(.option), ctrl: f.contains(.control), shift: isLetter && f.contains(.shift))
    }

    var display: String {
        var s = ""
        if ctrl { s += "⌃" }
        if opt { s += "⌥" }
        if shift { s += "⇧" }
        if cmd { s += "⌘" }
        switch key {
        case "left": s += "←"; case "right": s += "→"; case "up": s += "↑"; case "down": s += "↓"
        case "esc": s += "Esc"; case "return": s += "↩"; case "delete": s += "⌫"; case "tab": s += "Tab"; case "space": s += "Space"
        default: s += key.count > 1 ? key.uppercased() : key.uppercased()
        }
        return s
    }
}

/// Something a key can do.
struct KeyAction: Identifiable {
    let id: String
    let title: String
    let group: String
    let defaults: [Shortcut]
    let run: @MainActor (AppState) -> Bool        // false = not handled here, let the key through
}

@MainActor
enum KeyMap {
    static let groups = ["Navigation", "Rating & Flags", "Develop Tools", "View", "Edit", "Presets"]

    /// Built-in actions (in the order the Shortcuts window lists them) plus one per preset.
    static func actions(_ st: AppState?) -> [KeyAction] {
        var a: [KeyAction] = [
            // Navigation
            .init(id: "library", title: "Library", group: "Navigation", defaults: [Shortcut("g")]) { $0.setModule(.library); return true },
            .init(id: "develop", title: "Develop", group: "Navigation", defaults: [Shortcut("d"), Shortcut("e")]) { $0.setModule(.develop); return true },
            .init(id: "prev", title: "Previous photo", group: "Navigation", defaults: [Shortcut("left")]) { $0.step(-1); return true },
            .init(id: "next", title: "Next photo", group: "Navigation", defaults: [Shortcut("right")]) { $0.step(1); return true },
            .init(id: "up", title: "Photo above (grid)", group: "Navigation", defaults: [Shortcut("up")]) { s in
                guard s.module != .develop else { return false }
                if s.surveyIDs == nil { s.step(-s.gridColumns) }; return true
            },
            .init(id: "down", title: "Photo below (grid)", group: "Navigation", defaults: [Shortcut("down")]) { s in
                guard s.module != .develop else { return false }
                if s.surveyIDs == nil { s.step(s.gridColumns) }; return true
            },
            .init(id: "survey", title: "Survey (compare selected)", group: "Navigation", defaults: [Shortcut("n")]) { s in
                guard s.module != .develop else { return false }
                if s.surveyIDs != nil { s.endSurvey() } else { s.startSurvey() }; return true
            },
            .init(id: "groups", title: "Review similar groups", group: "Navigation", defaults: []) { $0.startGroupSurvey(); return true },
            // Rating & flags
            .init(id: "r0", title: "No stars", group: "Rating & Flags", defaults: [Shortcut("0")]) { $0.setRating(0); return true },
            .init(id: "r1", title: "1 star", group: "Rating & Flags", defaults: [Shortcut("1")]) { $0.setRating(1); return true },
            .init(id: "r2", title: "2 stars", group: "Rating & Flags", defaults: [Shortcut("2")]) { $0.setRating(2); return true },
            .init(id: "r3", title: "3 stars", group: "Rating & Flags", defaults: [Shortcut("3")]) { $0.setRating(3); return true },
            .init(id: "r4", title: "4 stars", group: "Rating & Flags", defaults: [Shortcut("4")]) { $0.setRating(4); return true },
            .init(id: "r5", title: "5 stars", group: "Rating & Flags", defaults: [Shortcut("5")]) { $0.setRating(5); return true },
            .init(id: "pick", title: "Pick", group: "Rating & Flags", defaults: [Shortcut("p")]) { $0.setFlag(1); return true },
            .init(id: "reject", title: "Reject", group: "Rating & Flags", defaults: [Shortcut("x")]) { s in
                if s.tool == .crop { s.swapCropOrientation() } else { s.setFlag(-1) }; return true
            },
            .init(id: "unflag", title: "Unflag", group: "Rating & Flags", defaults: [Shortcut("u")]) { $0.setFlag(0); return true },
            .init(id: "red", title: "Red label", group: "Rating & Flags", defaults: [Shortcut("6")]) { $0.setLabel("red"); return true },
            .init(id: "yellow", title: "Yellow label", group: "Rating & Flags", defaults: [Shortcut("7")]) { $0.setLabel("yellow"); return true },
            .init(id: "green", title: "Green label", group: "Rating & Flags", defaults: [Shortcut("8")]) { $0.setLabel("green"); return true },
            .init(id: "blue", title: "Blue label", group: "Rating & Flags", defaults: [Shortcut("9")]) { $0.setLabel("blue"); return true },
            .init(id: "purple", title: "Purple label", group: "Rating & Flags", defaults: []) { $0.setLabel("purple"); return true },
            .init(id: "cull", title: "AI Cull…", group: "Rating & Flags", defaults: []) { $0.showCull = true; return true },
            // Develop tools
            .init(id: "crop", title: "Crop & straighten", group: "Develop Tools", defaults: [Shortcut("r")]) { s in
                guard s.module == .develop else { return false }; s.tool = s.tool == .crop ? .none : .crop; return true
            },
            .init(id: "spot", title: "Spot removal", group: "Develop Tools", defaults: [Shortcut("q")]) { s in
                guard s.module == .develop else { return false }; s.tool = s.tool == .spot ? .none : .spot; return true
            },
            .init(id: "mask", title: "Masks", group: "Develop Tools", defaults: [Shortcut("m"), Shortcut("w", shift: true)]) { s in
                guard s.module == .develop else { return false }; s.tool = s.tool == .mask ? .none : .mask; return true
            },
            .init(id: "wb", title: "White balance picker", group: "Develop Tools", defaults: [Shortcut("w")]) { s in
                guard s.module == .develop else { return false }; s.tool = s.tool == .wb ? .none : .wb; return true
            },
            .init(id: "overlay", title: "Show mask overlay", group: "Develop Tools", defaults: [Shortcut("o")]) { s in
                guard s.tool == .mask else { return false }; s.showMaskOverlay.toggle(); return true
            },
            .init(id: "smaller", title: "Smaller brush / spot", group: "Develop Tools", defaults: [Shortcut("[")]) { s in
                if s.tool == .mask { s.brushSize = max(0.005, s.brushSize * 0.85) } else if s.tool == .spot { s.spotSize = max(0.004, s.spotSize * 0.85) } else { return false }
                return true
            },
            .init(id: "bigger", title: "Bigger brush / spot", group: "Develop Tools", defaults: [Shortcut("]")]) { s in
                if s.tool == .mask { s.brushSize = min(0.3, s.brushSize * 1.18) } else if s.tool == .spot { s.spotSize = min(0.2, s.spotSize * 1.18) } else { return false }
                return true
            },
            .init(id: "autotone", title: "Auto tone", group: "Develop Tools", defaults: []) { $0.autoTone(); return true },
            .init(id: "balance", title: "Balance shadows & highlights", group: "Develop Tools", defaults: []) { $0.balanceTone(); return true },
            .init(id: "reset", title: "Reset all settings", group: "Develop Tools", defaults: []) { $0.resetSettings(); return true },
            .init(id: "bw", title: "Black & white on/off", group: "Develop Tools", defaults: [Shortcut("v")]) { s in
                guard s.module == .develop else { return false }
                s.settings.bw.toggle(); s.commit(s.settings.bw ? "Black & White" : "Colour"); return true
            },
            // View
            .init(id: "before", title: "Before / after", group: "View", defaults: [Shortcut("\\")]) { s in s.before.toggle(); s.split = false; return true },
            .init(id: "split", title: "Split before / after", group: "View", defaults: [Shortcut("y")]) { s in s.split.toggle(); s.before = false; return true },
            .init(id: "zoom", title: "Zoom 100 % / fit", group: "View", defaults: [Shortcut("z"), Shortcut("space")]) { s in
                guard s.module == .develop else { return false }; s.toggleZoom(); return true
            },
            .init(id: "clipping", title: "Clipping warnings", group: "View", defaults: [Shortcut("j")]) { $0.clipping.toggle(); return true },
            .init(id: "panels", title: "Hide / show right panel", group: "View", defaults: [Shortcut("tab")]) { _ in
                NotificationCenter.default.post(name: .togglePanels, object: false); return true
            },
            .init(id: "allpanels", title: "Hide / show all panels", group: "View", defaults: [Shortcut("tab", shift: true)]) { _ in
                NotificationCenter.default.post(name: .togglePanels, object: true); return true
            },
            .init(id: "bigthumbs", title: "Bigger thumbnails", group: "View", defaults: [Shortcut("="), Shortcut("+")]) { s in
                guard s.module != .develop else { return false }; s.gridSize = min(380, s.gridSize + 30); return true
            },
            .init(id: "smallthumbs", title: "Smaller thumbnails", group: "View", defaults: [Shortcut("-")]) { s in
                guard s.module != .develop else { return false }; s.gridSize = max(110, s.gridSize - 30); return true
            },
            .init(id: "help", title: "Show shortcuts", group: "View", defaults: [Shortcut("?"), Shortcut("/")]) { $0.showHelp = true; return true },
            // Edit
            .init(id: "esc", title: "Cancel / close", group: "Edit", defaults: [Shortcut("esc")]) { s in
                if s.tool == .crop { s.cancelCrop(); return true }
                if s.tool != .none { s.tool = .none; return true }
                if s.showSlideshow { s.showSlideshow = false; return true }
                if s.module == .library && s.surveyIDs != nil { s.endSurvey(); return true }
                return false
            },
            .init(id: "apply", title: "Apply crop", group: "Edit", defaults: [Shortcut("return")]) { s in
                guard s.tool == .crop else { return false }; s.tool = .none; return true
            },
            .init(id: "delete", title: "Remove photo / delete spot or mask", group: "Edit", defaults: [Shortcut("delete")]) { s in
                if s.module == .develop && s.tool == .spot, let id = s.selectedSpot {
                    s.settings.spots.removeAll { $0.id == id }; s.selectedSpot = nil; s.commit("Delete Spot"); return true
                }
                if s.module == .develop && s.tool == .mask, let id = s.selectedMask { s.deleteMask(id); return true }
                if s.module == .develop { return false }
                if s.surveyIDs != nil { if let a = s.activeID { s.surveyRemove(a) }; return true }
                s.removeSelected(); return true
            },
            .init(id: "copy", title: "Copy settings…", group: "Edit", defaults: []) { $0.groupDialog = .copy; return true },
            .init(id: "paste", title: "Paste settings", group: "Edit", defaults: []) { $0.pasteSettings(); return true },
            .init(id: "previous", title: "Paste from previous photo", group: "Edit", defaults: []) { $0.applyPrevious(); return true },
            .init(id: "vc", title: "Create virtual copy", group: "Edit", defaults: []) { $0.virtualCopy(); return true },
            .init(id: "export", title: "Export…", group: "Edit", defaults: []) { $0.showExport = true; return true },
            .init(id: "claude", title: "Edit with Claude…", group: "Edit", defaults: []) { $0.showClaudeConnect = true; return true },
        ]
        // presets: no key by default, the photographer assigns their favourites
        for p in Presets.builtin {
            let d = p.dict, n = p.name
            a.append(.init(id: "preset:\(p.id)", title: "\(p.folder) ▸ \(p.name)", group: "Presets", defaults: []) { s in
                s.applyPreset(d, name: n, look: true); return true
            })
        }
        for p in st?.library?.presets ?? [] {
            let d = p.dict, n = p.name
            a.append(.init(id: "preset:\(p.id.uuidString)", title: "\(p.folder) ▸ \(p.name)", group: "Presets", defaults: []) { s in
                s.applyPreset(d, name: n, look: false); return true
            })
        }
        return a
    }

    // MARK: bindings (UserDefaults "keyBindings": action id → shortcuts; only changed actions are stored)

    private static var overrides: [String: [Shortcut]] = load()

    private static func load() -> [String: [Shortcut]] {
        guard let d = UserDefaults.standard.data(forKey: "keyBindings"),
              let o = try? JSONDecoder().decode([String: [Shortcut]].self, from: d) else { return [:] }
        return o
    }
    private static func save() {
        if let d = try? JSONEncoder().encode(overrides) { UserDefaults.standard.set(d, forKey: "keyBindings") }
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }

    static func shortcuts(for a: KeyAction) -> [Shortcut] { overrides[a.id] ?? a.defaults }
    static func isCustom(_ a: KeyAction) -> Bool { overrides[a.id] != nil && overrides[a.id] != a.defaults }

    static func set(_ list: [Shortcut], for a: KeyAction) { overrides[a.id] = list == a.defaults ? nil : list; save() }
    static func reset(_ a: KeyAction) { overrides[a.id] = nil; save() }
    static func resetAll() { overrides = [:]; save() }

    /// Other actions already using this shortcut.
    static func conflicts(_ s: Shortcut, except id: String, in all: [KeyAction]) -> [KeyAction] {
        all.filter { $0.id != id && shortcuts(for: $0).contains(s) }
    }

    /// Runs the action bound to this key press. Several actions may share a key (they depend on context):
    /// the first one that handles it wins.
    static func handle(_ s: Shortcut, _ st: AppState) -> Bool {
        for a in actions(st) where shortcuts(for: a).contains(s) {
            if a.run(st) { return true }
        }
        return false
    }
}

extension Notification.Name {
    static let keyBindingsChanged = Notification.Name("SBHKeyBindingsChanged")
}

extension AppState {
    /// Build-machine check (-SBHKeyTest YES): key decoding, default keys and re-binding.
    func runKeySelfTest() {
        var out = "", ok = true
        func check(_ n: String, _ c: Bool) { out += "\(c ? "PASS" : "FAIL") \(n)\n"; if !c { ok = false } }
        func ev(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
        }
        check("plain key decodes", ev("p", 35).flatMap(Shortcut.init(event:)) == Shortcut("p"))
        check("shift+letter decodes", ev("W", 13, .shift).flatMap(Shortcut.init(event:)) == Shortcut("w", shift: true))
        check("arrow decodes", ev("\u{F702}", 123).flatMap(Shortcut.init(event:)) == Shortcut("left"))
        check("option+cmd decodes", ev("d", 2, [.option, .command]).flatMap(Shortcut.init(event:)) == Shortcut("d", cmd: true, opt: true))
        if let lib = library, let p = lib.photos.first {
            setActive(p.id); selection = [p.id]
            lib.update(p.id) { $0.flag = 0 }
            _ = KeyMap.handle(Shortcut("p"), self)
            check("default P picks", lib.photo(p.id)?.flag == 1)
            let all = KeyMap.actions(self)
            if let pick = all.first(where: { $0.id == "pick" }) {
                KeyMap.set([Shortcut("p", opt: true)], for: pick)
                lib.update(p.id) { $0.flag = 0 }
                _ = KeyMap.handle(Shortcut("p"), self)
                check("old key no longer picks after re-binding", lib.photo(p.id)?.flag == 0)
                _ = KeyMap.handle(Shortcut("p", opt: true), self)
                check("new key ⌥P picks", lib.photo(p.id)?.flag == 1)
            }
            if let preset = all.first(where: { $0.id.hasPrefix("preset:") }) {
                KeyMap.set([Shortcut("f5")], for: preset)
                let before = settings
                _ = KeyMap.handle(Shortcut("f5"), self)
                check("preset on F5 changes the photo", settings != before)
            }
            check("bindings saved", UserDefaults.standard.data(forKey: "keyBindings") != nil)
            KeyMap.resetAll()
            check("reset restores P", KeyMap.actions(self).first { $0.id == "pick" }.map { KeyMap.shortcuts(for: $0) } == [Shortcut("p")])
        } else { check("library has photos", false) }
        out += ok ? "RESULT PASS\n" : "RESULT FAIL\n"
        try? out.write(toFile: NSTemporaryDirectory() + "sbh-keytest.txt", atomically: true, encoding: .utf8)
        library?.saveNow()
        exit(ok ? 0 : 1)
    }
}
