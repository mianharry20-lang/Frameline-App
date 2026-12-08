import Foundation
import CryptoKit
import AppKit
import CoreImage

/// The free trial, the same as on Windows: Frameline runs fully for 7 days from the first start, then asks for
/// the keys. Works offline. The first-start day is written in several places, each sealed with this Mac's id,
/// so copying a record from another Mac, editing it or deleting one copy does not restart the trial, and setting
/// the clock back ends it. The earliest start found wins.
enum Trial {
    static let days = 7
    enum Phase: Equatable { case active, ended }
    struct Status: Equatable { var phase: Phase; var daysLeft: Int; var startDay: Int; var clockBack: Bool }

    struct Slot { let read: () -> String?; let write: (String) -> Void }

    private static func key(_ machine: [UInt8]) -> SymmetricKey {
        let hex = machine.map { String(format: "%02X", $0) }.joined()
        return SymmetricKey(data: SHA256.hash(data: Data(("FRAMELINE-TRIAL-KEY-v1|" + hex).utf8)))
    }
    private static func seal(_ machine: [UInt8], _ start: Int, _ last: Int) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("v1|\(start)|\(last)".utf8), using: key(machine))
        return String(mac.map { String(format: "%02x", $0) }.joined().prefix(32))
    }
    static func encode(_ machine: [UInt8], start: Int, last: Int) -> String { "v1.\(start).\(last).\(seal(machine, start, last))" }
    static func decode(_ record: String?, _ machine: [UInt8]) -> (start: Int, last: Int)? {
        let p = (record ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 4, p[0] == "v1", let s = Int(p[1]), let l = Int(p[2]) else { return nil }
        let want = Array(seal(machine, s, l).utf8), got = Array(p[3].utf8)
        guard want.count == got.count else { return nil }
        var diff: UInt8 = 0
        for i in 0..<want.count { diff |= want[i] ^ got[i] }
        return diff == 0 ? (s, l) : nil
    }

    /// Reads every slot, works out the trial, and writes the up-to-date record back to all of them.
    static func check(_ slots: [Slot], machine: [UInt8], now: Date = Date()) -> Status {
        let today = License.dayNumber(now)
        var start: Int?, last = Int.min, damaged = false
        for slot in slots {
            guard let v = slot.read(), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            guard let d = decode(v, machine) else { damaged = true; continue }
            start = min(start ?? d.start, d.start); last = max(last, d.last)
        }
        // a record that was edited or copied from another Mac, and no good one: the trial is over
        if start == nil && damaged { return Status(phase: .ended, daysLeft: 0, startDay: today - days, clockBack: false) }
        let s = start ?? today
        if start == nil { last = today }
        let clockBack = today < last - 1
        let record = encode(machine, start: s, last: max(last, today))
        for slot in slots { slot.write(record) }
        let left = days - (today - s)
        if clockBack || left <= 0 { return Status(phase: .ended, daysLeft: 0, startDay: s, clockBack: clockBack) }
        return Status(phase: .active, daysLeft: min(days, left), startDay: s, clockBack: false)
    }

    static func fileSlot(_ url: URL) -> Slot {
        Slot(read: { try? String(contentsOf: url, encoding: .utf8) },
             write: { v in
                 if (try? String(contentsOf: url, encoding: .utf8)) == v { return }
                 try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                 try? v.write(to: url, atomically: true, encoding: .utf8)
             })
    }

    /// The places this Mac keeps the trial record: two files and the app's preferences.
    static var slots: [Slot] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return [
            fileSlot(support.appendingPathComponent("Frameline/trial.dat")),
            fileSlot(support.appendingPathComponent(".frameline-state")),
            Slot(read: { UserDefaults.standard.string(forKey: "fl.t") }, write: { UserDefaults.standard.set($0, forKey: "fl.t") }),
        ]
    }

    static func current() -> Status { check(slots, machine: License.thisMachine()) }

    static func message(_ t: Status) -> String {
        if t.phase == .active { return t.daysLeft == 1 ? "Free trial: last day" : "Free trial: \(t.daysLeft) days left" }
        return t.clockBack ? "Your free trial has ended (the Mac's date was set back)."
                           : "Your 7-day free trial has ended. Buy Frameline to keep using it: your photos and edits are all kept."
    }

    /// A QR code of the buy link, so the order can be finished on a phone.
    static func qrCode(_ text: String) -> NSImage? {
        guard !text.isEmpty, let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: img.extent.width / 2, height: img.extent.height / 2))
    }
}
