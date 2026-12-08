import Foundation
import AppKit

/// The photographer's own studio name and logo. Shown only on the app's screen (top bar, welcome screen);
/// never added to photos or exports. Kept in UserDefaults, the logo as a PNG next to the license file.
enum Branding {
    private static let d = UserDefaults.standard

    static var name: String {
        get { d.string(forKey: "brand.name") ?? "" }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "brand.name") }
    }
    static var tagline: String {
        get { d.string(forKey: "brand.tagline") ?? "" }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "brand.tagline") }
    }
    /// Whether the first-start question has been answered (saved or skipped).
    static var asked: Bool {
        get { d.bool(forKey: "brand.asked") }
        set { d.set(newValue, forKey: "brand.asked") }
    }
    /// The welcome screen at every start (on unless turned off).
    static var splashOn: Bool {
        get { d.object(forKey: "brand.splash") as? Bool ?? true }
        set { d.set(newValue, forKey: "brand.splash") }
    }

    static var logoURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Bildfang/brand-logo.png")
    }
    private static var cache: (Date, NSImage)?
    static func logo() -> NSImage? {
        guard let m = (try? FileManager.default.attributesOfItem(atPath: logoURL.path))?[.modificationDate] as? Date else { return nil }
        if let c = cache, c.0 == m { return c.1 }
        guard let img = NSImage(contentsOf: logoURL) else { return nil }
        cache = (m, img); return img
    }

    /// Copies a logo picture in, scaled to at most 512 px and stored as PNG (transparency kept).
    @discardableResult static func setLogo(from url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: 512,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        try? FileManager.default.createDirectory(at: logoURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try png.write(to: logoURL, options: .atomic) } catch { return false }
        cache = nil
        return true
    }
    static func removeLogo() { try? FileManager.default.removeItem(at: logoURL); cache = nil }

    /// Build-machine runs (tests, screenshots) never show the welcome screen or the question.
    static var automated: Bool { CommandLine.arguments.contains { $0.hasPrefix("-SBH") } }

    /// A different line each start, in turn.
    static func nextQuote() -> String {
        let i = d.integer(forKey: "brand.quoteIndex")
        d.set((i + 1) % quotes.count, forKey: "brand.quoteIndex")
        return quotes[i % quotes.count]
    }

    static let quotes = [
        "Every shoot is a story only you can tell.",
        "Light is free. What you do with it is your craft.",
        "The best photo of today hasn't been taken yet.",
        "Patience turns a good frame into a great one.",
        "Your eye is the one lens no one else owns.",
        "Small edits, done with care, make big memories.",
        "A couple trusted you with their day. Make it shine.",
        "Shoot with your heart, edit with your head.",
        "Great work is a thousand small decisions done well.",
        "Today's clients are tomorrow's referrals.",
        "Consistency builds a style. Style builds a name.",
        "Find the moment between the moments.",
        "Every photo you deliver is your business card.",
        "Calm hands, clear eyes, strong frames.",
        "You don't just take photos. You keep time.",
        "Work quietly. Let your gallery speak.",
        "The light changes. Your standards don't.",
        "One more careful look before you export.",
        "Done is good. Done beautifully is better.",
        "Memories fade. Your photographs won't.",
        "Be proud of the work only you could make.",
        "Strong brands are built one happy client at a time.",
        "Slow down. The best frame is often the next one.",
        "Make the ordinary look like it was meant to be remembered.",
    ]
}
