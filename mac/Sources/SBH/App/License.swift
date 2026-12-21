import Foundation
import CryptoKit
#if os(macOS)
import IOKit
#else
import UIKit
#endif

/// Bildfang licensing, the same on Mac and Windows.
///
/// A product key (fixed; only its hash is in the app) and a license key made by Haris's private key
/// generator. The license key is an ECDSA P-256 signature over the product key, a serial number, an
/// optional last day, the platforms and this Mac's id. The app only holds the public key: it can check a
/// license, but nobody can make one from it. A license made for one Mac does not work on another.
/// Everything is checked offline; nothing about the user or their clients is ever sent anywhere.
enum License {
    enum State: Equatable { case valid, missing, wrongProductKey, badKey, otherComputer, otherPlatform, expired, clockBack }
    struct Info { var serial: UInt32; var expires: Date?; var platforms: UInt8 }

    // The public half of the signing key. The private half never leaves Haris's key generator.
    static let publicKeyB64 = "BKAAAN3wVFoL1JLQpNdNjMPTm9xEneHrx78WHcCNiidCMMTOVfCb+SIYZqJvDMsHPTom4jhYWBebneeCk4h9sls="
    // SHA-256 of "FRAMELINE-PRODUCT-v1|" + the product key; the key itself is not stored in the app.
    static let productHash = "c8ac4fbc083b969db5f6a9eb065796eb5610de9f210c484cbbd0f1572d243192"

    static let platformMac: UInt8 = 1, platformWindows: UInt8 = 2
    /// The order page of the Bildfang website (e.g. "https://bildfang.pk/"). When set, the activation screen
    /// shows a Buy button that opens it with this Mac's ID already filled in. Empty: no Buy button.
    static let storeURL = ""
    static func buyLink(_ computerID: String) -> URL? {
        guard !storeURL.isEmpty else { return nil }
        var base = storeURL; while base.hasSuffix("/") { base.removeLast() }
        let id = computerID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? computerID
        return URL(string: base + "/?cid=" + id + "#buy")
    }

    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let epoch = Date(timeIntervalSince1970: 1_704_067_200)   // 2024-01-01 UTC

