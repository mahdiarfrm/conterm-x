import Foundation

/// A session, or a pane in it, on one of the user's machines. It holds no
/// secret and opens nothing by itself: whoever follows it must already be able
/// to reach that machine.
public struct SessionLink: Equatable, Sendable {
    /// What the machine is called, without how to reach it.
    public var machine: String
    public var session: String
    public var pane: String?
    public init(machine: String, session: String, pane: String? = nil) {
        self.machine = Self.name(machine); self.session = session; self.pane = pane
    }

    public init?(_ text: String) {
        guard let c = URLComponents(string: text), c.scheme?.lowercased() == MachineLink.scheme, c.host == "session",
              let session = UUID(uuidString: String(c.path.dropFirst())) else { return nil }
        func value(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        let pane = value("pane")
        guard let on = value("on"), !on.isEmpty, on.utf8.count <= 253,
              on.unicodeScalars.allSatisfy({ $0.properties.isAlphabetic || $0.properties.numericType != nil || "-._: ".unicodeScalars.contains($0) }),
              pane == nil || UUID(uuidString: pane!) != nil else { return nil }
        self.init(machine: on, session: session.uuidString, pane: pane.flatMap(UUID.init(uuidString:))?.uuidString)
    }

    public var text: String {
        var c = URLComponents()
        c.scheme = MachineLink.scheme; c.host = "session"; c.path = "/" + session
        c.queryItems = [.init(name: "on", value: machine)] + (pane.map { [.init(name: "pane", value: $0)] } ?? [])
        return c.string ?? ""
    }

    /// Whether `host`, as someone else reaches it, is that machine.
    public func isOn(_ host: String) -> Bool { Self.name(host).lowercased() == machine.lowercased() }

    /// `ts://studio.t.ts.net`, `me@studio` and `studio.local` are all `studio`.
    static func name(_ host: String) -> String {
        var h = host.hasPrefix(Tailscale.scheme) ? String(host.dropFirst(Tailscale.scheme.count)) : host
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
        // An address has no parts to leave out.
        guard h.contains(where: \.isLetter), !h.contains(":") else { return h }
        return Tailscale.plain(String(h.prefix { $0 != "." }))
    }

    /// This machine, by the name others on the tailnet know it by if it has one.
    public static func here(tailnet: String?) -> String {
        if let tailnet, !tailnet.isEmpty { return tailnet }
        var b = [CChar](repeating: 0, count: 256)
        gethostname(&b, 255)
        return String(decoding: b.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
