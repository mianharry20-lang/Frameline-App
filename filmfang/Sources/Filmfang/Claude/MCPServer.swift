import Foundation
import AppKit

/// `Filmfang --mcp`: the connector the Claude desktop app starts. It speaks the Model Context Protocol on
/// stdin/stdout and forwards each tool call to the running Filmfang app over the private local bridge
/// (127.0.0.1 only, secret token). Uses the person's own Claude plan: no API key.
enum MCPServer {
    static func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty, let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let id = msg["id"]
            let method = msg["method"] as? String ?? ""
            guard id != nil else { continue }
            let params = msg["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                let v = params["protocolVersion"] as? String ?? "2025-06-18"
                reply(id, ["protocolVersion": v,
                           "capabilities": ["tools": ["listChanged": false]],
                           "serverInfo": ["name": "filmfang", "title": "Filmfang", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"],
                           "instructions": instructions])
            case "ping": reply(id, [:])
            case "tools/list": reply(id, ["tools": tools])
            case "tools/call":
                reply(id, call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:]))
            default:
                send(["jsonrpc": "2.0", "id": id!, "error": ["code": -32601, "message": "Method not found: \(method)"]])
            }
        }
        exit(0)
    }

    private static func reply(_ id: Any?, _ result: [String: Any]) { send(["jsonrpc": "2.0", "id": id!, "result": result]) }
    private static func send(_ o: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: o) else { return }
        d.append(10)
        FileHandle.standardOutput.write(d)
    }
    private static func text(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }

    private static func call(_ tool: String, _ args: [String: Any]) -> [String: Any] {
        var info = liveBridge()
        if info == nil {
            let me = ProcessInfo.processInfo.processIdentifier
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.shotbyharis.filmfang")
                .contains { $0.processIdentifier != me }
            if !running {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.createsNewApplicationInstance = true
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in }
            }
            for _ in 0..<40 where info == nil { Thread.sleep(forTimeInterval: 0.5); info = liveBridge() }
        }
        guard let info else { return text("Filmfang is not running and could not be opened. Open Filmfang and try again.") }
        guard let body = try? JSONSerialization.data(withJSONObject: ["token": info.token, "tool": tool, "args": args]) else { return text("Could not encode the request.") }
        guard let data = exchange(port: info.port, body + Data([10])),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return text("Filmfang did not answer. Make sure the app is open and not showing a dialog.")
        }
        return o
    }

    private static func liveBridge() -> BridgeFile.Info? {
        guard let i = BridgeFile.read(), kill(i.pid, 0) == 0 else { return nil }
        return i
    }

    private static func exchange(port: UInt16, _ payload: Data) -> Data? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: 1800, tv_usec: 0)            // analysing a whole wedding can take a while
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { return nil }
        let sent = payload.withUnsafeBytes { write(fd, $0.baseAddress, payload.count) }
        guard sent == payload.count else { return nil }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
            if out.last == 10 { break }
        }
        return out.isEmpty ? nil : out
    }

    // MARK: what Claude sees

    static let instructions = """
    Filmfang is a video editor (DaVinci-Resolve-style pages: Media, Cull, Edit, Color, Audio, Deliver) running on this Mac.
    CLIENT PRIVACY: the footage belongs to the editor's clients (weddings, nikah, dua). Filmfang never sends you video, frames, audio,
    file names, folder paths, camera serials, dates or locations – only anonymous ids (clip-1, clip-2 … for footage; shot-1, shot-2 … for
    pieces on the timeline), technical facts (length, frame rate, portrait/landscape, log format) and the AI-cull decisions. Do not ask
    for the footage; ask the editor how a shot looks instead.
    Typical workflow: filmfang_status → list_clips → analyze_clips (AI cull: drops shaky, blurry, too dark/bright parts and camera moves,
    keeps clips where people talk – nikah, dua, speeches – whole) → review parts with get_clip, change decisions with set_part / set_keep_whole
    → build_selects (good parts → timeline) → list_timeline → grade_shots / apply_look → add_transitions → export.
    Every change appears live in Filmfang and can be undone (undo). Nothing deletes or changes the original files.
    grade_shots settings (all optional): exposure (stops −3…3), convert_log (true = turn S-Log3 / Apple Log / HLG into normal Rec.709),
    contrast 0…2 (1 = none), pivot 0…1, saturation 0…2 (1 = none), hue −180…180, temp −100…100 (+ warmer), tint −100…100 (+ magenta),
    shadows −100…100, highlights −100…100, lift/gamma/gain/offset = {"x": −1…1, "y": −1…1, "master": −1…1} (x,y = colour push on the wheel,
    master = brightness). Grades from Claude go into their own node named "Claude"; mode "replace" starts that node fresh.
    Prefer subtle, natural grades for weddings and explain the change in plain words.
    """

    static let mediaIDs: [String: Any] = ["type": "array", "items": ["type": "string"], "description": "Footage ids like \"clip-3\" (from list_clips). Leave out for all footage."]
    static let shotIDs: [String: Any] = ["type": "array", "items": ["type": "string"], "description": "Timeline ids like \"shot-2\" (from list_timeline). Leave out for every shot on the timeline."]

    static func tool(_ name: String, _ title: String, _ desc: String, _ props: [String: Any] = [:], required: [String] = [], readOnly: Bool) -> [String: Any] {
        ["name": name, "title": title, "description": desc,
         "inputSchema": ["type": "object", "properties": props, "required": required],
         "annotations": ["title": title, "readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false]]
    }

    static let tools: [[String: Any]] = [
        tool("filmfang_status", "Filmfang status", "What is open: page, number of clips, timeline length and format, exports running.", readOnly: true),
        tool("list_clips", "List footage", "Footage in the project with anonymous id, length, fps, size, portrait/landscape, colour format (log or normal) and the AI-cull summary. No names or paths (client privacy).", readOnly: true),
        tool("get_clip", "Footage details", "One clip's AI-cull parts (keep/drop, times, reasons), talking detected, keep-whole setting.", ["id": ["type": "string"]], required: ["id"], readOnly: true),
        tool("analyze_clips", "AI cull", "Runs Filmfang's on-device culling on footage: finds shaky, out-of-focus, too dark/bright parts, junk at start/end and camera moves; splits recordings into separate shots; keeps clips where people talk whole.",
             ["ids": mediaIDs, "strictness": ["type": "string", "enum": ["lenient", "normal", "strict"]],
              "shortest_shot": ["type": "number", "description": "Shortest part worth keeping, seconds (default 1)."]], readOnly: false),
        tool("set_keep_whole", "Keep clip whole", "Keep a clip whole (no cuts inside, e.g. nikah, dua, speech), allow cuts, or let Filmfang decide (auto). Re-analyses the clip.",
             ["id": ["type": "string"], "mode": ["type": "string", "enum": ["whole", "cut", "auto"]]], required: ["id", "mode"], readOnly: false),
        tool("set_part", "Keep or drop a part", "Changes the AI decision for one part of a clip (index from get_clip).",
             ["id": ["type": "string"], "index": ["type": "integer"], "keep": ["type": "boolean"]], required: ["id", "index", "keep"], readOnly: false),
        tool("build_selects", "Good parts → timeline", "Puts the kept parts of the footage on a timeline, one after another (new timeline by default).",
             ["ids": mediaIDs, "new_timeline": ["type": "boolean"]], readOnly: false),
        tool("list_timeline", "List timeline", "Shots on the active timeline: id, start and length in seconds, which clip they come from, speed, transition, grade summary.", readOnly: true),
        tool("grade_shots", "Colour grade", "Grades shots (see the server instructions for keys and ranges).",
             ["ids": shotIDs, "settings": ["type": "object"], "mode": ["type": "string", "enum": ["adjust", "replace"]]], required: ["settings"], readOnly: false),
        tool("apply_look", "Apply look", "Adds a built-in look as a node: \(Looks.all.map(\.0).joined(separator: ", ")).",
             ["name": ["type": "string"], "ids": shotIDs], required: ["name"], readOnly: false),
        tool("reset_grade", "Reset grade", "Removes all grading from shots (undoable).", ["ids": shotIDs], readOnly: false),
        tool("add_transitions", "Add transitions", "Adds a transition on cuts: at the start of the given shots, or on every cut. Kinds: \(TransitionKind.allCases.map(\.name).joined(separator: ", ")).",
             ["kind": ["type": "string"], "seconds": ["type": "number"], "ids": shotIDs], required: ["kind"], readOnly: false),
        tool("export", "Export", "Renders the active timeline into ~/Movies/Filmfang Exports. Presets: \(ExportPreset.all.map(\.name).joined(separator: " | ")).",
             ["preset": ["type": "string", "description": "Preset name or a word from it, e.g. \"Reel\", \"ProRes 422\", \"YouTube 4K\"."]], required: ["preset"], readOnly: false),
        tool("undo", "Undo", "Undoes the last change.", readOnly: false),
    ]
}
