import Foundation

/// Where a pane is and what else there is, for an agent that starts in it. It
/// would have to ask for all of this, and doesn't know that it could.
public struct Surroundings: Sendable, Equatable {
    /// The machine the pane is on, as the user's others call it.
    public var here: String?
    public var system: String
    /// The machines the pane is looked at from. Nil is this one.
    public var seenFrom: [String?]
    /// Nil if it couldn't be found out.
    public var others: [Cx.MachineInfo]?
    /// The user's phones and tablets, and whether each is connected now.
    public var phones: [String: Bool]

    public init(here: String? = nil, system: String = Surroundings.thisSystem, seenFrom: [String?] = [], others: [Cx.MachineInfo]? = nil, phones: [String: Bool] = [:]) {
        self.here = here; self.system = system; self.seenFrom = seenFrom; self.others = others; self.phones = phones
    }

    #if os(macOS)
    public static let thisSystem = "macOS"
    #else
    public static let thisSystem = "Linux"
    #endif

    /// Of somebody who is connected: `login on machine`. The login is nobody's
    /// business here.
    public static func machine(in who: String) -> String { who.range(of: " on ", options: .backwards).map { String(who[$0.upperBound...]) } ?? who }

    /// The word comes from the machine itself, and is read by an agent.
    private static let systems = ["macOS": "macOS", "linux": "Linux"]

    /// As in a sentence. A phone is called what its owner likes.
    private static func name(_ s: String) -> String {
        "`" + String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "`" }.map(Character.init).prefix(60)) + "`"
    }

    /// Empty if nothing is known.
    public var text: String {
        var lines: [String] = []
        if let here { lines.append("This machine is \(Self.name(here)) (\(system)).") }
        let away = Set(seenFrom.compactMap { $0 }).sorted()
        if !away.isEmpty {
            let places = away.map(Self.name) + (seenFrom.contains(nil) ? ["this machine"] : [])
            lines.append("The user is looking at this pane from \(places.joined(separator: " and ")).")
        }
        if let others, !others.isEmpty {
            lines.append("The user's other machines as this session starts:")
            lines += others.sorted { ($0.open ? 0 : $0.online ? 1 : 2, $0.name) < ($1.open ? 0 : $1.online ? 1 : 2, $1.name) }.map {
                let state = $0.open ? "ready" : $0.online ? "online, but not known to let Conterm X in" : "offline"
                return "- \(Self.name(Tailscale.scheme + $0.name))\(Self.systems[$0.os].map { ", \($0)" } ?? ""): \(state)"
            }
            lines.append("""
            `cx -S ts://NAME` before a command does it there: `ls`, `read`, `run`, `split`, `new`. `cx cp FILE ts://NAME:PATH` copies, \
            and the other way around. `cx tailscale --json` says how they are now.
            """)
        }
        if !phones.isEmpty {
            let all = phones.sorted { $0.key < $1.key }.map { "\(Self.name($0.key)) (\($0.value ? "connected" : "not connected now"))" }
            lines.append("Their phone or tablet: \(all.joined(separator: ", ")). `cx open FILE --on phone` offers it a file or a page; one that is away gets it later.")
        }
        return lines.isEmpty ? "" : "\n" + lines.joined(separator: "\n") + "\n"
    }
}
