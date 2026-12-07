import Foundation
import AppKit

/// `SBH --mcp`: the connector the Claude desktop app starts. It speaks the Model Context Protocol on
/// stdin/stdout and forwards each tool call to the running SBH app over the private local bridge.
/// Uses the Claude plan the person is already signed in with: no API key and no extra cost.
enum MCPServer {
    static func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty, let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let id = msg["id"]
            let method = msg["method"] as? String ?? ""
            guard id != nil else { continue }                     // notifications need no answer
            let params = msg["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                let v = params["protocolVersion"] as? String ?? "2025-06-18"
                reply(id, ["protocolVersion": v,
                           "capabilities": ["tools": ["listChanged": false]],
                           "serverInfo": ["name": "frameline", "title": "Frameline", "version": appVersion()],
                           "instructions": instructions])
            case "ping":
                reply(id, [:])
            case "tools/list":
                reply(id, ["tools": tools])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let args = params["arguments"] as? [String: Any] ?? [:]
                reply(id, call(name, args))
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
    private static func appVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
    }
    private static func text(_ s: String, error: Bool = true) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": error] }

    /// Forwards one tool call to the app, starting SBH first if it is not open.
    private static func call(_ tool: String, _ args: [String: Any]) -> [String: Any] {
        var info = liveBridge()
        if info == nil {
            let me = ProcessInfo.processInfo.processIdentifier
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.shotbyharis.sbh")
                .contains { $0.processIdentifier != me }
            if !running {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.createsNewApplicationInstance = true
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in }
            }
            for _ in 0..<40 where info == nil { Thread.sleep(forTimeInterval: 0.5); info = liveBridge() }
        }
        guard let info else { return text("Frameline is not running and could not be opened. Open Frameline and try again.") }
        guard let body = try? JSONSerialization.data(withJSONObject: ["token": info.token, "tool": tool, "args": args]) else {
            return text("Could not encode the request.")
        }
        guard let data = exchange(port: info.port, body + Data([10])),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return text("Frameline did not answer. Make sure the app is open and not showing a dialog.")
        }
        return o
    }

    private static func liveBridge() -> BridgeFile.Info? {
        guard let i = BridgeFile.read(), kill(i.pid, 0) == 0 else { return nil }
        return i
    }

    /// One request/one reply over a loopback TCP socket.
    private static func exchange(port: UInt16, _ payload: Data) -> Data? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: 600, tv_usec: 0)            // culling a big shoot can take a while
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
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

    // MARK: - What Claude sees

    static let instructions = """
    Frameline is a photo editor (Lightroom-style) running on this Mac. Use these tools to look at and edit the photographer's photos.
    Workflow: sbh_status → list_photos → view_photo (look at it before and after editing) → edit_photo → view_photo again to check.
    Edits are non-destructive, appear live in Frameline, are added to the photo's history ("Claude: …") and can be undone.
    Prefer subtle, natural edits unless asked otherwise, and explain in plain words what you changed.
    Settings keys and ranges for edit_photo:
    - Basic: exposure (−5…5 stops), contrast, highlights, shadows, whites, blacks, texture, clarity, dehaze, vibrance, saturation, temp, tint (all −100…100); bw (true = black & white).
    - Dynamic range & HDR: dynamicRange 0…100 (detail back in bright and dark parts at once); hdr (true = HDR highlights on HDR screens and HDR exports), hdrAmount 0…100.
    - Tone curve: pcHighlights, pcLights, pcDarks, pcShadows (−100…100); curveRGB/curveR/curveG/curveB = list of {"x","y"} points 0…1 including the end points.
    - HSL: hsl = {"hue":[8], "sat":[8], "lum":[8]} (−100…100) in band order red, orange, yellow, green, aqua, blue, purple, magenta. Always send all 8 values of an array you change.
    - Colour grading: grading = {"shadows"|"midtones"|"highlights"|"global": {"hue":0…360,"sat":0…100,"lum":−100…100}, "blending":0…100, "balance":−100…100}.
    - Detail: sharpenAmount 0…150, sharpenRadius 0.5…3, sharpenDetail 0…100, sharpenMasking 0…100, nrLuminance 0…100, nrColor 0…100.
    - Effects: vignetteAmount −100…100, vignetteMidpoint 0…100, vignetteFeather 0…100, grainAmount 0…100, grainSize 0…100, grainRoughness 0…100; glowAmount 0…100, glowSize 0…100, glowThreshold 0…100, glowWarmth −100…100; starAmount 0…100 (starburst rays on bright lights), starLength 0…100, starPoints 4/6/8/12, starAngle 0…90, starThreshold 0…100.
    - Geometry: angle (−45…45 degrees), crop = {"x","y","w","h"} 0…1 from the top-left, flipH.
    - Lens: lensProfile (bool), lensDistortion, lensVignetting, caRemoval; lensID (a lens profile id, "" = none), lensFocal (mm), lensDistortionAmount / lensVignettingAmount 0…200.
    - Denoise: denoise 0…100 (strong noise removal for high-ISO photos).
    Ratings, flags (pick/reject), colour labels, keywords and captions are set with set_metadata. ai_cull runs Frameline's on-device culling.
    """

    static let ids: [String: Any] = ["type": "array", "items": ["type": "string"],
                                      "description": "Photo ids (or file names). Leave out to use the photos selected in Frameline."]
    static let one: [String: Any] = ["type": "string", "description": "Photo id or file name. Leave out for the photo open in Frameline."]

    static func tool(_ name: String, _ title: String, _ desc: String, _ props: [String: Any] = [:], required: [String] = [], readOnly: Bool) -> [String: Any] {
        ["name": name, "title": title, "description": desc,
         "inputSchema": ["type": "object", "properties": props, "required": required],
         "annotations": ["title": title, "readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false]]
    }

    static let tools: [[String: Any]] = [
        tool("sbh_status", "Frameline status", "What is open in Frameline: library, module, the active photo, selection and counts.", readOnly: true),
        tool("list_photos", "List photos", "Lists photos with id, name, rating, flag, edit state and AI cull scores.",
             ["scope": ["type": "string", "enum": ["view", "all", "selected", "picks", "rejected", "unflagged", "edited"],
                        "description": "Which photos. view = what the grid shows now (default)."],
              "limit": ["type": "integer", "description": "Max photos (default 60, up to 500)."],
              "offset": ["type": "integer", "description": "Skip this many (paging)."]], readOnly: true),
        tool("get_photo", "Photo details", "Details of one photo: metadata, camera, AI cull result, full develop settings and recent history.",
             ["id": one], readOnly: true),
        tool("view_photo", "View photo", "Returns a JPEG preview so you can see the photo, with its current edits or as the original.",
             ["id": one, "size": ["type": "integer", "description": "Long edge in pixels, 256…1568 (default 1024)."],
              "version": ["type": "string", "enum": ["edited", "original"]]], readOnly: true),
        tool("edit_photo", "Edit photo", "Changes develop settings. Only the keys you pass change (mode adjust); mode replace starts from default settings but keeps crop, masks and spot removal. See the server instructions for keys and ranges.",
             ["ids": ids,
              "settings": ["type": "object", "description": "Partial develop settings, e.g. {\"exposure\": 0.35, \"shadows\": 20}."],
              "mode": ["type": "string", "enum": ["adjust", "replace"]],
              "label": ["type": "string", "description": "Short name for the history step, e.g. \"warmer skin\"."]],
             required: ["settings"], readOnly: false),
        tool("apply_preset", "Apply preset", "Applies a built-in or saved preset by name.", ["name": ["type": "string"], "ids": ids], required: ["name"], readOnly: false),
        tool("list_presets", "List presets", "Names of the built-in and saved presets.", readOnly: true),
        tool("reset_edits", "Reset edits", "Resets photos to their unedited settings (the reset can be undone from history).", ["ids": ids], readOnly: false),
        tool("undo", "Undo", "Undoes the last edit on the photo open in Develop.", readOnly: false),
        tool("set_metadata", "Rate, flag, label", "Sets star rating, pick/reject flag, colour label, keywords or caption.",
             ["ids": ids, "rating": ["type": "integer", "minimum": 0, "maximum": 5],
              "flag": ["type": "string", "enum": ["pick", "reject", "none"]],
              "label": ["type": "string", "enum": ["red", "yellow", "green", "blue", "purple", "none"]],
              "add_keywords": ["type": "array", "items": ["type": "string"]], "caption": ["type": "string"]], readOnly: false),
        tool("show_photo", "Show photo", "Opens a photo in Frameline (Develop by default) so the photographer sees it.",
             ["id": one, "module": ["type": "string", "enum": ["develop", "library"]]], readOnly: false),
        tool("select_photos", "Select photos", "Selects photos in the Frameline grid.", ["ids": ids], required: ["ids"], readOnly: false),
        tool("ai_cull", "AI cull", "Runs Frameline's on-device culling (focus, closed eyes, exposure, similar-shot groups): flags picks and rejects. Keeps flags the photographer set.",
             ["scope": ["type": "string", "enum": ["view", "selected", "all"]],
              "reject_duplicates": ["type": "boolean"], "reject_exposure": ["type": "boolean"], "stars": ["type": "boolean"],
              "strictness": ["type": "string", "enum": ["relaxed", "normal", "strict"]]], readOnly: false),
    ]
}
