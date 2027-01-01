import CxSys
import Foundation

/// Conterm X's own machine on the user's tailnet, for those without the
/// Tailscale app: a program beside `cxd`, which starts it once the user signs
/// in. Asked over a socket only this user can open, a line of JSON each way.
public enum TailNode {
    public struct Settings: Codable, Sendable {
        public var on = false
        public var allow: [String] = []
        /// Signed in here, and so this is the Tailscale to use.
        public var signedIn: Bool?
        /// It may not go around a VPN to reach the others.
        public var insideVPN: Bool?
        public init() {}
    }
    public enum State: String, Codable, Sendable { case off, starting, needsLogin, needsApproval, running }

    public struct Status: Sendable {
        public var state = State.off
        public var page: String?
        public var problem: String?
        public var me: Tailscale.Machine?
        public var peers: [Tailscale.Machine] = []
        public init(state: State = .off, problem: String? = nil) { self.state = state; self.problem = problem }

        public init?(line: Data) {
            guard let o = TailNode.object(line), o["ok"] as? Bool == true,
                  let s = (o["state"] as? String).flatMap(State.init) else { return nil }
            state = s
            page = (o["loginURL"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            problem = (o["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            me = (o["me"] as? [String: Any]).flatMap(Tailscale.Machine.init(node:))
            peers = (o["peers"] as? [[String: Any]] ?? []).compactMap(Tailscale.Machine.init(node:))
        }
    }

    /// The server whose node it is, for an app that keeps its own elsewhere.
    nonisolated(unsafe) public static var server: String?
    /// `cxd`, for when it has to be started first.
    nonisolated(unsafe) public static var program: String?
    static var socketOfServer: String { server ?? CxSocket.path }
    private static var folder: String { (socketOfServer as NSString).deletingLastPathComponent }

    public static var settingsFile: String { folder + "/tailscale.json" }
    /// Names kept short: a socket's path has little room.
    public static var home: String { folder + "/tailnet" }
    public static var socket: String { home + "/s" }
    /// Where callers are handed to `cxd`.
    public static var deliver: String { home + "/in" }

    public static var settings: Settings {
        FileManager.default.contents(atPath: settingsFile).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    /// The program, if this copy came with it.
    public static func helper(beside folder: String = CxTools.directory) -> String? {
        let p = ProcessInfo.processInfo.environment["CX_TAILNET_HELPER"].flatMap { $0.isEmpty ? nil : $0 } ?? folder + "/cx-tailnet"
        return access(p, X_OK) == 0 ? p : nil
    }

    /// Another control server than Tailscale's. For tests.
    public static var control: String? {
        ProcessInfo.processInfo.environment["CX_TAILNET_CONTROL"].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether a login page may be opened: https, or the test server's own.
    public static func isLoginPage(_ s: String, control: String? = control) -> Bool {
        guard let u = URLComponents(string: s), let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else { return false }
        if u.scheme == "https" { return true }
        guard u.scheme == "http", let c = control.flatMap(URLComponents.init(string:)) else { return false }
        return c.scheme == "http" && c.host == host && c.port == u.port
    }

    /// Its name on the tailnet: this machine's, marked so it doesn't clash
    /// with the Tailscale app's on the same one.
    public static func hostname(for machine: String) -> String {
        let first = machine.lowercased().split(separator: ".").first.map(String.init) ?? ""
        let safe = first.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        let name = safe.prefix(60 - suffix.count).split(separator: "-").joined(separator: "-")
        return (name.isEmpty ? "computer" : name) + suffix
    }
    static let suffix = "-cx"

    // MARK: Asking

    static func object(_ d: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: d) as? [String: Any] }

    /// One request, and its connection, for as long as it is wanted.
    public static func open(_ request: [String: Any]) throws -> Int32 {
        guard let fd = try CxSocket.connect(socket) else { throw CxSocket.Failure("Tailscale isn't running here") }
        var d = try JSONSerialization.data(withJSONObject: request)
        d.append(0x0A)
        guard CxSocket.writeAll(fd, d) else { close(fd); throw CxSocket.Failure("Tailscale stopped") }
        return fd
    }

    /// A line and not a byte more: what follows it may be a connection's.
    public static func line(_ fd: Int32, within ms: Int, limit: Int = 65536) -> Data? {
        let end = Date().addingTimeInterval(Double(ms) / 1000)
        var d = Data(), b: UInt8 = 0
        while d.count < limit {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let left = end.timeIntervalSinceNow
            guard left > 0 else { return nil }
            let r = poll(&p, 1, Int32(left * 1000) + 1)
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { return nil }
            let n = read(fd, &b, 1)
            if n < 0 && errno == EINTR { continue }
            guard n == 1 else { return nil }
            if b == 0x0A { return d }
            d.append(b)
        }
        return nil
    }

    /// Does something and waits until it is done.
    public static func perform(_ request: [String: Any], within ms: Int = 10_000) throws {
        let fd = try open(request)
        defer { close(fd) }
        try check(line(fd, within: ms))
    }
    private static func check(_ d: Data?) throws {
        guard let o = d.flatMap(object) else { throw CxSocket.Failure("Tailscale gave no answer") }
        guard o["ok"] as? Bool == true else { throw CxSocket.Failure(o["error"] as? String ?? "Tailscale refused") }
    }

    /// Each status as it comes, until the node goes away.
    public static func watch(_ fd: Int32, _ each: (Status) -> Void) {
        var all = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return }
            all.append(contentsOf: buf[0..<n])
            while let end = all.firstIndex(of: 0x0A) {
                if let s = Status(line: Data(all[..<end])) { each(s) }
                all = Data(all[(end + 1)...])
            }
        }
    }

    static func now() throws -> Status {
        let fd = try open(["op": "status"])
        defer { close(fd) }
        var got: Status?
        var wait = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        // It hangs up after its one line.
        watch(fd) { got = $0 }
        guard let got else { throw CxSocket.Failure("Tailscale gave no answer") }
        return got
    }

    /// What it says once it is through starting, for which `cxd` may have to
    /// be started first. Blocks for as long as that takes, up to a limit.
    static func settled(within seconds: Double = 12) -> Status {
        let end = Date().addingTimeInterval(seconds)
        var last = Status(state: .starting), began = false, seen = Date()
        repeat {
            if let s = try? now() {
                last = s
                seen = Date()
                if s.state != .starting && !(s.state == .off && s.problem == nil) { return s }
            } else if !began {
                began = true
                let cxd = program ?? CxTools.directory + "/cxd"
                if let fd = try? CxSocket.connectOrStart(server: cxd, path: socketOfServer) { close(fd) }
            }
            usleep(150_000)
            // One that is only being started again is back sooner.
            if seen.timeIntervalSinceNow < -6 { last.problem = "Tailscale isn't running here"; break }
        } while Date() < end && settings.signedIn == true
        return last
    }

    /// The tailnet as this node sees it; nil when the user isn't signed in
    /// here, and the installed Tailscale is to be asked.
    static func network() throws -> Tailscale.Status? {
        let chosen = settings
        guard chosen.signedIn == true, !Policy.current.forbids(.tailscale) else { return nil }
        let s = settled()
        if s.state == .running, let me = s.me { return Tailscale.Status(me: me, peers: s.peers) }
        // The installed one goes around a VPN.
        if chosen.insideVPN != true, let other = try? Tailscale.installed() { return other }
        throw CxSocket.Failure(explain(s))
    }

    public static func explain(_ s: Status) -> String {
        switch s.state {
        case .needsApproval: "an admin of your Tailscale network has yet to approve this machine"
        case .needsLogin, .off: s.problem ?? "your Tailscale sign-in has ended; sign in again in Settings > Machines, or with: cx tailscale login"
        case .starting, .running: s.problem ?? "Tailscale is still connecting"
        }
    }

    /// A connection to a machine of the tailnet.
    static func dial(_ m: Tailscale.Machine, _ port: UInt16, timeout ms: Int) throws -> Int32 {
        guard let a = m.addresses.first else { throw CxSocket.Failure("\(m.name) has no address") }
        let fd = try open(["op": "dial", "host": a, "port": Int(port)])
        do { try check(line(fd, within: ms)) } catch { close(fd); throw error }
        return fd
    }
}

extension Tailscale.Machine {
    /// As the built-in node writes it. One without an owner is nobody's.
    init?(node o: [String: Any]) {
        guard let user = o["user"] as? Int, let ips = o["addresses"] as? [String], !ips.isEmpty else { return nil }
        let name = o["name"] as? String ?? "", dns = o["dnsName"] as? String ?? ""
        guard !name.isEmpty || !dns.isEmpty else { return nil }
        self.init(name: name.isEmpty ? dns : name, dnsName: dns.isEmpty ? name : dns, addresses: ips, os: o["os"] as? String ?? "",
                  online: o["online"] as? Bool ?? false, user: user, tags: o["tags"] as? [String] ?? [],
                  login: o["login"] as? String ?? "", isNode: true, lastSeen: Tailscale.seen(o["lastSeen"]))
    }
}

/// Someone at the door, as the node announces them.
public struct TailCaller: Sendable {
    public var caller: Tailscale.Caller
    public var address: String

    /// Nil unless it says both who and from where.
    public init?(line: Data) {
        guard let o = TailNode.object(line), let p = o["peer"] as? [String: Any], let m = Tailscale.Machine(node: p),
              let address = o["address"] as? String, m.addresses.contains(address) else { return nil }
        guard !m.tags.isEmpty || (m.user != 0 && !m.login.isEmpty) else { return nil }
        self.address = address
        caller = .init(user: m.user, login: m.login, machine: Tailscale.plain(m.name), tags: m.tags)
    }
}
