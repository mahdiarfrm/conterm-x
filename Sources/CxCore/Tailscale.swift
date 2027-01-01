import CxSys
import Foundation

/// The user's tailnet: who is on it, and who is calling. Asked of the node
/// built in here when the user signed in to it, see `TailNode`, or else of the
/// installed Tailscale through its command.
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
        public var login = ""
        /// Reached through the built-in node, which is then the way to it.
        public var isNode = false
        /// When Tailscale last heard of it, for one that is offline.
        public var lastSeen: Date?
        public var id: String { dnsName }
        /// Whether Conterm X could be on it.
        public var canServe: Bool { ["macOS", "linux"].contains(os) }
    }

    /// A machine as the user knows it. With the Tailscale app and the built-in
    /// node both on it, it is two on the tailnet and one here.
    public struct Computer: Sendable, Equatable, Identifiable {
        public var name: String
        public var nodes: [Machine]
        public var id: String { name }
        public var os: String { nodes.first { !$0.os.isEmpty }?.os ?? "" }
        public var online: Bool { nodes.contains(where: \.online) }
        public var lastSeen: Date? { nodes.compactMap(\.lastSeen).max() }
        public var canServe: Bool { nodes.contains(where: \.canServe) }
    }

    public struct Status: Sendable {
        public var me: Machine
        public var peers: [Machine]
        public var isNode: Bool { me.isNode }

        /// The others, without this very machine under its other name.
        public var computers: [Computer] { computers(isHere: Tailscale.isHere) }

        func computers(isHere: (String) -> Bool) -> [Computer] {
            var all: [Computer] = [], at: [String: Int] = [:]
            let own = Set(([me] + peers).filter { $0.user == me.user && $0.tags.isEmpty }.map { plain($0.name).lowercased() })
            for p in peers where !isMe(p, isHere: isHere) && !isRex(p, on: own) {
                // Only one person's own are known to be the same machine.
                let key = p.tags.isEmpty ? "\(p.user)/\(plain(p.name).lowercased())" : p.id
                if let i = at[key], p.tags.isEmpty { all[i].nodes.append(p); continue }
                at[key] = all.count
                all.append(.init(name: plain(p.name), nodes: [p]))
            }
            // A name two could claim stays with the one that really has it.
            let real = Set(peers.map { $0.name.lowercased() })
            for i in all.indices where all[i].nodes.count == 1 {
                let full = all[i].nodes[0].name, short = all[i].name.lowercased()
                if full.lowercased() != short, real.contains(short) || all.filter({ $0.name.lowercased() == short }).count > 1 { all[i].name = full }
            }
            return all
        }

        /// Rex puts a node of its own on a machine, `studio-rex`. It answers to Rex
        /// only, so beside the machine itself it is one more that can't be reached.
        private func isRex(_ p: Machine, on own: Set<String>) -> Bool {
            guard p.user == me.user, p.tags.isEmpty,
                  let r = p.name.range(of: "-rex(-[0-9]+)?$", options: [.regularExpression, .caseInsensitive]) else { return false }
            return own.contains(p.name[..<r.lowerBound].lowercased())
        }

        /// This machine's other node: the Tailscale app beside the built-in one, or
        /// a built-in one signed in to before. Switched off, its address is
        /// nowhere, and only the name is left to tell by. A namesake that is
        /// online with an address elsewhere is another machine.
        private func isMe(_ p: Machine, isHere: (String) -> Bool) -> Bool {
            guard p.user == me.user, p.tags.isEmpty, me.tags.isEmpty else { return false }
            return p.addresses.contains(where: isHere) || !p.online && plain(p.name).lowercased() == plain(me.name).lowercased()
        }

        /// Signed in as the user of this machine. One with a tag is nobody's.
        public func isOwn(_ c: Computer) -> Bool {
            me.tags.isEmpty && !c.nodes.isEmpty && c.nodes.allSatisfy { $0.user == me.user && $0.tags.isEmpty }
        }

        /// By the name it is shown with, or by any that Tailscale has for it.
        public func find(_ name: String) -> Computer? {
            let n = name.lowercased()
            // Another person's machine can go by the name of one of the user's,
            // who then means their own.
            let named = computers.filter { $0.name.lowercased() == n }
            if let c = named.first(where: isOwn) ?? named.first { return c }
            let m = (peers + [me]).first { $0.name.lowercased() == n || $0.dnsName.lowercased() == n || $0.addresses.contains(name) }
                ?? (plain(me.name).lowercased() == n ? me : nil)
            return m.map { .init(name: $0.name, nodes: [$0]) }
        }
    }

    /// A machine's own name, without the mark of its built-in node. Tailscale
    /// numbers a name that is taken, as after signing in again: `studio-cx-1`.
    public static func plain(_ name: String) -> String {
        guard let r = name.range(of: TailNode.suffix + "(-[0-9]+)?$", options: [.regularExpression, .caseInsensitive]),
              r.lowerBound > name.startIndex else { return name }
        return String(name[..<r.lowerBound])
    }

    /// Whether an address is one of this machine's own. Tests have but one
    /// machine to call from.
    public static func isHere(_ address: String) -> Bool {
        guard ProcessInfo.processInfo.environment["CX_TAILNET_SELF"] != "1" else { return false }
        let isNow = cx_is_own_address(address) == 1
        // As Tailscale is switched off, the others hear of it a minute later.
        return ownLock.withLock { if isNow { own.insert(address) }; return own.contains(address) }
    }
    private static let ownLock = NSLock()
    nonisolated(unsafe) private static var own: Set<String> = []

    public struct Caller: Sendable, Equatable {
        public var user: Int
        public var login: String
        public var machine: String
        public var tags: [String]
    }

    static var tool: String? {
        if let t = ProcessInfo.processInfo.environment["CX_TAILSCALE"], !t.isEmpty { return access(t, X_OK) == 0 ? t : nil }
        return ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
                "/usr/bin/tailscale", "/usr/sbin/tailscale", "/run/current-system/sw/bin/tailscale"]
            .first { access($0, X_OK) == 0 }
    }
    public static var isInstalled: Bool { tool != nil }

    /// Blocks for as long as Tailscale takes, usually some 20 ms, or some
    /// seconds while the built-in node is starting.
    public static func status() throws -> Status {
        if let s = try TailNode.network() { return s }
        if !isInstalled { throw CxSocket.Failure("not signed in to Tailscale; do it in Settings > Machines, or with: cx tailscale login") }
        return try installed()
    }

    /// Why the installed one has no network, as far as it can be told.
    public enum Down: Error, CustomStringConvertible {
        case off, signedOut, starting, unapproved
        public var description: String {
            switch self {
            case .off: "Tailscale is off"
            case .signedOut: "Tailscale is signed out"
            case .starting: "Tailscale is still connecting"
            case .unapproved: "An admin of your Tailscale network has to approve this machine"
            }
        }
    }

    /// Connects the installed one, as its own switch does. It has to be signed in.
    /// Without options: with any, `up` wants to be told all settings again.
    public static func turnOn() throws {
        let r = try run(["up"], within: 15)
        guard r.status == 0 else { throw CxSocket.Failure(r.line ?? "Tailscale didn't connect") }
    }

    public static func installed() throws -> Status {
        let o = try ask(["status", "--json"])
        switch o["BackendState"] as? String {
        case "Running": break
        case "NeedsLogin": throw Down.signedOut
        case "NeedsMachineAuth": throw Down.unapproved
        case "Starting": throw Down.starting
        default: throw Down.off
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
                       os: o["OS"] as? String ?? "", online: o["Online"] as? Bool ?? false, user: user, tags: o["Tags"] as? [String] ?? [],
                       lastSeen: seen(o["LastSeen"]))
    }
    /// Go writes a time that it doesn't have as one in the year 1.
    static func seen(_ o: Any?) -> Date? {
        guard let s = o as? String, let d = (try? Date(s, strategy: .iso8601)) ?? (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))),
              d.timeIntervalSince1970 > 0 else { return nil }
        return d
    }
    private static func short(_ dns: String) -> String { dns.split(separator: ".").first.map(String.init) ?? dns }

    private static func ask(_ arguments: [String]) throws -> [String: Any] {
        let r = try run(arguments, within: 5)
        guard let o = try? JSONSerialization.jsonObject(with: r.said) as? [String: Any] else { throw CxSocket.Failure(r.line ?? "Tailscale gave no answer") }
        return o
    }
    /// `line` is the last it wrote of a problem.
    private static func run(_ arguments: [String], within seconds: Double) throws -> (status: Int32, said: Data, line: String?) {
        guard let tool else { throw CxSocket.Failure("Tailscale is not installed") }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        // The Mac app's program is the command line tool as well. Without a
        // terminal's variables, as from the Dock, it would open its window.
        p.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { $1 }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { throw CxSocket.Failure("cannot run \(tool)") }
        // One that hangs must not take a caller with it.
        let stop = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: stop)
        let said = out.fileHandleForReading.readDataToEndOfFile()
        let why = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        return (p.terminationStatus, said, String(decoding: why, as: UTF8.self).split(separator: "\n").last.map(String.init))
    }

    /// How many seconds one that is said to be offline gets to answer.
    private static let grace = 3

    /// Tailscale calls a machine offline as soon as the coordination server
    /// loses it. A network that cuts only that link leaves the one between the
    /// machines whole, so offline is no reason not to try. One gone for a day
    /// is off, or a name left from an earlier sign-in.
    static func mayAnswer(_ m: Machine, now: Date = Date()) -> Bool {
        m.online || m.lastSeen.map { now.timeIntervalSince($0) < 86400 } ?? true
    }

    /// Whether the machine listens for us.
    public static func answers(_ c: Computer) -> Bool { c.nodes.contains(where: answers) }

    static func answers(_ m: Machine) -> Bool {
        guard mayAnswer(m), let a = m.addresses.first else { return false }
        let fd = m.isNode ? (try? TailNode.dial(m, port, timeout: m.online ? 4000 : grace * 1000)) ?? -1 : cx_tcp_connect(a, port, 2000)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    /// A connection to the server on a machine of the tailnet. The address
    /// comes from Tailscale, never from DNS.
    static func connect(_ name: String, timeout: Int, onlyOwn: Bool = false) throws -> Int32 {
        let all = try status()
        guard let c = all.find(name) else { throw CxSocket.Failure("no machine named \(name) on your tailnet") }
        guard !onlyOwn || all.isOwn(c) else { throw CxSocket.Failure("\(c.name) isn't signed in to Tailscale as you") }
        var refused = false, why: String?
        for m in c.nodes.filter(\.online) + c.nodes.filter({ !$0.online && mayAnswer($0) }) {
            let ms = (m.online ? timeout : min(timeout, grace)) * 1000
            if m.isNode {
                do { return try TailNode.dial(m, port, timeout: ms) } catch {
                    let said = "\(error)"
                    if said.contains("refused") { refused = true }
                    if m.online { why = said }
                }
                continue
            }
            for a in m.online ? m.addresses : Array(m.addresses.prefix(1)) {
                let fd = cx_tcp_connect(a, port, Int32(ms))
                if fd >= 0 { return fd }
                if errno == ECONNREFUSED { refused = true; break }
                if m.online { why = "\(c.name) does not answer: \(String(cString: strerror(errno)))" }
            }
        }
        throw CxSocket.Failure(refused ? "Conterm X on \(c.name) isn't open to Tailscale; there, run: cx tailscale on" : why ?? "\(c.name) is offline")
    }
}
