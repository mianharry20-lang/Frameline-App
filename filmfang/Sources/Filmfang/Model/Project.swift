import Foundation
import CoreMedia

/// Exact frame rate (e.g. 24000/1001 for 23.976) so timeline frames map to CMTime without drift.
struct Rational: Codable, Hashable {
    var num: Int32
    var den: Int32
    var fps: Double { Double(num) / Double(den) }

    static let r23976 = Rational(num: 24000, den: 1001)
    static let r24 = Rational(num: 24, den: 1)
    static let r25 = Rational(num: 25, den: 1)
    static let r2997 = Rational(num: 30000, den: 1001)
    static let r30 = Rational(num: 30, den: 1)
    static let r50 = Rational(num: 50, den: 1)
    static let r5994 = Rational(num: 60000, den: 1001)
    static let r60 = Rational(num: 60, den: 1)
    static let all: [Rational] = [.r23976, .r24, .r25, .r2997, .r30, .r50, .r5994, .r60]

    /// The standard rate closest to a measured one (cameras report 29.97002997… etc.).
    static func nearest(_ f: Double) -> Rational {
        guard f.isFinite, f > 1 else { return .r25 }
        return all.min { abs($0.fps - f) < abs($1.fps - f) } ?? .r25
    }
    func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame) * CMTimeValue(den), timescale: num) }
    func seconds(_ frame: Int) -> Double { Double(frame) * Double(den) / Double(num) }
    func frame(_ seconds: Double) -> Int { Int((seconds * fps).rounded()) }
    func frameFloor(_ seconds: Double) -> Int { Int((seconds * fps + 1e-6).rounded(.down)) }
    var label: String {
        switch self {
        case .r23976: return "23.976"
        case .r2997: return "29.97"
        case .r5994: return "59.94"
        default: return String(format: "%g", fps)
        }
    }
    /// Timecode HH:MM:SS:FF (non-drop-frame).
    func timecode(_ frame: Int) -> String {
        let base = max(1, Int(fps.rounded()))
        let f = max(0, frame)
        let ff = f % base, s = f / base
        return String(format: "%02d:%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60, ff)
    }
}

/// How the camera encoded the picture. Log footage is turned into normal Rec.709 by the colour engine.
enum ColorInput: String, Codable, CaseIterable, Identifiable {
    case rec709, slog3Cine, slog3, appleLog, hlg
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rec709: return "Rec.709 (normal)"
        case .slog3Cine: return "Sony S-Log3 / S-Gamut3.Cine"
        case .slog3: return "Sony S-Log3 / S-Gamut3"
        case .appleLog: return "iPhone Apple Log"
        case .hlg: return "HLG (Sony / iPhone HDR)"
        }
    }
    var short: String {
        switch self {
        case .rec709: return "709"
        case .slog3Cine: return "S-Log3 Cine"
        case .slog3: return "S-Log3"
        case .appleLog: return "Apple Log"
        case .hlg: return "HLG"
        }
    }
    var isLog: Bool { self != .rec709 }
}

/// A video/audio file the project uses. Files are linked, never copied: `path` points at the original
/// (NAS, SSD, memory card) and only the project file holds the edit.
struct Media: Codable, Identifiable, Hashable {
    var id = UUID()
    var path: String
    var name: String
    var duration: Double = 0
    var fps: Double = 25
    var codedWidth: Int = 0
    var codedHeight: Int = 0
    var fileRotation: Int = 0          // from the file (0/90/180/270)
    var rotationOverride: Int? = nil   // the editor's choice ("Interpret footage")
    var codec: String = ""
    var bitDepth: Int = 8
    var hasVideo = true
    var hasAudio = false
    var audioChannels = 0
    var detectedInput: ColorInput = .rec709
    var inputOverride: ColorInput? = nil
    var camera: String = ""
    var created: Date? = nil
    var fileSize: Int64 = 0
    var bin: String = "Footage"
    var cull: CullResult? = nil
    var keepWhole: Bool? = nil        // nil = decide automatically (talking → keep whole)
    var autoEV: Double? = nil         // log/HLG: exposure that brings the camera's (often bright) exposure to normal
    var useAutoEV: Bool? = nil        // nil = on
    var autoEVVersion: Int? = nil     // the same number as written by v0.3
    var autoEVRules: Int? = nil       // exposure rules autoEV was measured with (nil: before they were counted)
    /// Raise when the exposure rules change, so values saved in projects are measured again.
    static let currentEVRules = 2
    /// Log/HLG clip whose exposure was never measured, or with older rules.
    var needsExposure: Bool { hasVideo && input.isLog && (autoEV == nil || (autoEVRules ?? autoEVVersion) != Media.currentEVRules) }
    /// Stops added before the editor's own grade (0 for normal Rec.709 footage).
    var exposureOffset: Double { input.isLog && (useAutoEV ?? true) ? (autoEV ?? 0) : 0 }

