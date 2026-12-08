import Foundation

// MARK: - Lenient decoding helper (new settings never break old catalogs)
extension KeyedDecodingContainer {
    func v<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

struct CurvePoint: Codable, Hashable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

struct HSLBands: Codable, Hashable {
    var hue: [Double] = Array(repeating: 0, count: 8)
    var sat: [Double] = Array(repeating: 0, count: 8)
    var lum: [Double] = Array(repeating: 0, count: 8)
}

struct GradeWheel: Codable, Hashable {
    var hue: Double = 0
    var sat: Double = 0
    var lum: Double = 0
}

struct ColorGrading: Codable, Hashable {
    var shadows = GradeWheel()
    var midtones = GradeWheel()
    var highlights = GradeWheel()
    var global = GradeWheel()
    var blending: Double = 50
    var balance: Double = 0
}

struct Calibration: Codable, Hashable {
    var shadowTint: Double = 0
    var redHue: Double = 0, redSat: Double = 0
    var greenHue: Double = 0, greenSat: Double = 0
    var blueHue: Double = 0, blueSat: Double = 0
}

/// Normalised crop rectangle (0…1, top-left origin) in the straightened frame.
struct CropRect: Codable, Hashable {
    var x: Double = 0, y: Double = 0, w: Double = 1, h: Double = 1
    static let full = CropRect()
}

enum MaskKind: String, Codable, CaseIterable {
    case radial, linear, brush, subject, people, sky, luminance, color
    var title: String {
        switch self {
        case .radial: return "Radial Gradient"
        case .linear: return "Linear Gradient"
        case .brush: return "Brush"
        case .subject: return "Subject"
        case .people: return "People"
        case .sky: return "Sky"
        case .luminance: return "Luminance Range"
        case .color: return "Colour Range"
        }
    }
    var symbol: String {
        switch self {
        case .radial: return "circle.dashed"
        case .linear: return "square.split.1x2"
        case .brush: return "paintbrush.pointed"
        case .subject: return "person.crop.square"
        case .people: return "person.2"
        case .sky: return "cloud.sun"
        case .luminance: return "sun.max"
        case .color: return "eyedropper"
        }
    }
}

/// Parts of a person a People mask can select (like Lightroom Classic's People masking).
enum PersonPart: String, Codable, CaseIterable, Identifiable {
    case entire, faceSkin, bodySkin, eyebrows, eyes, lips, teeth, hair, clothes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .entire: return "Entire Person"
        case .faceSkin: return "Face Skin"
        case .bodySkin: return "Body Skin"
        case .eyebrows: return "Eyebrows"
        case .eyes: return "Eyes"
        case .lips: return "Lips"
        case .teeth: return "Teeth"
        case .hair: return "Hair"
        case .clothes: return "Clothes"
        }
    }
    var needsFace: Bool { [.faceSkin, .eyebrows, .eyes, .lips, .teeth].contains(self) }
}

struct BrushDab: Codable, Hashable {
    var x: Double      // 0…1 of image width
    var y: Double      // 0…1 of image height
    var r: Double      // radius as fraction of image width
    var flow: Double   // 0…1
    var erase: Bool
}

/// Optional refinement of any mask by luminance or colour.
struct RangeRefine: Codable, Hashable {
    var mode: Int = 0          // 0 off, 1 luminance, 2 colour
    var lo: Double = 0         // luminance 0…100
    var hi: Double = 100
    var smooth: Double = 30
    var hue: Double = 210      // colour range centre 0…360
    var hueRange: Double = 40
    var satMin: Double = 10
}

struct LocalAdjust: Codable, Hashable {
    var exposure: Double = 0
    var contrast: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var whites: Double = 0
    var blacks: Double = 0
    var temp: Double = 0
    var tint: Double = 0
    var saturation: Double = 0
    var clarity: Double = 0
    var dehaze: Double = 0
    var sharpness: Double = 0
    var smooth: Double = 0          // skin smoothing 0…100
    var isZero: Bool { self == LocalAdjust() }
}

