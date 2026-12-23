import CxSys
import Foundation

/// The user's own Tailscale, asked through its command: who is on the tailnet,
/// and who is calling. Conterm X joins nothing itself and holds no key.
public enum Tailscale {
    /// A machine reached this way is written `ts://name`.
    public static let scheme = "ts://"
    public static var port: UInt16 {
        ProcessInfo.processInfo.environment["CX_TAILNET_PORT"].flatMap(UInt16.init) ?? 4279
    }

    public struct Machine: Sendable, Equatable, Identifiable {
        /// Its name on the tailnet, without the tailnet's.
        public var name: String
        public var dnsName: String
        public var addresses: [String]
        public var os: String
        public var online: Bool
        public var user: Int
        /// A tagged machine belongs to the tailnet, not to a person.
        public var tags: [String]
        public var id: String { dnsName }
        /// Whether Conterm X could be on it.
        public var canServe: Bool { ["macOS", "linux"].contains(os) }
    }

    public struct Status: Sendable {
        public var me: Machine
        public var peers: [Machine]
        public func machine(_ name: String) -> Machine? {
            let n = name.lowercased(), all = peers + [me]
            return all.first { $0.name.lowercased() == n || $0.dnsName.lowercased() == n || $0.addresses.contains(name) }
        }
    }

    public struct Caller: Sendable, Equatable {
        public var user: Int
        public var login: String
        public var machine: String
        public var tags: [String]
    }

    static var tool: String? {
        if let t = ProcessInfo.processInfo.environment["CX_TAILSCALE"], !t.isEmpty { return t }
        return ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
                "/usr/bin/tailscale", "/usr/sbin/tailscale", "/run/current-system/sw/bin/tailscale"]
            .first { access($0, X_OK) == 0 }
    }
    public static var isInstalled: Bool { tool != nil }

    /// Blocks for as long as Tailscale takes, usually some 20 ms.
    public static func status() throws -> Status {
        let o = try ask(["status", "--json"])
        switch o["BackendState"] as? String {
        case "Running": break
        case "NeedsLogin": throw CxSocket.Failure("Tailscale is signed out")
        default: throw CxSocket.Failure("Tailscale is off")
        }
        guard let me = (o["Self"] as? [String: Any]).flatMap(machine) else { throw CxSocket.Failure("Tailscale gave no answer") }
        let peers = (o["Peer"] as? [String: Any] ?? [:]).values.compactMap { ($0 as? [String: Any]).flatMap(machine) }
        return Status(me: me, peers: peers.sorted { $0.name < $1.name })
    }

    /// Who has the other end of a connection. Tailscale knows from the key the
    /// packets came with, so it can't be claimed.
    public static func caller(_ address: String, _ port: UInt16) throws -> Caller {
        let o = try ask(["whois", "--json", address.contains(":") ? "[\(address)]:\(port)" : "\(address):\(port)"])
        guard let node = o["Node"] as? [String: Any], let user = o["UserProfile"] as? [String: Any],
              let id = user["ID"] as? Int else { throw CxSocket.Failure("Tailscale doesn't know \(address)") }
        return Caller(user: id, login: user["LoginName"] as? String ?? "",
                      machine: short(node["Name"] as? String ?? address), tags: node["Tags"] as? [String] ?? [])
    }

    /// Whether `c` may use the server on `me`: the same person's machines, and
    /// whoever is named in `allowed`: a login, a tag, or `*` for all the
    /// tailnet lets through. Anyone let in can do all that this user can.
    public static func admits(_ c: Caller, to me: Machine, allowed: [String]) -> Bool {
        if allowed.contains("*") { return true }
        if !c.tags.isEmpty { return c.tags.contains { allowed.contains($0) } }
        if me.tags.isEmpty && c.user == me.user { return true }
        return allowed.contains { !$0.hasPrefix("tag:") && $0.lowercased() == c.login.lowercased() && !c.login.isEmpty }
    }

    static func machine(_ o: [String: Any]) -> Machine? {
        guard let ips = o["TailscaleIPs"] as? [String], !ips.isEmpty, let user = o["UserID"] as? Int else { return nil }
        let dns = (o["DNSName"] as? String ?? "").trimmingCharacters(in: .init(charactersIn: "."))
        let host = o["HostName"] as? String ?? ips[0]
        return Machine(name: dns.isEmpty ? host : short(dns), dnsName: dns.isEmpty ? host : dns, addresses: ips,
                       os: o["OS"] as? String ?? "", online: o["Online"] as? Bool ?? false, user: user, tags: o["Tags"] as? [String] ?? [])
    }
    private static func short(_ dns: String) -> String { dns.split(separator: ".").first.map(String.init) ?? dns }

    private static func ask(_ arguments: [String]) throws -> [String: Any] {
        guard let tool else { throw CxSocket.Failure("Tailscale is not installed") }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { throw CxSocket.Failure("cannot run \(tool)") }
        // One that hangs must not take a caller with it.
        let stop = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: stop)
        let said = out.fileHandleForReading.readDataToEndOfFile()
        let why = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        guard let o = try? JSONSerialization.jsonObject(with: said) as? [String: Any] else {
            let line = String(decoding: why, as: UTF8.self).split(separator: "\n").last.map(String.init)
            throw CxSocket.Failure(line ?? "Tailscale gave no answer")
        }
        return o
    }

    /// A connection to the server on a machine of the tailnet. The address
    /// comes from Tailscale, never from DNS.
    /// Whether the machine listens for us.
    public static func answers(_ m: Machine) -> Bool {
        guard m.online, let a = m.addresses.first else { return false }
        let fd = cx_tcp_connect(a, port, 2000)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    static func connect(_ name: String, timeout: Int) throws -> Int32 {
        guard let m = try status().machine(name) else { throw CxSocket.Failure("no machine named \(name) on your tailnet") }
        guard m.online else { throw CxSocket.Failure("\(m.name) is offline") }
        for a in m.addresses {
            let fd = cx_tcp_connect(a, port, Int32(timeout * 1000))
            if fd >= 0 { return fd }
            if errno == ECONNREFUSED { break }
        }
        throw CxSocket.Failure(errno == ECONNREFUSED
            ? "Conterm X on \(m.name) isn't open to Tailscale; there, run: cx tailscale on"
            : "\(m.name) does not answer: \(String(cString: strerror(errno)))")
    }
}
