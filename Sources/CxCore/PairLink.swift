import Foundation

/// What a device needs to be paired with a computer, as a link and a QR code:
/// where it is, the name of its key, and a code that works once.
public struct PairLink: Equatable, Sendable {
    public var name: String
    public var hosts: [String]
    public var port: UInt16
    public var key: String
    public var code: String
    public init(name: String, hosts: [String], port: UInt16, key: String, code: String) {
        self.name = Self.plain(name); self.hosts = hosts; self.port = port; self.key = key; self.code = code
    }

    public init?(_ text: String) {
        guard let c = URLComponents(string: text), c.scheme?.lowercased() == MachineLink.scheme, c.host == "pair" else { return nil }
        func value(_ n: String) -> String { c.queryItems?.first { $0.name == n }?.value ?? "" }
        let hosts = value("h").split(separator: ",").map(String.init)
        guard !hosts.isEmpty, hosts.count <= 8, hosts.allSatisfy(Self.isHost), let port = UInt16(value("p")), port > 0,
              value("k").utf8.count == 43, value("c").utf8.count == 22, (value("k") + value("c")).utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
              }) else { return nil }
        self.init(name: value("n"), hosts: hosts, port: port, key: value("k"), code: value("c"))
    }

    public var text: String {
        var c = URLComponents()
        c.scheme = MachineLink.scheme; c.host = "pair"
        c.queryItems = [.init(name: "k", value: key), .init(name: "c", value: code), .init(name: "p", value: "\(port)"),
                        .init(name: "h", value: hosts.joined(separator: ",")), .init(name: "n", value: name)]
        return c.string ?? ""
    }

    public static func isHost(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 253 && !s.hasPrefix("-") && s.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 58].contains($0)
        }
    }
    /// A name someone else chose, fit to be printed in a terminal.
    public static func plain(_ s: String) -> String {
        let t = String(String.UnicodeScalarView(s.unicodeScalars.filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned].contains($0.properties.generalCategory)
        }).prefix(40)).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "a device" : t
    }
    public static func base64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
