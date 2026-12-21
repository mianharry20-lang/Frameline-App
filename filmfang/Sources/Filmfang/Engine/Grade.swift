import Foundation

struct CurvePoint: Codable, Hashable { var x: Double; var y: Double }

/// A colour wheel: x/y move the colour (−1…1), master is the ring/slider under the wheel.
struct Wheel: Codable, Hashable {
    var x: Double = 0
    var y: Double = 0
    var master: Double = 0
    var isZero: Bool { x == 0 && y == 0 && master == 0 }
    /// Luma-neutral RGB push for the wheel's colour (sums to 0, so brightness does not change).
    var rgb: (Double, Double, Double) {
        let c = min(1, (x * x + y * y).squareRoot())
        if c == 0 { return (0, 0, 0) }
        let a = atan2(y, x)
        return (c * cos(a), c * cos(a - 2 * .pi / 3), c * cos(a + 2 * .pi / 3))
    }
    /// The colour shown at an angle on the wheel ring (same mapping as `rgb`).
    static func ringColor(_ angle: Double) -> (Double, Double, Double) {
        (0.5 + 0.5 * cos(angle), 0.5 + 0.5 * cos(angle - 2 * .pi / 3), 0.5 + 0.5 * cos(angle + 2 * .pi / 3))
    }
}

enum NodeKind: String, Codable { case correct, lut }

/// One correction node (applied in order, like a serial node chain).
struct GradeNode: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = "Corrector"
    var kind: NodeKind = .correct
    var enabled = true
    var lift = Wheel(), gamma = Wheel(), gain = Wheel(), offset = Wheel()
    var contrast: Double = 1        // 0…2
    var pivot: Double = 0.435
    var saturation: Double = 1      // 0…2
    var hue: Double = 0             // degrees
    var temp: Double = 0            // −100…100 (warmer +)
    var tint: Double = 0            // −100…100 (magenta +)
    var shadows: Double = 0         // −100…100
    var highlights: Double = 0      // −100…100
    var curveMaster: [CurvePoint] = []
    var curveR: [CurvePoint] = []
    var curveG: [CurvePoint] = []
    var curveB: [CurvePoint] = []
    var lutPath: String? = nil
    var lutMix: Double = 1

    var isIdentity: Bool {
        if !enabled { return true }
        if kind == .lut { return lutPath == nil || lutMix == 0 }
        return lift.isZero && gamma.isZero && gain.isZero && offset.isZero && contrast == 1 && saturation == 1
            && hue == 0 && temp == 0 && tint == 0 && shadows == 0 && highlights == 0
            && curveMaster.count < 2 && curveR.count < 2 && curveG.count < 2 && curveB.count < 2
    }
}

/// The whole colour treatment of a clip: input transform (log → Rec.709) + a chain of nodes.
struct Grade: Codable, Hashable {
    var inputOverride: ColorInput? = nil   // nil = use the media's (auto-detected) input
    var convertLog = true                  // turn log footage into normal Rec.709 before the nodes
    var exposure: Double = 0               // stops, applied in scene light for log footage
    var nodes: [GradeNode] = [GradeNode(name: "01")]
    var bypass = false

    func isIdentity(for input: ColorInput) -> Bool {
        if bypass { return true }
        let inputIdentity = !input.isLog || !convertLog
        return inputIdentity && exposure == 0 && nodes.allSatisfy(\.isIdentity)
    }
}

/// Ready-made looks (our own settings, not copies of anyone's LUTs).
enum Looks {
    static let all: [(String, (inout GradeNode) -> Void)] = [
        ("Clean Bright", { n in n.gain.master = 0.06; n.lift.master = 0.01; n.saturation = 1.08; n.contrast = 1.05 }),
        ("Warm Wedding", { n in n.temp = 14; n.gain = Wheel(x: 0.05, y: 0.08, master: 0.04); n.saturation = 1.05; n.contrast = 1.06 }),
        ("Teal & Orange", { n in n.lift = Wheel(x: -0.18, y: -0.10, master: 0); n.gain = Wheel(x: 0.10, y: 0.12, master: 0.02); n.saturation = 1.12; n.contrast = 1.12 }),
        ("Soft Film", { n in n.lift.master = 0.06; n.contrast = 0.9; n.saturation = 0.88; n.curveMaster = [.init(x: 0, y: 0.05), .init(x: 0.5, y: 0.5), .init(x: 1, y: 0.95)] }),
        ("Moody", { n in n.gamma.master = -0.12; n.saturation = 0.82; n.contrast = 1.18; n.lift = Wheel(x: -0.08, y: -0.06, master: 0) }),
        ("Golden Hour", { n in n.temp = 24; n.tint = 4; n.highlights = -10; n.saturation = 1.1; n.gain = Wheel(x: 0.06, y: 0.14, master: 0) }),
        ("Vintage Fade", { n in n.lift = Wheel(x: 0.04, y: 0.06, master: 0.08); n.saturation = 0.78; n.contrast = 0.92; n.temp = 8 }),
        ("Black & White", { n in n.saturation = 0; n.contrast = 1.15 }),
    ]
}

extension Grade {
    /// The same grade with the clip's automatic exposure added in front.
    func withBase(_ ev: Double) -> Grade { if ev == 0 { return self }; var g = self; g.exposure += ev; return g }
}