struct Mask: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String = "Mask"
    var kind: MaskKind = .radial
    var hidden = false
    var invert = false
    var feather: Double = 50
    // radial: centre (0…1), radii as fraction of image width, angle in degrees
    var cx: Double = 0.5, cy: Double = 0.5, rx: Double = 0.2, ry: Double = 0.15, angle: Double = 0
    // linear: full effect at (x0,y0) fading to none at (x1,y1)
    var x0: Double = 0.5, y0: Double = 0.1, x1: Double = 0.5, y1: Double = 0.5
    var dabs: [BrushDab] = []
    var aiFile: String? = nil
    // people masks: which people (1-based, left to right; empty = everyone) and which parts
    var people: [Int] = []
    var parts: [String] = []
    var range = RangeRefine()
    var adj = LocalAdjust()
}

struct Spot: Codable, Hashable, Identifiable {
    var id = UUID()
    var x: Double, y: Double          // destination centre (0…1)
    var sx: Double, sy: Double        // source centre (0…1)
    var r: Double                     // radius, fraction of image width
    var feather: Double = 50
    var heal = true                   // heal = clone + colour match
}

struct DevelopSettings: Codable, Hashable {
    var bw = false
    // Basic
    var temp: Double = 0, tint: Double = 0
    var exposure: Double = 0, contrast: Double = 0
    var highlights: Double = 0, shadows: Double = 0, whites: Double = 0, blacks: Double = 0
    var texture: Double = 0, clarity: Double = 0, dehaze: Double = 0
    var vibrance: Double = 0, saturation: Double = 0
    // Dynamic range: brings back detail in bright and dark parts at once (0…100)
    var dynamicRange: Double = 0
    // HDR: brighter-than-white highlights on HDR (XDR) screens and in HDR exports
    var hdr = false
    var hdrAmount: Double = 50          // 0…100 → up to 2 stops above SDR white
    // Tone curve
    var curveRGB = [CurvePoint(0, 0), CurvePoint(1, 1)]
    var curveR = [CurvePoint(0, 0), CurvePoint(1, 1)]
    var curveG = [CurvePoint(0, 0), CurvePoint(1, 1)]
    var curveB = [CurvePoint(0, 0), CurvePoint(1, 1)]
    var pcHighlights: Double = 0, pcLights: Double = 0, pcDarks: Double = 0, pcShadows: Double = 0
    // Colour
    var hsl = HSLBands()
    var grading = ColorGrading()
    var calibration = Calibration()
    // Detail
    var sharpenAmount: Double = 40, sharpenRadius: Double = 1.0, sharpenDetail: Double = 25, sharpenMasking: Double = 0
    var nrLuminance: Double = 0, nrColor: Double = 25
    var denoise: Double = 0             // 0…100, stronger noise removal (colour + brightness)
    // Lens
    var lensProfile = true
    var lensDistortion: Double = 0, lensVignetting: Double = 0, caRemoval: Double = 0
    var lensID = ""                     // chosen lens profile ("" = none), see LensDB
    var lensFocal: Double = 0           // focal length the profile is used at (from the photo)
    var lensDistortionAmount: Double = 100, lensVignettingAmount: Double = 100   // profile strength, 0…200 %
    // Transform
    var tVertical: Double = 0, tHorizontal: Double = 0, tScale: Double = 100, tOffsetX: Double = 0, tOffsetY: Double = 0
    // Effects
    var vignetteAmount: Double = 0, vignetteMidpoint: Double = 50, vignetteFeather: Double = 50
    var grainAmount: Double = 0, grainSize: Double = 25, grainRoughness: Double = 50
    var glowAmount: Double = 0, glowSize: Double = 40, glowThreshold: Double = 60, glowWarmth: Double = 0
    var starAmount: Double = 0, starLength: Double = 40, starPoints: Double = 6, starAngle: Double = 15, starThreshold: Double = 80
    // Geometry
    var crop = CropRect()
    var angle: Double = 0
    var aspect: String = "original"
    var flipH = false
    // Local
    var masks: [Mask] = []
    var spots: [Spot] = []
    // Panels switched off (keys: basic, curve, hsl, grading, detail, lens, transform, effects, calibration, masks)
    var off: [String: Bool] = [:]

