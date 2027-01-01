import Foundation

/// Picks the escape codes meant for the server out of a program's output.
/// Everything still goes to the screen; this only listens. A code may arrive
/// in pieces.
public struct OSCScanner {
    private enum State { case text, escape, body, bodyEscape, skip, skipEscape }
    private var state = State.text
    private var body: [UInt8] = []
    static let limit = 1 << 16
    private static let wanted = ["7501;", "7577;"].map { Array($0.utf8) }
    public init() {}

    /// The bodies of the codes that ended in `bytes`, number first.
    public mutating func push(_ bytes: UnsafeRawBufferPointer) -> [String] {
        var found: [String] = [], i = 0
        while i < bytes.count {
            // Nearly all output is text; get past it at memory speed.
            if state == .text {
                guard let p = memchr(bytes.baseAddress! + i, 0x1B, bytes.count - i) else { break }
                i = UnsafeRawPointer(p) - bytes.baseAddress! + 1
                state = .escape
                continue
            }
            let b = bytes[i]
            i += 1
            switch state {
            case .text: break
            case .escape:
                body = []
                state = b == 0x5D ? .body : b == 0x1B ? .escape : .text
            case .body, .skip:
                if b == 0x07 { end(&found) }
                else if b == 0x1B { state = state == .body ? .bodyEscape : .skipEscape }
                else if b == 0x18 || b == 0x1A { state = .text }
                else if state == .body {
                    body.append(b)
                    let n = body.count
                    if n > Self.limit || (n <= 5 && !Self.wanted.contains { $0.prefix(n).elementsEqual(body) }) { state = .skip }
                }
            case .bodyEscape, .skipEscape:
                if b == 0x5C { if state == .bodyEscape { end(&found) } else { state = .text } }
                else { state = b == 0x5D ? .body : .text; body = [] }
            }
        }
        return found
    }
    private mutating func end(_ found: inout [String]) {
        if state == .body || state == .bodyEscape, body.count >= 5, let s = String(bytes: body, encoding: .utf8) { found.append(s) }
        state = .text
        body = []
    }
}

/// `key=value` pairs with `:` between, as both protocols write them.
private func pairs(_ s: Substring, strict: Bool) -> [(String, String)]? {
    var all: [(String, String)] = []
    for part in s.split(separator: ":", omittingEmptySubsequences: false) {
        guard let eq = part.firstIndex(of: "=") else { if strict { return nil }; continue }
        var k = String(part[..<eq]), v = String(part[part.index(after: eq)...])
        if !strict { k = k.trimmingCharacters(in: .whitespaces); v = v.trimmingCharacters(in: .whitespaces) }
        guard !k.isEmpty, k.utf8.allSatisfy({ 0x61...0x7A ~= $0 }),
              v.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || "_.,+/=-".utf8.contains($0) })
        else { if strict { return nil }; continue }
        all.append((k, v))
    }
    return all
}

/// Base64 of one line of plain text, or nil.
private func plain(_ s: String) -> String? {
    let bare = s.trimmingCharacters(in: ["="])
    guard bare.utf8.count % 4 != 1,
          let d = Data(base64Encoded: bare + String(repeating: "=", count: (4 - bare.utf8.count % 4) % 4)),
          let t = String(data: d, encoding: .utf8),
          !t.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }) else { return nil }
    return t
}

