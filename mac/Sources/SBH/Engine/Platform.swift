import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// The engine runs on the Mac and on iPhone: pictures it hands to the UI are NSImage on the Mac, UIImage on iPhone.
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
extension NSImage {
    static func from(_ cg: CGImage, size: CGSize? = nil) -> NSImage { NSImage(cgImage: cg, size: size ?? CGSize(width: cg.width, height: cg.height)) }
    static func load(_ url: URL) -> NSImage? { NSImage(contentsOf: url) }
    var pixelCount: Int { representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? Int(size.width * size.height) }
    var cgImageValue: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
#else
import UIKit
typealias PlatformImage = UIImage
extension UIImage {
    /// `size` is the display size in points; the picture keeps all its pixels.
    static func from(_ cg: CGImage, size: CGSize? = nil) -> UIImage {
        let scale = size.map { max(1, CGFloat(cg.width) / max(1, $0.width)) } ?? 1
        return UIImage(cgImage: cg, scale: scale, orientation: .up)
    }
    static func load(_ url: URL) -> UIImage? { UIImage(contentsOfFile: url.path) }
    var pixelCount: Int { Int(size.width * scale * size.height * scale) }
    var cgImageValue: CGImage? { cgImage }
}
#endif

enum ImageFile {
    /// JPEG bytes of a CGImage (works on Mac and iPhone).
    static func jpeg(_ cg: CGImage, quality: Double = 0.8) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }
    static func png(_ cg: CGImage) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, cg, nil)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }
}
