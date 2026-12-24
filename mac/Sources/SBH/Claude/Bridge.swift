import Foundation
import Network
import Security

/// Where the running app tells the Claude connector how to reach it (port + one-time secret).
/// Folder and file are private to this Mac user (0700 / 0600).
enum BridgeFile {
    static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SBH", isDirectory: true)
    }
    static var url: URL { dir.appendingPathComponent("claude-bridge.json") }

    struct Info: Codable { var port: UInt16; var token: String; var pid: Int32 }

    static func write(_ info: Info) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        guard let d = try? JSONEncoder().encode(info) else { return }
        fm.createFile(atPath: url.path, contents: d, attributes: [.posixPermissions: 0o600])
    }
    static func read() -> Info? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Info.self, from: d)
    }
    static func remove() { try? FileManager.default.removeItem(at: url) }
}

/// The pairing between this licensed copy of Bildfang and the Claude app on this Mac. Made when the customer clicks
/// Connect (only possible with an activated license), kept in this Mac's Keychain together with the license number.
/// The connector entry in Claude's settings carries the same pairing key: a copied settings file, another Mac, a
/// trial or a different license cannot use it.
enum ClaudePairing {
    private static let service = "com.shotbyharis.bildfang.claude-pairing"
    private static let account = "pairing"

    static func stored() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    /// A new pairing key for this license ("serial-random").
    @discardableResult static func create(serial: UInt32) -> String {
        remove()
        var b = [UInt8](repeating: 0, count: 24)
        if SecRandomCopyBytes(kSecRandomDefault, b.count, &b) != errSecSuccess { b = (0..<24).map { _ in UInt8.random(in: 0...255) } }
        let key = "\(serial)-" + b.map { String(format: "%02x", $0) }.joined()
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: account, kSecValueData as String: Data(key.utf8),
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(add as CFDictionary, nil)
        return key
    }
    static func remove() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] as CFDictionary)
    }
    /// The key Claude's connector presented matches this Mac's pairing, made for the license that is active now.
    static func valid(_ given: String?, serial: UInt32?) -> Bool {
        guard let given, let serial, let mine = stored(), mine.hasPrefix("\(serial)-") else { return false }
        return ClaudeBridge.same(given, mine)
    }
}

/// Small local server inside the app. Only accepts connections from this Mac (127.0.0.1) that know the secret.
/// The Claude connector (`SBH --mcp`, started by the Claude desktop app) forwards Claude's tool calls here.
@MainActor
final class ClaudeBridge {
    static let shared = ClaudeBridge()
    private var listener: NWListener?
    private let token: String = {
        var b = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, b.count, &b) != errSecSuccess { b = (0..<32).map { _ in UInt8.random(in: 0...255) } }
        return b.map { String(format: "%02x", $0) }.joined()
    }()
    weak var state: AppState?

    func start(state: AppState) {
        self.state = state
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        params.acceptLocalOnly = true
        guard let l = try? NWListener(using: params) else { return }
        l.newConnectionHandler = { [weak self] c in
            Task { @MainActor in self?.serve(c) }
        }
        l.stateUpdateHandler = { [weak self] st in
            if case .ready = st {
                Task { @MainActor in
                    guard let self, let p = self.listener?.port?.rawValue else { return }
                    BridgeFile.write(.init(port: p, token: self.token, pid: ProcessInfo.processInfo.processIdentifier))
                }
            }
        }
        l.start(queue: .main)
        listener = l
    }

    func stop() {
        listener?.cancel(); listener = nil
        if BridgeFile.read()?.pid == ProcessInfo.processInfo.processIdentifier { BridgeFile.remove() }
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            Task { @MainActor in
                guard let self else { c.cancel(); return }
                var buf = buffer
                if let data { buf.append(data) }
                if buf.count > 8 << 20 || err != nil { c.cancel(); return }
                if let nl = buf.firstIndex(of: 10) {
                    await self.handle(Data(buf[..<nl]), c)
                } else if done {
                    c.cancel()
                } else {
                    self.receive(c, buffer: buf)
                }
            }
        }
    }

    /// Constant-time comparison, so the secret cannot be guessed from response times.
    nonisolated static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var d: UInt8 = 0
        for i in 0..<x.count { d |= x[i] ^ y[i] }
        return d == 0
    }

    private func handle(_ line: Data, _ c: NWConnection) async {
        var reply: [String: Any]
        if let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
           let t = req["token"] as? String, Self.same(t, token), let tool = req["tool"] as? String, let state {
            // only the licensed customer's own copy, paired on this Mac, answers Claude
            let (lic, info) = LicenseStore.current()
            if lic != .valid {
                reply = ["content": [["type": "text", "text": "Claude works with an activated Bildfang license only. Activate Bildfang with your license key, then click Connect in Bildfang → Edit with Claude."]], "isError": true]
            } else if !ClaudePairing.valid(req["pair"] as? String, serial: info?.serial) {
                reply = ["content": [["type": "text", "text": "This Claude app is not paired with this copy of Bildfang. In Bildfang open Edit with Claude and click Connect, then restart Claude."]], "isError": true]
            } else {
                let r = await state.claudeTool(tool, req["args"] as? [String: Any] ?? [:])
                reply = ["content": r.content, "isError": r.isError]
            }
        } else {
            reply = ["content": [["type": "text", "text": "Bildfang refused the request (bad or missing secret)."]], "isError": true]
        }
        var out = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
        out.append(10)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