/// What the programs in a terminal say they are doing: the Program Status
/// Protocol (OSC 7501), one record for each `id`.
public struct ProgramStatus: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case idle, working, done, blocked, error }
    public struct Record: Codable, Equatable, Sendable {
        public var state: State
        public var app: String?, title: String?, message: String?, kind: String?
        public var progress: Int?
    }
    public private(set) var records: [String: Record] = [:]
    public static let answer = "\u{1b}]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\u{1b}\\"
    public init() {}

    /// Takes the part after `7501;`. Whether anything changed.
    public mutating func take(_ body: Substring) -> Bool {
        guard body.utf8.count <= 4096, let all = pairs(body, strict: false) else { return false }
        let p = Dictionary(all, uniquingKeysWith: { $1 })
        let id = p["id"] ?? ""
        if p["id"] != nil {
            let parts = id.split(separator: "/", omittingEmptySubsequences: false)
            guard id.utf8.count <= 256, parts.allSatisfy({ (1...32).contains($0.utf8.count) && $0.utf8.allSatisfy { $0 != 0x2C && $0 != 0x3D } }) else { return false }
        }
        let before = records
        if p["state"] == "clear" {
            records = id.isEmpty ? [:] : records.filter { $0.key != id && !$0.key.hasPrefix(id + "/") }
            return records != before
        }
        guard let state = p["state"].flatMap(State.init) else { return false }
        var r = Record(state: state)
        if let m = p["msg"] { guard m.utf8.count <= 2732, let t = plain(m) else { return false }; r.message = t }
        if let m = p["title"] { guard m.utf8.count <= 256, let t = plain(m) else { return false }; r.title = t }
        r.app = p["app"].flatMap { (1...32).contains($0.utf8.count) && !$0.contains(",") && !$0.contains("/") && !$0.contains("=") ? $0 : nil }
        if state == .blocked { r.kind = p["kind"].flatMap { ["permission", "question", "auth"].contains($0) ? $0 : nil } }
        if state == .working || state == .blocked { r.progress = p["progress"].flatMap { Int($0) }.flatMap { (0...100).contains($0) ? $0 : nil } }
        guard records[id] != nil || records.count < 64 else { return false }
        records[id] = r
        return records != before
    }

    /// The program ended, or the prompt is back: only what is there to be
    /// looked at stays.
    public mutating func programEnded() -> Bool {
        let before = records.count
        records = records.filter { $0.value.state == .done || $0.value.state == .error }
        return records.count != before
    }
    public mutating func reset() { records = [:] }

    /// Claude Code says that it works for as long as a command it has started runs,
    /// in the words of its status line: "1 shell still running". A server never ends,
    /// and its turn is over. With agents of its own at work it goes on by itself.
    private static func isLeftRunning(_ r: Record) -> Bool {
        guard r.app == "claude-code", r.state == .working, let m = r.message, m.hasSuffix(" still running") else { return false }
        return !["agent", "teammate", "workflow"].contains { m.contains($0) }
    }

    /// The one to show for the whole terminal: who needs the user first.
    public var foremost: Record? {
        let order: [State] = [.blocked, .error, .working, .done, .idle]
        var records = records
        if let own = records[""], Self.isLeftRunning(own) {
            // The command has a record of its own.
            records = records.filter { $0.value.state != .working || $0.value.app != own.app }
            records[""] = Record(state: .done, app: own.app)
        }
        guard let (id, r) = records.min(by: {
            let a = order.firstIndex(of: $0.value.state)!, b = order.firstIndex(of: $1.value.state)!
            return a != b ? a < b : $0.key < $1.key
        }) else { return nil }
        var out = r
        var up = id[...]
        while out.app == nil, !up.isEmpty {
            up = up.lastIndex(of: "/").map { up[..<$0] } ?? ""
            out.app = records[String(up)]?.app
        }
        return out
    }
}

/// How to bring a program back after a restart, as it said itself: the
/// Program Resume Protocol (OSC 7577). A report has to be signed with a token
/// only programs in this terminal were given, so text that is merely shown,
/// or comes from another machine, can't leave a command behind.
public struct ResumeReport: Codable, Equatable, Sendable {
    public var pid: Int32
    public var argv: [String]
    public var cwd: String?

    public enum Outcome: Equatable, Sendable { case ignored, clear(pid: Int32), set(ResumeReport) }

