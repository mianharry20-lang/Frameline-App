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
                           "serverInfo": ["name": "bildfang", "title": "Bildfang", "version": appVersion()],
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
        guard let info else { return text("Bildfang is not running and could not be opened. Open Bildfang and try again.") }
        // the pairing key Bildfang wrote into Claude's settings when the customer clicked Connect
        let args0 = CommandLine.arguments
        let pair = args0.firstIndex(of: "--pair").flatMap { $0 + 1 < args0.count ? args0[$0 + 1] : nil } ?? ""
        guard let body = try? JSONSerialization.data(withJSONObject: ["token": info.token, "pair": pair, "tool": tool, "args": args]) else {
            return text("Could not encode the request.")
        }
        guard let data = exchange(port: info.port, body + Data([10])),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return text("Bildfang did not answer. Make sure the app is open and not showing a dialog.")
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
    Bildfang is a photo editor (Lightroom-style) running on this Mac. Use these tools to edit the photographer's photos.
    CLIENT PRIVACY: the photos belong to the photographer's clients. Bildfang never sends you the photos themselves, their file names, camera or location details, dates, keywords or captions – only anonymous ids, develop settings, ratings / flags and AI-cull scores. Do not ask for them; ask the photographer how a photo looks instead.
    Workflow: sbh_status → list_photos → get_photo (current settings) → edit_photo → ask the photographer how it looks.
    Edits are non-destructive, appear live in Bildfang, are added to the photo's history ("Claude: …") and can be undone.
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
    - White balance in kelvin: "kelvin": 2000…50000 (e.g. Lightroom "Temp 5200" on a RAW photo). Bildfang turns it into each photo's own Temp. For JPEGs, or when the screenshot shows Temp as a ±number, use temp instead.

    MAKING A PRESET FROM A SCREENSHOT (the photographer pastes a screenshot of a preset / edit and asks for "the same on my photos"):
    1. If it shows sliders (Lightroom Classic, Lightroom mobile, Camera Raw, Capture One, Bildfang …): read EVERY visible value carefully, panel by panel, and keep the exact numbers and signs.
       Lightroom names map 1:1 to Bildfang keys with the same ranges: Exposure→exposure, Contrast→contrast, Highlights, Shadows, Whites, Blacks, Texture, Clarity, Dehaze, Vibrance, Saturation, Tint→tint;
       Temp in K→kelvin, Temp as ±number→temp; HSL / Color Mixer → hsl (8 bands, red…magenta; a band not shown = 0); Color Grading wheels → grading (Shadows/Midtones/Highlights/Global hue 0…360, sat 0…100, lum, Blending, Balance);
       Point curve → curveRGB/curveR/curveG/curveB with x,y in 0…1 (0…255 values are converted for you); Parametric curve → pcHighlights/pcLights/pcDarks/pcShadows;
       Sharpening → sharpenAmount/Radius/Detail/Masking; Noise → nrLuminance/nrColor; Vignette → vignetteAmount/Midpoint/Feather; Grain → grainAmount/Size/Roughness; Calibration → calibration {shadowTint, redHue, redSat, greenHue, greenSat, blueHue, blueSat}.
       Then call save_preset with a good name and ALL values in one go, applied to the photos the photographer means (scope "selected" by default, or "all" / "picks" / ids).
       Several screenshots of one preset (Basic, then HSL, then Color Grading …): collect all values first, then call save_preset once.
       If a panel is cut off or unreadable, say which values you could not read instead of guessing them.
    2. If it shows an edited PHOTO (a look, no sliders): if the picture is a screenshot on the Desktop, in Downloads or in the screenshot folder, find it with find_screenshots, check it with view_image_file and call match_look (crop = the photo area if the screenshot shows app chrome) – Bildfang measures the look and applies it to each photo. Otherwise estimate the look from what you see and use save_preset.
    3. Then ask the photographer to compare with the screenshot, and fine-tune with edit_photo (skin, HSL, curve) or save_preset again with the same name.
    Presets are fitted to each photo afterwards (highlights, shadows, faces) unless fit_each_photo is false; mention that to the photographer.

    Ratings, flags (pick/reject), colour labels, keywords and captions are set with set_metadata. ai_cull runs Bildfang's on-device culling.
    """

    static let ids: [String: Any] = ["type": "array", "items": ["type": "string"],
                                      "description": "Photo ids (from list_photos). Leave out to use the photos selected in Bildfang."]
    static let scope: [String: Any] = ["type": "string", "enum": ["selected", "view", "all", "picks", "edited", "unflagged", "active"],
                                        "description": "Which photos when ids are not given: selected (default), view (the grid now), all, picks, edited, unflagged, active (the open photo)."]
    static let one: [String: Any] = ["type": "string", "description": "Photo id (from list_photos). Leave out for the photo open in Bildfang."]

    static func tool(_ name: String, _ title: String, _ desc: String, _ props: [String: Any] = [:], required: [String] = [], readOnly: Bool) -> [String: Any] {
        ["name": name, "title": title, "description": desc,
         "inputSchema": ["type": "object", "properties": props, "required": required],
         "annotations": ["title": title, "readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false]]
    }

    static let tools: [[String: Any]] = [
        tool("sbh_status", "Bildfang status", "What is open in Bildfang: library, module, the active photo, selection and counts.", readOnly: true),
        tool("list_photos", "List photos", "Lists photos with anonymous id, rating, flag, edit state and AI cull scores (no names or details: client privacy).",
             ["scope": ["type": "string", "enum": ["view", "all", "selected", "picks", "rejected", "unflagged", "edited"],
                        "description": "Which photos. view = what the grid shows now (default)."],
              "limit": ["type": "integer", "description": "Max photos (default 60, up to 500)."],
              "offset": ["type": "integer", "description": "Skip this many (paging)."]], readOnly: true),
        tool("get_photo", "Photo details", "One photo's develop settings, rating / flag, AI cull result and recent history (no names, camera or location: client privacy).",
             ["id": one], readOnly: true),
        tool("edit_photo", "Edit photo", "Changes develop settings. Only the keys you pass change (mode adjust); mode replace starts from default settings but keeps crop, masks and spot removal. See the server instructions for keys and ranges.",
             ["ids": ids,
              "settings": ["type": "object", "description": "Partial develop settings, e.g. {\"exposure\": 0.35, \"shadows\": 20}."],
              "mode": ["type": "string", "enum": ["adjust", "replace"]],
              "label": ["type": "string", "description": "Short name for the history step, e.g. \"warmer skin\"."]],
             required: ["settings"], readOnly: false),
        tool("apply_preset", "Apply preset", "Applies a built-in or saved preset by name.", ["name": ["type": "string"], "ids": ids, "scope": scope], required: ["name"], readOnly: false),
        tool("save_preset", "Make preset (from a screenshot)",
             "Saves a preset from settings you read off a screenshot (Lightroom, Camera Raw, Bildfang …) into Bildfang's Presets panel (folder \"From Claude\") and applies it to the photos. Use the same keys as edit_photo; Lightroom panel values map 1:1, kelvin for a Temp in K. Calling it again with the same name updates the preset.",
             ["name": ["type": "string", "description": "Preset name, e.g. \"Warm Wedding (from screenshot)\"."],
              "folder": ["type": "string", "description": "Optional sub-folder inside \"From Claude\"."],
              "settings": ["type": "object", "description": "All values read from the screenshot, e.g. {\"kelvin\": 5200, \"tint\": 8, \"exposure\": 0.35, \"contrast\": -12, \"hsl\": {\"hue\": [..8], \"sat\": [..8], \"lum\": [..8]}}."],
              "ids": ids, "scope": scope,
              "apply": ["type": "boolean", "description": "Apply it to the photos now (default true)."],
              "mode": ["type": "string", "enum": ["replace", "adjust"], "description": "replace (default) = the preset is the whole look, other settings reset (crop, masks, spots kept); adjust = only the given sliders change."],
              "fit_each_photo": ["type": "boolean", "description": "After applying, fit highlights, shadows and faces to each photo (default: the photographer's setting, normally on)."]],
             required: ["name", "settings"], readOnly: false),
        tool("find_screenshots", "Find screenshots", "Lists the newest pictures directly on the Desktop, in Downloads and in the screenshot folder of this Mac (path and date). Photos in the Bildfang library are never listed.",
             ["limit": ["type": "integer", "description": "How many (default 12)."]], readOnly: true),
        tool("view_image_file", "View reference screenshot", "Shows a reference screenshot from the Desktop, Downloads or the screenshot folder (only there – never library photos).",
             ["path": ["type": "string"], "size": ["type": "integer", "description": "Long edge 256…1568 (default 1024)."]], required: ["path"], readOnly: true),
        tool("match_look", "Match look", "Measures the look of a reference picture on this Mac (brightness, contrast, matte blacks, colour cast, colour in shadows and highlights, saturation, vignette) and gives the photos the same look – each photo measured on its own. Also saves it as a preset.",
             ["reference_path": ["type": "string", "description": "Path of the reference picture (see find_screenshots)."],
              "crop": ["type": "object", "description": "Only this part of the reference, {x,y,w,h} 0…1 from the top-left (e.g. the photo inside an app screenshot)."],
              "name": ["type": "string", "description": "Name for the saved preset."],
              "ids": ids, "scope": scope,
              "per_photo": ["type": "boolean", "description": "Measure every photo on its own (default true); false = same settings on all."]],
             required: ["reference_path"], readOnly: false),
        tool("list_presets", "List presets", "Names of the built-in and saved presets.", readOnly: true),
        tool("reset_edits", "Reset edits", "Resets photos to their unedited settings (the reset can be undone from history).", ["ids": ids], readOnly: false),
        tool("undo", "Undo", "Undoes the last edit on the photo open in Develop.", readOnly: false),
        tool("set_metadata", "Rate, flag, label", "Sets star rating, pick/reject flag, colour label, keywords or caption.",
             ["ids": ids, "rating": ["type": "integer", "minimum": 0, "maximum": 5],
              "flag": ["type": "string", "enum": ["pick", "reject", "none"]],
              "label": ["type": "string", "enum": ["red", "yellow", "green", "blue", "purple", "none"]],
              "add_keywords": ["type": "array", "items": ["type": "string"]], "caption": ["type": "string"]], readOnly: false),
        tool("show_photo", "Show photo", "Opens a photo in Bildfang (Develop by default) so the photographer sees it.",
             ["id": one, "module": ["type": "string", "enum": ["develop", "library"]]], readOnly: false),
        tool("select_photos", "Select photos", "Selects photos in the Bildfang grid.", ["ids": ids], required: ["ids"], readOnly: false),
        tool("ai_cull", "AI cull", "Runs Bildfang's on-device culling (focus, closed eyes, exposure, similar-shot groups): flags picks and rejects. Keeps flags the photographer set.",
             ["scope": ["type": "string", "enum": ["view", "selected", "all"]],
              "reject_duplicates": ["type": "boolean"], "reject_exposure": ["type": "boolean"], "stars": ["type": "boolean"],
              "strictness": ["type": "string", "enum": ["relaxed", "normal", "strict"]]], readOnly: false),
    ]
}
