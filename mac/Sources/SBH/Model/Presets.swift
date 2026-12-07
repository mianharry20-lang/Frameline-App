import Foundation

/// Built-in looks (original to SBH). Values are partial settings in JSON form.
struct BuiltinPreset: Identifiable, Hashable {
    let id: String
    let folder: String
    let name: String
    let json: String
    var dict: [String: Any] { (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:] }
}

enum Presets {
    static let builtin: [BuiltinPreset] = core + pack
    static let core: [BuiltinPreset] = [
        e("Wedding", "Clean & Bright", #"{"exposure":0.25,"contrast":-8,"highlights":-35,"shadows":25,"whites":12,"blacks":-6,"vibrance":12,"clarity":-4,"temp":4,"hsl":{"hue":[0,-6,0,0,0,0,0,0],"sat":[0,-10,-15,-20,0,-8,0,0],"lum":[0,8,0,0,0,0,0,0]}}"#),
        e("Wedding", "Airy Pastel", #"{"exposure":0.45,"contrast":-22,"highlights":-45,"shadows":40,"whites":8,"blacks":18,"saturation":-12,"vibrance":6,"temp":3,"tint":4,"curveRGB":[{"x":0,"y":0.07},{"x":0.25,"y":0.28},{"x":0.75,"y":0.8},{"x":1,"y":0.97}],"hsl":{"hue":[0,-5,-12,18,0,-6,0,0],"sat":[-5,-12,-30,-35,-20,-18,0,0],"lum":[0,10,10,8,0,6,0,0]}}"#),
        e("Wedding", "Golden Hour Glow", #"{"exposure":0.15,"contrast":8,"highlights":-40,"shadows":20,"temp":18,"tint":6,"vibrance":18,"saturation":-4,"clarity":-6,"dehaze":-6,"grading":{"highlights":{"hue":42,"sat":22,"lum":0},"shadows":{"hue":25,"sat":10,"lum":0},"midtones":{"hue":0,"sat":0,"lum":0},"global":{"hue":0,"sat":0,"lum":0},"blending":60,"balance":0},"vignetteAmount":-12}"#),
        e("Wedding", "Timeless Film", #"{"contrast":-6,"highlights":-30,"shadows":12,"whites":-10,"blacks":10,"saturation":-14,"temp":5,"grainAmount":18,"grainSize":22,"curveRGB":[{"x":0,"y":0.06},{"x":0.3,"y":0.29},{"x":0.7,"y":0.73},{"x":1,"y":0.95}],"curveB":[{"x":0,"y":0.05},{"x":1,"y":0.96}],"grading":{"shadows":{"hue":200,"sat":12,"lum":0},"highlights":{"hue":40,"sat":14,"lum":0},"midtones":{"hue":0,"sat":0,"lum":0},"global":{"hue":0,"sat":0,"lum":0},"blending":55,"balance":0}}"#),
        e("Moody", "Moody Matte", #"{"exposure":-0.2,"contrast":14,"highlights":-45,"shadows":8,"blacks":12,"saturation":-22,"clarity":10,"dehaze":6,"curveRGB":[{"x":0,"y":0.1},{"x":0.25,"y":0.22},{"x":0.7,"y":0.68},{"x":1,"y":0.92}],"grading":{"shadows":{"hue":190,"sat":18,"lum":-4},"highlights":{"hue":35,"sat":10,"lum":0},"midtones":{"hue":0,"sat":0,"lum":0},"global":{"hue":0,"sat":0,"lum":0},"blending":50,"balance":0},"hsl":{"hue":[0,0,0,0,0,0,0,0],"sat":[-10,-6,-30,-45,-30,-20,-20,-20],"lum":[0,0,-10,-25,-10,-15,0,0]},"vignetteAmount":-20}"#),
        e("Moody", "Cinematic Teal & Orange", #"{"contrast":18,"highlights":-30,"shadows":10,"whites":4,"blacks":-8,"vibrance":10,"saturation":-6,"grading":{"shadows":{"hue":190,"sat":32,"lum":0},"midtones":{"hue":200,"sat":6,"lum":0},"highlights":{"hue":34,"sat":28,"lum":0},"global":{"hue":0,"sat":0,"lum":0},"blending":50,"balance":-10},"hsl":{"hue":[8,-4,-20,30,-10,-12,0,0],"sat":[0,10,-30,-40,10,12,-30,-30],"lum":[0,0,0,0,0,0,0,0]},"vignetteAmount":-16}"#),
        e("Moody", "Dark Romance", #"{"exposure":-0.35,"contrast":22,"highlights":-25,"shadows":-5,"blacks":-10,"clarity":8,"saturation":-18,"temp":-4,"grading":{"shadows":{"hue":340,"sat":14,"lum":-6},"highlights":{"hue":30,"sat":12,"lum":0},"midtones":{"hue":0,"sat":0,"lum":0},"global":{"hue":0,"sat":0,"lum":0},"blending":50,"balance":0},"hsl":{"hue":[0,0,0,0,0,0,0,0],"sat":[10,-5,-40,-50,-40,-30,-20,0],"lum":[0,0,0,0,0,0,0,0]},"vignetteAmount":-28,"vignetteFeather":70}"#),
        e("Black & White", "Classic Mono", #"{"bw":true,"contrast":18,"highlights":-20,"shadows":15,"whites":10,"blacks":-12,"clarity":10,"hsl":{"hue":[0,0,0,0,0,0,0,0],"sat":[0,0,0,0,0,0,0,0],"lum":[10,15,10,-10,-15,-20,-5,5]}}"#),
        e("Black & White", "High-Contrast Mono", #"{"bw":true,"contrast":48,"highlights":-10,"shadows":-10,"whites":25,"blacks":-25,"clarity":25,"dehaze":8,"grainAmount":14,"curveRGB":[{"x":0,"y":0},{"x":0.25,"y":0.18},{"x":0.75,"y":0.84},{"x":1,"y":1}],"hsl":{"hue":[0,0,0,0,0,0,0,0],"sat":[0,0,0,0,0,0,0,0],"lum":[20,25,15,-20,-30,-40,-10,10]}}"#),
        e("Black & White", "Soft Silver", #"{"bw":true,"contrast":-10,"highlights":-35,"shadows":30,"blacks":15,"clarity":-8,"grainAmount":22,"grainSize":30,"curveRGB":[{"x":0,"y":0.08},{"x":0.5,"y":0.52},{"x":1,"y":0.95}],"grading":{"global":{"hue":35,"sat":6,"lum":0},"shadows":{"hue":0,"sat":0,"lum":0},"midtones":{"hue":0,"sat":0,"lum":0},"highlights":{"hue":0,"sat":0,"lum":0},"blending":50,"balance":0}}"#),
        e("Colour", "Vivid Landscape", #"{"contrast":16,"highlights":-50,"shadows":35,"whites":14,"blacks":-10,"clarity":18,"dehaze":12,"vibrance":28,"saturation":4,"hsl":{"hue":[0,0,-6,12,0,-5,0,0],"sat":[0,6,10,14,18,16,0,0],"lum":[0,0,6,-6,0,-12,0,0]}}"#),
        e("Colour", "Faded Vintage", #"{"contrast":-18,"highlights":-20,"blacks":25,"saturation":-25,"temp":10,"tint":6,"grainAmount":25,"curveRGB":[{"x":0,"y":0.14},{"x":0.5,"y":0.52},{"x":1,"y":0.9}],"curveR":[{"x":0,"y":0.04},{"x":1,"y":1}],"curveB":[{"x":0,"y":0.08},{"x":1,"y":0.9}],"vignetteAmount":-15}"#),
        e("Colour", "Cool Urban", #"{"contrast":12,"highlights":-25,"shadows":12,"temp":-12,"tint":-3,"clarity":14,"saturation":-15,"vibrance":6,"hsl":{"hue":[0,0,0,0,0,0,0,0],"sat":[-15,-20,-40,-35,0,10,-30,-30],"lum":[0,0,0,0,0,0,0,0]},"grading":{"shadows":{"hue":215,"sat":14,"lum":0},"midtones":{"hue":0,"sat":0,"lum":0},"highlights":{"hue":0,"sat":0,"lum":0},"global":{"hue":0,"sat":0,"lum":0},"blending":50,"balance":0}}"#),
        e("Portrait", "Soft Skin", #"{"exposure":0.1,"texture":-22,"clarity":-10,"highlights":-15,"shadows":10,"nrLuminance":10,"hsl":{"hue":[0,-4,0,0,0,0,0,0],"sat":[-6,-12,-8,0,0,0,0,0],"lum":[6,12,4,0,0,0,0,0]}}"#),
        e("Portrait", "Warm Studio", #"{"contrast":10,"highlights":-20,"shadows":8,"temp":8,"vibrance":8,"texture":-8,"clarity":4,"vignetteAmount":-10}"#),
        e("Effects", "Dreamy Glow", #"{"glowAmount":45,"glowSize":55,"glowThreshold":45,"glowWarmth":20,"highlights":-10,"clarity":-8}"#),
        e("Effects", "Night Lights Starburst", #"{"starAmount":60,"starLength":45,"starPoints":8,"starAngle":20,"starThreshold":78,"glowAmount":20,"glowSize":30,"glowThreshold":70}"#),
        e("Detail", "Crisp Detail", #"{"texture":18,"clarity":10,"sharpenAmount":70,"sharpenRadius":1.0,"sharpenDetail":35,"sharpenMasking":20}"#),
        e("Detail", "Low-Light Clean-Up", #"{"shadows":20,"nrLuminance":35,"nrColor":50,"sharpenAmount":30,"sharpenMasking":40,"texture":-6}"#),
    ]

    private static func e(_ folder: String, _ name: String, _ json: String) -> BuiltinPreset {
        BuiltinPreset(id: "\(folder)/\(name)", folder: "Essentials / \(folder)", name: name, json: json)
    }

    /// Top-level categories, in display order.
    static let categoryOrder = ["Wedding", "Event", "Photo Shoot", "Video Shoot", "Essentials", "Imported"]
    /// "Wedding / Mehndi" → ("Wedding", "Mehndi"); "My Looks" → ("My Looks", nil)
    static func split(_ folder: String) -> (top: String, sub: String?) {
        let parts = folder.components(separatedBy: " / ")
        return parts.count > 1 ? (parts[0], parts.dropFirst().joined(separator: " / ")) : (folder, nil)
    }
    static func sortTops(_ tops: [String]) -> [String] {
        tops.sorted { a, b in
            let ia = categoryOrder.firstIndex(of: a) ?? 99, ib = categoryOrder.firstIndex(of: b) ?? 99
            return ia != ib ? ia < ib : a < b
        }
    }
    static func sortedUnique(_ xs: [String]) -> [String] {
        var seen = Set<String>(); return xs.filter { seen.insert($0).inserted }
    }

    static func p(_ folder: String, _ name: String, _ json: String) -> BuiltinPreset {
        BuiltinPreset(id: "\(folder)/\(name)", folder: folder, name: name, json: json)
    }

    static let curvePresets: [(String, [CurvePoint])] = [
        ("Linear", [CurvePoint(0, 0), CurvePoint(1, 1)]),
        ("Medium Contrast", [CurvePoint(0, 0), CurvePoint(0.25, 0.21), CurvePoint(0.5, 0.5), CurvePoint(0.75, 0.8), CurvePoint(1, 1)]),
        ("Strong Contrast", [CurvePoint(0, 0), CurvePoint(0.25, 0.17), CurvePoint(0.5, 0.5), CurvePoint(0.75, 0.85), CurvePoint(1, 1)]),
        ("Matte Fade", [CurvePoint(0, 0.09), CurvePoint(0.25, 0.25), CurvePoint(0.75, 0.77), CurvePoint(1, 0.95)]),
        ("Soft Film", [CurvePoint(0, 0.04), CurvePoint(0.3, 0.27), CurvePoint(0.7, 0.74), CurvePoint(1, 0.97)]),
    ]
}
