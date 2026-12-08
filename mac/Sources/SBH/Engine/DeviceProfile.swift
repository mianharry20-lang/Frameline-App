import Foundation
import Metal

/// What this Mac can take, read once at start and kept up to date while the app runs.
///
/// A MacBook Air has no fan: when it gets warm it slows itself down, and an app that keeps every core and the
/// whole GPU busy can then make the Mac's own screen stutter or freeze. A MacBook Pro / Mac Studio with more
/// memory, more cores and a fan can safely do more at once. Bildfang reads the machine and sets its own limits:
///  • how many photos are analysed at the same time (AI Culling, thumbnails),
///  • how big the quick preview and the cached thumbnails are,
///  • how big a full-size render for the screen may be.
/// When the Mac gets hot, switches to Low Power Mode or runs short of memory, the limits drop at once and
/// come back when it recovers.
final class DeviceProfile: @unchecked Sendable {
    static let shared = DeviceProfile()

    enum Tier: Int, Comparable {
        case light = 0, standard = 1, pro = 2
        static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
        var title: String { ["Light", "Balanced", "Full power"][rawValue] }
    }
    enum Mode: String, CaseIterable {
        case auto = "Automatic", cool = "Cool & Quiet", full = "Full Speed"
    }

    let model: String           // e.g. "Mac16,13"
    let chip: String            // e.g. "Apple M4"
    let ramGB: Double
    let cores: Int
    let perfCores: Int
    let gpu: String
    let fanless: Bool           // MacBook Air (and the 12-inch MacBook): no fan
    let hardwareTier: Tier

    private let lock = NSLock()
    private var pressureUntil = Date.distantPast
    private var pressureSource: DispatchSourceMemoryPressure?
    /// Called (on the main thread) when memory runs short, so caches can be emptied.
    var onMemoryPressure: [() -> Void] = []

    var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: "perf.mode") ?? "") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "perf.mode") }
    }

    private init() {
        func sys(_ name: String) -> String {
            var n = 0
            guard sysctlbyname(name, nil, &n, nil, 0) == 0, n > 0 else { return "" }
            var b = [CChar](repeating: 0, count: n)
            guard sysctlbyname(name, &b, &n, nil, 0) == 0 else { return "" }
            return String(cString: b)
        }
        func sysInt(_ name: String) -> Int {
            var v: Int64 = 0, n = MemoryLayout<Int64>.size
            return sysctlbyname(name, &v, &n, nil, 0) == 0 ? Int(v) : 0
        }
        model = sys("hw.model")
        chip = sys("machdep.cpu.brand_string")
        ramGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        cores = ProcessInfo.processInfo.activeProcessorCount
        let p = sysInt("hw.perflevel0.physicalcpu")
        perfCores = p > 0 ? p : max(1, cores / 2)
        gpu = MTLCreateSystemDefaultDevice()?.name ?? "unknown"
        fanless = DeviceProfile.isFanless(model)
        hardwareTier = DeviceProfile.tier(ram: ramGB, perfCores: perfCores, fanless: fanless, chip: chip)
        watchMemory()
    }

    /// Apple silicon MacBook Air model identifiers (M1 … M4) and older fanless MacBooks.
    static func isFanless(_ model: String) -> Bool {
        if model.hasPrefix("MacBookAir") || model.hasPrefix("MacBook8") || model.hasPrefix("MacBook9") || model.hasPrefix("MacBook10") { return true }
        let air: Set<String> = ["Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13", "Mac16,12", "Mac16,13"]
        return air.contains(model)
    }

    static func tier(ram: Double, perfCores: Int, fanless: Bool, chip: String) -> Tier {
        if ram < 12 { return .light }                                    // 8 GB Macs
        let bigChip = chip.contains("Pro") || chip.contains("Max") || chip.contains("Ultra")
        if !fanless && ram >= 18 && (bigChip || perfCores >= 6) { return .pro }
        return .standard
    }

    // MARK: live state
    var thermal: ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }
    var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    var memoryShort: Bool { lock.lock(); defer { lock.unlock() }; return Date() < pressureUntil }

    /// The tier to work at right now.
    var tier: Tier {
        var t = hardwareTier
        switch mode {
        case .cool: t = .light
        case .full: t = max(t, .standard)
        case .auto: break
        }
        if mode != .full {
            if lowPower { t = min(t, .standard) }
            if thermal == .fair && fanless { t = min(t, .standard) }
        }
        // these always apply, even at Full Speed: they protect the Mac itself
        if thermal == .serious || thermal == .critical || memoryShort { t = .light }
        return t
    }

    // MARK: budgets
    /// Photos analysed at the same time in long background jobs (AI Culling).
    var maxWorkers: Int {
        switch hardwareTier {
        case .light: return 2
        case .standard: return fanless ? 3 : 4
        case .pro: return max(4, min(8, perfCores))
        }
    }
    /// How many of those may run right now (drops when the Mac is hot or short of memory).
    var workersNow: Int {
        if thermal == .critical { return 1 }
        switch tier {
        case .light: return thermal == .serious || memoryShort ? 1 : 2
        case .standard: return min(maxWorkers, fanless ? 3 : 4)
        case .pro: return maxWorkers
        }
    }
    /// Thumbnails decoded at the same time.
    var thumbDecoders: Int { hardwareTier == .pro ? max(3, min(6, perfCores / 2)) : 2 }
    /// Long side of the quick preview used in Develop.
    var proxyPixels: Int { [2048, 2560, 3072][hardwareTier.rawValue] }
    /// Memory for thumbnails kept in RAM.
    var thumbCacheBytes: Int { [96, 200, 400][hardwareTier.rawValue] << 20 }
    /// Largest picture (long side) rendered at once for the screen when zoomed in; nil = no limit.
    var fullRenderLong: Double? {
        switch tier {
        case .light: return 6000
        case .standard: return ramGB >= 15 ? 9000 : 7000
        case .pro: return nil
        }
    }

    var summary: String {
        let kind = fanless ? "MacBook Air (no fan)" : "Mac with a fan"
        var s = "\(chip.isEmpty ? model : chip) · \(Int(ramGB.rounded())) GB memory · \(cores) cores · \(kind)\n"
        s += "Bildfang works in \(tier.title) mode (this Mac: \(hardwareTier.title)); setting: \(mode.rawValue)."
        if thermal == .serious || thermal == .critical { s += "\nThe Mac is hot: background work is slowed down until it cools." }
        else if thermal == .fair && fanless { s += "\nThe Mac is warm: background work is a little slower." }
        if lowPower { s += "\nLow Power Mode is on." }
        if memoryShort { s += "\nMemory is short: caches were emptied and background work is slowed." }
        s += "\nAI Culling: \(workersNow) photos at a time · preview \(proxyPixels) px"
        return s
    }

    private func watchMemory() {
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.pressureUntil = Date().addingTimeInterval(90); self.lock.unlock()
            for f in self.onMemoryPressure { f() }
        }
        src.resume()
        pressureSource = src
    }
}
