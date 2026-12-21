import SwiftUI
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Bildfang for iPhone: the Mac app's photo engine (RAW, AI Cull, AI masks, presets, export) with phone screens.
@main
struct BildfangMobileMain {
    static func main() {
        if CommandLine.arguments.contains("--enginetest") {
            setvbuf(stdout, nil, _IOLBF, 0)
            MainActor.assumeIsolated { EngineTest.run(photo: nil) }
        }
        BildfangMobileApp.main()
    }
}

struct BildfangMobileApp: App {
    @StateObject private var state = AppState()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            BRoot()
                .environmentObject(state)
                .preferredColorScheme(.dark)
                .task {
                    if CommandLine.arguments.contains("-SBHDemo") { await DemoPhotos.load(into: state) }
                    if let t = UserDefaults.standard.string(forKey: "BTab"), let tab = BTab(rawValue: t) { BRoot.prepare(state, tab) }
                }
        }
        .onChange(of: phase) { _, p in if p != .active { state.library?.saveNow() } }
    }
}

struct BRoot: View {
    @EnvironmentObject var state: AppState
    @AppStorage("BTab") private var tabRaw = BTab.library.rawValue
    var tab: BTab { BTab(rawValue: tabRaw) ?? .library }

    var body: some View {
        TabView(selection: $tabRaw) {
            ForEach(BTab.allCases) { t in
                NavigationStack {
                    ZStack {
                        BBackdrop(tab: t)
                        Color.black.opacity(0.25).ignoresSafeArea()
                        page(t)
                    }
                    .navigationTitle(t == .develop ? (state.active?.name ?? "Develop") : t.rawValue)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
                    .safeAreaInset(edge: .top, spacing: 0) { BStatus() }
                }
                .tabItem { Label(t.rawValue, systemImage: t.icon) }
                .tag(t.rawValue)
            }
        }
        .tint(B.accent)
        .onChange(of: tabRaw) { _, t in state.setModule(t == BTab.develop.rawValue ? .develop : .library) }
    }

    @ViewBuilder func page(_ t: BTab) -> some View {
        switch t {
        case .library: BLibraryTab(tabRaw: $tabRaw)
        case .cull: BCullTab()
        case .develop: BDevelopTab()
        case .export: BExportTab()
        case .more: BMoreTab()
        }
    }

    /// Opens a tab with something useful on screen (used for the build machine's screenshots).
    @MainActor static func prepare(_ s: AppState, _ t: BTab) {
        if s.activeID == nil, let first = s.visible.first { s.setActive(first.id) }
        UserDefaults.standard.set(t.rawValue, forKey: "BTab")
        s.setModule(t == .develop ? .develop : .library)
    }
}

/// Sample pictures for the build machine's screenshots (`-SBHDemo`): made on the phone, nothing downloaded.
enum DemoPhotos {
    @MainActor static func load(into s: AppState) async {
        guard let lib = s.library, lib.photos.isEmpty else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bildfang-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = CIContext()
        var urls: [URL] = []
        let scenes: [(String, Double, Double, Bool)] = [   // name, hue shift, brightness, blurred
            ("Mehndi 01", 0.0, 1.0, false), ("Mehndi 02", 0.0, 1.0, true), ("Baraat 01", 0.35, 0.95, false), ("Baraat 02", 0.35, 0.35, false),
            ("Nikah 01", 0.6, 1.05, false), ("Nikah 02", 0.6, 1.05, false), ("Walima 01", 0.85, 1.0, false), ("Walima 02", 0.15, 1.4, false)]
        for (i, sc) in scenes.enumerated() {
            let lin = CGColorSpace(name: CGColorSpace.sRGB)!
            func col(_ r: Double, _ g: Double, _ b: Double) -> CIColor { CIColor(red: r * sc.2, green: g * sc.2, blue: b * sc.2, alpha: 1, colorSpace: lin)! }
            var img = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: 1600),
                                                                      "inputColor0": col(0.12, 0.08, 0.06), "inputColor1": col(0.85, 0.7, 0.55)])!
                .outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 2400, height: 1600))
            for k in 0..<14 {
                let x = Double((k * 377 + i * 91) % 2200), y = Double((k * 211 + i * 53) % 1400), r = 40 + Double((k * 37) % 120)
                let c = CIImage(color: col(0.9 - Double(k % 3) * 0.25, 0.3 + Double(k % 4) * 0.15, 0.25 + Double(k % 5) * 0.12))
                    .cropped(to: CGRect(x: x, y: y, width: r * 2, height: r * 1.4))
                img = c.composited(over: img)
            }
            let face = CIImage(color: col(0.78, 0.55, 0.42)).cropped(to: CGRect(x: 1050, y: 700, width: 300, height: 380))
            img = face.composited(over: img)
            if let hue = CIFilter(name: "CIHueAdjust", parameters: [kCIInputImageKey: img, "inputAngle": sc.1 * 2 * .pi])?.outputImage { img = hue }
            if sc.3, let bl = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: img, "inputRadius": 9])?.outputImage { img = bl.cropped(to: CGRect(x: 0, y: 0, width: 2400, height: 1600)) }
            let u = dir.appendingPathComponent("\(sc.0).jpg")
            if let cg = ctx.createCGImage(img, from: CGRect(x: 0, y: 0, width: 2400, height: 1600)), let d = ImageFile.jpeg(cg, quality: 0.9) {
                try? d.write(to: u); urls.append(u)
            }
        }
        s.importURLs(urls, copy: true)
        for _ in 0..<100 where (s.library?.photos.count ?? 0) < urls.count { try? await Task.sleep(nanoseconds: 100_000_000) }
        if let first = s.visible.first { s.setActive(first.id) }
        if CommandLine.arguments.contains("-SBHDemoCull") {
            s.runCull(ids: s.photos.map(\.id), options: CullOptions())
            for _ in 0..<300 where s.cullProgress != nil || s.photos.contains(where: { $0.cull == nil }) { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
    }
}