    static let defaults = DevelopSettings()

    var isDefault: Bool { self == DevelopSettings.defaults }

    /// Settings with switched-off panels neutralised – what the renderer uses.
    var effective: DevelopSettings {
        if off.values.allSatisfy({ !$0 }) { return self }
        var s = self
        let d = DevelopSettings.defaults
        if off["basic"] == true {
            s.temp = 0; s.tint = 0; s.exposure = 0; s.contrast = 0; s.highlights = 0; s.shadows = 0; s.whites = 0; s.blacks = 0
            s.texture = 0; s.clarity = 0; s.dehaze = 0; s.vibrance = 0; s.saturation = 0; s.bw = false
            s.dynamicRange = 0; s.hdr = false
        }
        if off["curve"] == true { s.curveRGB = d.curveRGB; s.curveR = d.curveR; s.curveG = d.curveG; s.curveB = d.curveB; s.pcHighlights = 0; s.pcLights = 0; s.pcDarks = 0; s.pcShadows = 0 }
        if off["hsl"] == true { s.hsl = d.hsl }
        if off["grading"] == true { s.grading = d.grading }
        if off["calibration"] == true { s.calibration = d.calibration }
        if off["detail"] == true { s.sharpenAmount = 0; s.nrLuminance = 0; s.nrColor = 0; s.denoise = 0 }
        if off["lens"] == true { s.lensDistortion = 0; s.lensVignetting = 0; s.caRemoval = 0; s.lensProfile = false; s.lensID = "" }
        if off["transform"] == true { s.tVertical = 0; s.tHorizontal = 0; s.tScale = 100; s.tOffsetX = 0; s.tOffsetY = 0 }
        if off["effects"] == true { s.vignetteAmount = 0; s.grainAmount = 0; s.glowAmount = 0; s.starAmount = 0 }
        if off["masks"] == true { s.masks = []; s.spots = [] }
        return s
    }

    /// "Before" view: no development, geometry kept.
    var beforeVersion: DevelopSettings {
        var s = DevelopSettings()
        s.crop = crop; s.angle = angle; s.aspect = aspect; s.flipH = flipH
        s.sharpenAmount = 0; s.nrColor = 0; s.lensProfile = lensProfile
        return s
    }
}