    // MARK: product key
    static func normalizeProduct(_ s: String) -> String {
        var raw = String(s.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        if raw.hasPrefix("BILD") { raw.removeFirst(4) }
        raw = String(raw.map { c -> Character in switch c { case "O": return "0"; case "I", "L": return "1"; case "U": return "V"; default: return c } })
        guard raw.count == 20 else { return "BILD-" + raw }
        let a = Array(raw)
        return "BILD-" + stride(from: 0, to: 20, by: 5).map { String(a[$0..<$0 + 5]) }.joined(separator: "-")
    }
    static func productKeyOK(_ key: String, hash: String = productHash) -> Bool {
        let h = SHA256.hash(data: Data(("FRAMELINE-PRODUCT-v1|" + normalizeProduct(key)).utf8))
        let hex = h.map { String(format: "%02x", $0) }.joined()
        guard hex.count == hash.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(hex.utf8, hash.utf8) { diff |= a ^ b }
        return diff == 0
    }

    // MARK: computer id
    static func machineHash(_ raw: String) -> [UInt8] {
        Array(SHA256.hash(data: Data(("FRAMELINE-MACHINE-v1|" + raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()).utf8)).prefix(10))
    }
    /// The Mac's hardware UUID (the same one System Information shows). Not secret, never sent anywhere.
    static func rawMachineID() -> String {
        #if os(iOS)
        return MainActor.assumeIsolated { UIDevice.current.identifierForVendor?.uuidString } ?? "iphone"
        #else
        let service = IOServiceGetMatchingService(0, IOServiceMatching("IOPlatformExpertDevice"))
        defer { if service != 0 { IOObjectRelease(service) } }
        if service != 0, let v = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String, v.count > 8 {
            return v
        }
        return Host.current().localizedName ?? "mac"
        #endif
    }
    static func thisMachine() -> [UInt8] { machineHash(rawMachineID()) }
    static func computerID(_ m: [UInt8]) -> String { group(base32(m), 4) }

    // MARK: license key
    static func check(product: String?, license: String?, machine: [UInt8], platform: UInt8, now: Date = Date(),
                      publicKey: String = publicKeyB64, productHash ph: String = productHash) -> (State, Info?) {
        guard let product, let license, !product.trimmingCharacters(in: .whitespaces).isEmpty, !license.trimmingCharacters(in: .whitespaces).isEmpty else { return (.missing, nil) }
        guard productKeyOK(product, hash: ph) else { return (.wrongProductKey, nil) }
        guard let bytes = fromBase32(license), bytes.count == 18 + 64, bytes[0] == 1 else { return (.badKey, nil) }
        let payload = Array(bytes[0..<18]), sig = Array(bytes[18...])
        let msg = Data(("FRAMELINE-LICENSE-v1|" + normalizeProduct(product) + "|").utf8) + Data(payload)
        guard let q = Data(base64Encoded: publicKey),
              let key = try? P256.Signing.PublicKey(x963Representation: q),
              let s = try? P256.Signing.ECDSASignature(rawRepresentation: Data(sig)),
              key.isValidSignature(s, for: msg) else { return (.badKey, nil) }
        let serial = UInt32(payload[1]) << 24 | UInt32(payload[2]) << 16 | UInt32(payload[3]) << 8 | UInt32(payload[4])
        let lastDay = Int(payload[5]) << 8 | Int(payload[6])
        let expires = lastDay == 0 ? nil : epoch.addingTimeInterval(Double(lastDay) * 86400)
        let info = Info(serial: serial, expires: expires, platforms: payload[7])
        var diff: UInt8 = 0
        for (a, b) in zip(payload[8..<18], machine) { diff |= a ^ b }
        guard machine.count == 10, diff == 0 else { return (.otherComputer, info) }
        guard payload[7] & platform != 0 else { return (.otherPlatform, info) }
        if let e = expires, now >= e.addingTimeInterval(86400) { return (.expired, info) }
        return (.valid, info)
    }

    static func dayNumber(_ d: Date = Date()) -> Int { Int(floor(d.timeIntervalSince(epoch) / 86400)) }

    static func message(_ s: State) -> String {
        switch s {
        case .valid: return "Bildfang is activated."
        case .missing: return "Enter your product key and license key."
        case .wrongProductKey: return "That product key is not right."
        case .badKey: return "That license key is not valid for Bildfang. Check that it was copied completely."
        case .otherComputer: return "This license key was made for another computer. Send Haris the Computer ID shown here."
        case .otherPlatform: return "This license key is not for Mac."
        case .expired: return "This license has ended. Ask Haris for a new license key."
        case .clockBack: return "The Mac's date looks wrong. Set the correct date and time, then open Bildfang again."
        }
    }

    // MARK: Crockford base32
    static func base32(_ data: [UInt8]) -> String {
        var out = "", buffer = 0, bits = 0
        for b in data {
            buffer = (buffer << 8) | Int(b); bits += 8
            while bits >= 5 { out.append(alphabet[(buffer >> (bits - 5)) & 31]); bits -= 5 }
            buffer &= 0xFF
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return out
    }
    static func fromBase32(_ s: String) -> [UInt8]? {
        var out: [UInt8] = [], buffer = 0, bits = 0
        for c0 in s.uppercased() {
            if c0 == "-" || c0.isWhitespace { continue }
            let c: Character = c0 == "O" ? "0" : (c0 == "I" || c0 == "L") ? "1" : c0 == "U" ? "V" : c0
            guard let v = alphabet.firstIndex(of: c) else { return nil }
            buffer = ((buffer << 5) | v) & 0xFFFF; bits += 5
            if bits >= 8 { out.append(UInt8((buffer >> (bits - 8)) & 0xFF)); bits -= 8 }
            if out.count > 200 { return nil }
        }
        return out
    }
    static func group(_ s: String, _ n: Int) -> String {
        let a = Array(s)
        return stride(from: 0, to: a.count, by: n).map { String(a[$0..<min($0 + n, a.count)]) }.joined(separator: "-")
    }

    // MARK: reading keys out of a pasted message
    /// Finds the product key and the license key in any pasted text, such as the whole email from Haris,
    /// so a customer never has to pick the keys out by hand. Either part is nil when it is not in the text.
    /// When the text holds several license keys (one email for two computers), the first one `accept`
    /// takes is chosen, so each computer picks its own key.
    static func extractKeys(_ text: String, accept: ((String, String) -> Bool)? = nil) -> (product: String?, license: String?) {
        var t = text
        var product: String?
        let productRx = try! NSRegularExpression(pattern: #"\bBILD(?!FANG)[\s-]*([0-9A-Z]{5})[\s-]*([0-9A-Z]{5})[\s-]*([0-9A-Z]{5})[\s-]*([0-9A-Z]{5})"#, options: .caseInsensitive)
        if let m = productRx.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) {
            product = normalizeProduct(String(t[r]))
            t.replaceSubrange(r, with: " ")
        }
        let licenseRx = try! NSRegularExpression(pattern: #"[0-9A-Z]{6}(?:[ \t]*-\s*[0-9A-Z]{1,6}){12,}"#, options: .caseInsensitive)
        let found = licenseRx.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m -> String? in
            guard let r = Range(m.range, in: t) else { return nil }
            return group(String(t[r].uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }), 6)
        }
        var license: String?
        if let accept, let product { license = found.first { accept(product, $0) } }
        if license == nil { license = found.max { $0.count < $1.count } }
        return (product, license)
    }
}

/// Where the activation is kept: ~/Library/Application Support/Bildfang/license.txt (owner-only).
enum LicenseStore {
    static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Bildfang/license.txt")
    }
    static func load() -> (product: String?, license: String?, lastDay: Int) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), (attrs[.size] as? Int ?? 0) < 4096,
              let t = try? String(contentsOf: url, encoding: .utf8) else { return (nil, nil, 0) }
        let l = t.components(separatedBy: "\n")
        return (l.count > 0 ? l[0] : nil, l.count > 1 ? l[1] : nil, l.count > 2 ? Int(l[2]) ?? 0 : 0)
    }
    static func save(product: String, license: String, lastDay: Int) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let text = [License.normalizeProduct(product), license.trimmingCharacters(in: .whitespacesAndNewlines), String(lastDay)].joined(separator: "\n")
        try? Data(text.utf8).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    /// The saved activation, checked for this Mac. A date more than two days before the last day Bildfang
    /// was used means the clock was turned back (to stretch a time-limited license).
    static func current() -> (License.State, License.Info?) {
        let s = load()
        let r = License.check(product: s.product, license: s.license, machine: License.thisMachine(), platform: License.platformMac)
        guard r.0 == .valid else { return r }
        let today = License.dayNumber()
        if r.1?.expires != nil && today < s.lastDay - 2 { return (.clockBack, r.1) }
        if today > s.lastDay, let p = s.product, let l = s.license { save(product: p, license: l, lastDay: today) }
        return r
    }
    static func activate(product: String, license: String) -> (License.State, License.Info?) {
        let r = License.check(product: product, license: license, machine: License.thisMachine(), platform: License.platformMac)
        if r.0 == .valid { save(product: product, license: license, lastDay: License.dayNumber()) }
        return r
    }
}