    var url: URL { URL(fileURLWithPath: path) }
    var rotation: Int { ((rotationOverride ?? fileRotation) % 360 + 360) % 360 }
    var input: ColorInput { inputOverride ?? detectedInput }
    var displayWidth: Int { rotation % 180 == 0 ? codedWidth : codedHeight }
    var displayHeight: Int { rotation % 180 == 0 ? codedHeight : codedWidth }
    var isPortrait: Bool { displayHeight > displayWidth }
    var rate: Rational { Rational.nearest(fps) }
    var isAvailable: Bool { FileManager.default.fileExists(atPath: path) }
    var resolutionLabel: String { hasVideo ? "\(displayWidth)×\(displayHeight)" : "audio" }
}

struct Motion: Codable, Hashable {
    var scale: Double = 100      // percent of "fit to frame"
    var x: Double = 0            // pixels in sequence space (right = +)
    var y: Double = 0            // pixels in sequence space (up = +)
    var rotation: Double = 0     // degrees, clockwise
    var opacity: Double = 100    // percent
    var isIdentity: Bool { scale == 100 && x == 0 && y == 0 && rotation == 0 && opacity == 100 }
}

enum ClipKind: String, Codable { case video, audio }

/// One piece of a file placed on the timeline. Timeline positions are in sequence frames;
/// the source position is in seconds of the file.
struct Clip: Codable, Identifiable, Hashable {
    var id = UUID()
    var mediaID: UUID
    var kind: ClipKind
    var track: Int
    var start: Int                 // first timeline frame
    var duration: Int              // timeline frames
    var sourceIn: Double           // seconds into the file
    var speed: Double = 1
    var enabled = true
    var motion = Motion()
    var grade = Grade()
    var gainDB: Double = 0
    var fadeInFrames: Int = 0      // audio fades
    var fadeOutFrames: Int = 0
    var link: UUID? = nil          // video and its own audio move together
    var transitionIn: Transition? = nil   // transition on the cut at this clip's start
    var name: String = ""
    var label: String? = nil       // colour label: "orange" = a similar alternative from Shotfang

    var end: Int { start + duration }
    func sourceOut(_ r: Rational) -> Double { sourceIn + r.seconds(duration) * speed }
}

struct Marker: Codable, Hashable, Identifiable {
    var id = UUID()
    var frame: Int
    var name: String = ""
    var color: String = "orange"
}

struct Track: Codable, Hashable {
    var name: String
    var hidden = false   // video: eye off
    var muted = false    // audio
    var solo = false
    var locked = false
    var volumeDB: Double = 0
}

struct Sequence: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var width: Int = 3840
    var height: Int = 2160
    var rate: Rational = .r25
    var videoTracks: [Track] = [Track(name: "V1"), Track(name: "V2"), Track(name: "V3")]
    var audioTracks: [Track] = [Track(name: "A1"), Track(name: "A2"), Track(name: "A3")]
    var clips: [Clip] = []
    var markers: [Marker] = []
    var playhead: Int = 0
    var inPoint: Int? = nil
    var outPoint: Int? = nil
    var masterDB: Double = 0

    var isPortrait: Bool { height > width }
    var duration: Int { clips.map(\.end).max() ?? 0 }
    func clips(_ kind: ClipKind, track: Int) -> [Clip] {
        clips.filter { $0.kind == kind && $0.track == track }.sorted { $0.start < $1.start }
    }
    func index(of id: UUID) -> Int? { clips.firstIndex { $0.id == id } }
    /// Every frame where a clip starts or ends (for snapping and Up/Down jumps).
    var editPoints: [Int] { Array(Set(clips.flatMap { [$0.start, $0.end] } + [0])).sorted() }
}

struct Project: Codable {
    var version = 1
    var name = "Untitled"
    var media: [Media] = []
    var bins: [String] = ["Footage"]
    var sequences: [Sequence] = []
    var activeSequence: UUID? = nil
    var savedGrade: Grade? = nil        // "Copy grade" clipboard kept with the project

    func media(_ id: UUID) -> Media? { media.first { $0.id == id } }

    /// Clips whose automatic exposure is missing or was measured with older rules. A clip that is already graded by hand
    /// keeps its old value: a new one under the same grade would change a finished picture.
    var exposureToMeasure: [Media] {
        let graded = Set(sequences.flatMap(\.clips).filter {
            $0.kind == .video && ($0.grade.bypass || !$0.grade.convertLog || $0.grade.exposure != 0 || !$0.grade.nodes.allSatisfy(\.isIdentity))
        }.map(\.mediaID))
        return media.filter { $0.needsExposure && ($0.autoEV == nil || !graded.contains($0.id)) }
    }
}

enum ProjectStore {
    static var folder: URL {
        #if os(iOS)
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #else
        let u = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        #endif
        let f = u.appendingPathComponent(subfolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }
    /// "Filmfang Projects" for the editor, "Shotfang Sessions" for the culling app.
    static var subfolder = "Filmfang Projects"
    /// Where the editor keeps its projects (the culling app saves the timelines it sends to Filmfang there).
    static var editorFolder: URL {
        let keep = subfolder
        subfolder = "Filmfang Projects"
        defer { subfolder = keep }
        return folder
    }
    static func save(_ p: Project, to url: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        let d = try e.encode(p)
        try d.write(to: url, options: .atomic)
    }
    static func load(_ url: URL) throws -> Project {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(Project.self, from: Data(contentsOf: url))
    }
}