extension DevelopSettings {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bw = c.v(.bw, bw)
        temp = c.v(.temp, temp); tint = c.v(.tint, tint)
        exposure = c.v(.exposure, exposure); contrast = c.v(.contrast, contrast)
        highlights = c.v(.highlights, highlights); shadows = c.v(.shadows, shadows)
        whites = c.v(.whites, whites); blacks = c.v(.blacks, blacks)
        texture = c.v(.texture, texture); clarity = c.v(.clarity, clarity); dehaze = c.v(.dehaze, dehaze)
        vibrance = c.v(.vibrance, vibrance); saturation = c.v(.saturation, saturation)
        dynamicRange = c.v(.dynamicRange, dynamicRange); hdr = c.v(.hdr, hdr); hdrAmount = c.v(.hdrAmount, hdrAmount)
        curveRGB = c.v(.curveRGB, curveRGB); curveR = c.v(.curveR, curveR); curveG = c.v(.curveG, curveG); curveB = c.v(.curveB, curveB)
        pcHighlights = c.v(.pcHighlights, pcHighlights); pcLights = c.v(.pcLights, pcLights)
        pcDarks = c.v(.pcDarks, pcDarks); pcShadows = c.v(.pcShadows, pcShadows)
        hsl = c.v(.hsl, hsl); grading = c.v(.grading, grading); calibration = c.v(.calibration, calibration)
        sharpenAmount = c.v(.sharpenAmount, sharpenAmount); sharpenRadius = c.v(.sharpenRadius, sharpenRadius)
        sharpenDetail = c.v(.sharpenDetail, sharpenDetail); sharpenMasking = c.v(.sharpenMasking, sharpenMasking)
        nrLuminance = c.v(.nrLuminance, nrLuminance); nrColor = c.v(.nrColor, nrColor)
        lensProfile = c.v(.lensProfile, lensProfile); lensDistortion = c.v(.lensDistortion, lensDistortion)
        lensVignetting = c.v(.lensVignetting, lensVignetting); caRemoval = c.v(.caRemoval, caRemoval)
        denoise = c.v(.denoise, denoise); lensID = c.v(.lensID, lensID); lensFocal = c.v(.lensFocal, lensFocal)
        lensDistortionAmount = c.v(.lensDistortionAmount, lensDistortionAmount); lensVignettingAmount = c.v(.lensVignettingAmount, lensVignettingAmount)
        tVertical = c.v(.tVertical, tVertical); tHorizontal = c.v(.tHorizontal, tHorizontal); tScale = c.v(.tScale, tScale)
        tOffsetX = c.v(.tOffsetX, tOffsetX); tOffsetY = c.v(.tOffsetY, tOffsetY)
        vignetteAmount = c.v(.vignetteAmount, vignetteAmount); vignetteMidpoint = c.v(.vignetteMidpoint, vignetteMidpoint)
        vignetteFeather = c.v(.vignetteFeather, vignetteFeather)
        grainAmount = c.v(.grainAmount, grainAmount); grainSize = c.v(.grainSize, grainSize); grainRoughness = c.v(.grainRoughness, grainRoughness)
        glowAmount = c.v(.glowAmount, glowAmount); glowSize = c.v(.glowSize, glowSize); glowThreshold = c.v(.glowThreshold, glowThreshold); glowWarmth = c.v(.glowWarmth, glowWarmth)
        starAmount = c.v(.starAmount, starAmount); starLength = c.v(.starLength, starLength); starPoints = c.v(.starPoints, starPoints)
        starAngle = c.v(.starAngle, starAngle); starThreshold = c.v(.starThreshold, starThreshold)
        crop = c.v(.crop, crop); angle = c.v(.angle, angle); aspect = c.v(.aspect, aspect); flipH = c.v(.flipH, flipH)
        masks = c.v(.masks, masks); spots = c.v(.spots, spots); off = c.v(.off, off)
    }
}

extension LocalAdjust {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = c.v(.exposure, 0); contrast = c.v(.contrast, 0); highlights = c.v(.highlights, 0); shadows = c.v(.shadows, 0)
        whites = c.v(.whites, 0); blacks = c.v(.blacks, 0); temp = c.v(.temp, 0); tint = c.v(.tint, 0)
        saturation = c.v(.saturation, 0); clarity = c.v(.clarity, 0); dehaze = c.v(.dehaze, 0); sharpness = c.v(.sharpness, 0)
        smooth = c.v(.smooth, 0)
    }
}

extension Mask {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, id); name = c.v(.name, name); kind = c.v(.kind, kind); hidden = c.v(.hidden, false); invert = c.v(.invert, false)
        feather = c.v(.feather, 50); cx = c.v(.cx, cx); cy = c.v(.cy, cy); rx = c.v(.rx, rx); ry = c.v(.ry, ry); angle = c.v(.angle, 0)
        x0 = c.v(.x0, x0); y0 = c.v(.y0, y0); x1 = c.v(.x1, x1); y1 = c.v(.y1, y1)
        dabs = c.v(.dabs, []); aiFile = c.v(.aiFile, nil as String?)
        people = c.v(.people, []); parts = c.v(.parts, []); range = c.v(.range, RangeRefine()); adj = c.v(.adj, LocalAdjust())
    }
}

// MARK: - Setting groups (copy / paste / sync / presets)