    /// Takes the part after `7577;`.
    public static func read(_ body: Substring, token: String, now: Date = Date()) -> Outcome {
        guard body.utf8.count <= OSCScanner.limit, let r = body.range(of: ":mac=", options: .backwards) else { return .ignored }
        let signed = body[..<r.lowerBound], mac = body[r.upperBound...]
        guard mac.utf8.count == 64, sha256(Array("\(signed):\(token)".utf8)) == mac else { return .ignored }
        guard let all = pairs(signed, strict: true), Set(all.map(\.0)).count == all.count else { return .ignored }
        let p = Dictionary(uniqueKeysWithValues: all)
        guard let pid = p["pid"].flatMap(Int32.init), pid > 0, let time = p["time"].flatMap(Double.init),
              abs(now.timeIntervalSince1970 - time) <= 60 else { return .ignored }
        let known: Set = ["pid", "time", "argv", "cwd", "clear", "need"]
        if let need = p["need"], !need.split(separator: ",").allSatisfy({ known.contains(String($0)) }) { return .ignored }
        if let c = p["clear"] { return c == "1" && p["argv"] == nil ? .clear(pid: pid) : .ignored }
        guard let a = p["argv"] else { return .ignored }
        var argv: [String] = []
        for e in a.split(separator: ",", omittingEmptySubsequences: false) {
            guard let t = plain(String(e)) else { return .ignored }
            argv.append(t)
        }
        guard let first = argv.first, !first.isEmpty, first.hasPrefix("/") || (!first.contains("/") && !first.hasPrefix("-")) else { return .ignored }
        var out = ResumeReport(pid: pid, argv: argv, cwd: nil)
        if let c = p["cwd"] { guard let t = plain(c), t.hasPrefix("/") else { return .ignored }; out.cwd = t }
        return .set(out)
    }

    /// The report as a program sends it, or nil if it is longer than every
    /// terminal takes.
    public static func sequence(argv: [String], cwd: String, token: String, pid: Int32 = getpid(), now: Date = Date()) -> String? {
        let coded = argv.map { Data($0.utf8).base64EncodedString() }.joined(separator: ",")
        let s = signed("argv=\(coded):cwd=\(Data(cwd.utf8).base64EncodedString())", token, pid, now)
        return s.utf8.count <= 2048 ? s : nil
    }
    /// Takes the report back: there is nothing to return to.
    public static func clear(token: String, pid: Int32 = getpid(), now: Date = Date()) -> String { signed("clear=1", token, pid, now) }
    private static func signed(_ pairs: String, _ token: String, _ pid: Int32, _ now: Date) -> String {
        let body = "pid=\(pid):time=\(Int(now.timeIntervalSince1970)):\(pairs)"
        return "\u{1b}]7577;\(body):mac=\(sha256(Array("\(body):\(token)".utf8)))\u{1b}\\"
    }

    /// The line to type into a shell for it.
    public var line: String {
        let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return (cwd.map { "cd " + q($0) + " && " } ?? "") + argv.map(q).joined(separator: " ")
    }
}

/// The hash as lowercase hex. Here because the server has no other library.
func sha256(_ message: [UInt8]) -> String {
    let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be,
        0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa,
        0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85,
        0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
        0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f,
        0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
    var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    var m = message + [0x80]
    m += [UInt8](repeating: 0, count: (120 - m.count % 64) % 64)
    m += (0..<8).reversed().map { UInt8(truncatingIfNeeded: (message.count * 8) >> ($0 * 8)) }
    func rot(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
    for at in stride(from: 0, to: m.count, by: 64) {
        var w = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(m[at + i * 4 + $1]) } }
        for i in 16..<64 {
            let a = w[i - 15], b = w[i - 2]
            let s0 = rot(a, 7) ^ rot(a, 18) ^ a >> 3, s1 = rot(b, 17) ^ rot(b, 19) ^ b >> 10
            w.append(w[i - 16] &+ s0 &+ w[i - 7] &+ s1)
        }
        var v = h
        for i in 0..<64 {
            let s1 = rot(v[4], 6) ^ rot(v[4], 11) ^ rot(v[4], 25), ch = v[4] & v[5] ^ ~v[4] & v[6]
            let t1 = v[7] &+ s1 &+ ch &+ k[i] &+ w[i]
            let s0 = rot(v[0], 2) ^ rot(v[0], 13) ^ rot(v[0], 22), maj = v[0] & v[1] ^ v[0] & v[2] ^ v[1] & v[2]
            v = [t1 &+ s0 &+ maj, v[0], v[1], v[2], v[3] &+ t1, v[4], v[5], v[6]]
        }
        for i in 0..<8 { h[i] = h[i] &+ v[i] }
    }
    return h.map { let s = String($0, radix: 16); return String(repeating: "0", count: 8 - s.count) + s }.joined()
}
