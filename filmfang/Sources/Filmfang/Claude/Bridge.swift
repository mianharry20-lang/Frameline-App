import Foundation
import Network
import Security

/// Where the running app tells the Claude connector how to reach it (port + one-time secret).
/// Folder and file are private to this Mac user (0700 / 0600).
enum BridgeFile {
    static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Filmfang", isDirectory: true)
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

/// Small local server inside the app. Only accepts connections from this Mac (127.0.0.1) that know the secret.
/// The Claude connector (`Filmfang --mcp`, started by the Claude desktop app) forwards Claude's tool calls here.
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
            let r = await state.claudeTool(tool, req["args"] as? [String: Any] ?? [:])
            reply = ["content": r.content, "isError": r.isError]
        } else {
            reply = ["content": [["type": "text", "text": "Filmfang refused the request (bad or missing secret)."]], "isError": true]
        }
        var out = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
        out.append(10)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}