enum SettingGroups {
    static let all: [(name: String, keys: [String])] = [
        ("Treatment (Colour / B&W)", ["bw"]),
        ("White Balance", ["temp", "tint"]),
        ("Exposure", ["exposure"]),
        ("Contrast", ["contrast"]),
        ("Highlights & Shadows", ["highlights", "shadows"]),
        ("Dynamic Range & HDR", ["dynamicRange", "hdr", "hdrAmount"]),
        ("Whites & Blacks", ["whites", "blacks"]),
        ("Texture, Clarity, Dehaze", ["texture", "clarity", "dehaze"]),
        ("Vibrance & Saturation", ["vibrance", "saturation"]),
        ("Tone Curve", ["curveRGB", "curveR", "curveG", "curveB", "pcHighlights", "pcLights", "pcDarks", "pcShadows"]),
        ("Colour Mixer", ["hsl"]),
        ("Colour Grading", ["grading"]),
        ("Calibration", ["calibration"]),
        ("Sharpening", ["sharpenAmount", "sharpenRadius", "sharpenDetail", "sharpenMasking"]),
        ("Noise Reduction", ["nrLuminance", "nrColor"]),
        ("Lens Corrections", ["lensProfile", "lensDistortion", "lensVignetting", "caRemoval", "lensID", "lensFocal", "lensDistortionAmount", "lensVignettingAmount"]),
        ("Transform", ["tVertical", "tHorizontal", "tScale", "tOffsetX", "tOffsetY"]),
        ("Vignette & Grain", ["vignetteAmount", "vignetteMidpoint", "vignetteFeather", "grainAmount", "grainSize", "grainRoughness"]),
        ("Glow & Starburst", ["glowAmount", "glowSize", "glowThreshold", "glowWarmth", "starAmount", "starLength", "starPoints", "starAngle", "starThreshold"]),
        ("Masks", ["masks"]),
        ("Spot Removal", ["spots"]),
        ("Crop & Straighten", ["crop", "angle", "aspect", "flipH"]),
    ]
    static let geometry: Set<String> = ["Masks", "Spot Removal", "Crop & Straighten"]
    static var defaultSelection: Set<String> { Set(all.map(\.name)).subtracting(geometry) }
}

/// JSON-dictionary helpers for partial settings (presets, copy/paste).
enum SettingsDict {
    static func encode(_ s: DevelopSettings) -> [String: Any] {
        guard let d = try? JSONEncoder().encode(s), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }
    static func decode(_ dict: [String: Any]) -> DevelopSettings {
        guard let d = try? JSONSerialization.data(withJSONObject: dict), let s = try? JSONDecoder().decode(DevelopSettings.self, from: d) else { return DevelopSettings() }
        return s
    }
    static func merge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var out = base
        for (k, v) in over {
            if let vd = v as? [String: Any], let bd = out[k] as? [String: Any] { out[k] = merge(bd, vd) } else { out[k] = v }
        }
        return out
    }
    static func pick(_ s: DevelopSettings, groups: Set<String>) -> [String: Any] {
        let all = encode(s)
        var out: [String: Any] = [:]
        for g in SettingGroups.all where groups.contains(g.name) { for k in g.keys { if let v = all[k] { out[k] = v } } }
        return out
    }
    /// Apply partial settings on top of `base`.
    static func apply(_ partial: [String: Any], to base: DevelopSettings) -> DevelopSettings {
        decode(merge(encode(base), partial))
    }
    /// Apply a full "look" preset: develop settings reset to defaults first, geometry & local work kept.
    static func applyLook(_ partial: [String: Any], to base: DevelopSettings) -> DevelopSettings {
        var s = decode(merge(encode(DevelopSettings()), partial))
        s.crop = base.crop; s.angle = base.angle; s.aspect = base.aspect; s.flipH = base.flipH
        s.masks = base.masks; s.spots = base.spots
        s.tVertical = base.tVertical; s.tHorizontal = base.tHorizontal; s.tScale = base.tScale; s.tOffsetX = base.tOffsetX; s.tOffsetY = base.tOffsetY
        s.lensProfile = base.lensProfile; s.lensDistortion = base.lensDistortion
        s.lensID = base.lensID; s.lensFocal = base.lensFocal
        s.lensDistortionAmount = base.lensDistortionAmount; s.lensVignettingAmount = base.lensVignettingAmount
        return s
    }
}
