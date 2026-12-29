import Foundation

/// How an ssh session was dialled, from the command line that did. A machine
/// reports its own name in its prompt, and that is often out of reach from here:
/// it resolves nowhere, or to another port than the one that was typed. What has
/// to get to the same machine needs the dial, not the report.
public struct SSHDial: Equatable, Sendable {
    public var user: String?
    public var host: String
    public var port: String?
    public var identity: String?
    public var jump: String?
    /// What it runs there instead of a shell.
    public var command: [String] = []

    public init(user: String? = nil, host: String, port: String? = nil, identity: String? = nil, jump: String? = nil) {
        self.user = user; self.host = host; self.port = port; self.identity = identity; self.jump = jump
    }

    private static let valued: Set<Character> = ["i", "p", "o", "F", "L", "R", "D", "l", "J", "W", "b", "B", "c", "E", "I", "m", "O", "Q", "S", "w", "M"]

    /// The options are walked as `ssh` walks them, so a value is never taken for
    /// the host. Nil for any other command, and for one without a host.
    public init?(_ words: [String]) {
        guard let first = words.first, ["ssh", "mosh", "autossh", "ssh-copy-id"].contains((first as NSString).lastPathComponent) else { return nil }
        self.init(host: "")
        var rest = words.dropFirst()
        while let word = rest.first, word.hasPrefix("-") {
            rest.removeFirst()
            guard word.count == 2, let option = word.last, Self.valued.contains(option), let value = rest.first else {
                if word == "--" { break }
                continue
            }
            // For mosh and autossh, `-M` and `-p` are something else; either way
            // the next word is no host.
            rest.removeFirst()
            switch option {
            case "p": port = value
            case "i": identity = value
            case "J": jump = value
            case "l": user = value
            default: break
            }
        }
        guard var place = rest.first else { return nil }
        command = Array(rest.dropFirst())
        if place.hasPrefix("ssh://") {
            place.removeFirst("ssh://".count)
            if let colon = place.lastIndex(of: ":"), place[colon...].dropFirst().allSatisfy(\.isNumber) {
                port = String(place[colon...].dropFirst())
                place = String(place[..<colon])
            }
        }
        if let at = place.lastIndex(of: "@") {
            user = String(place[..<at])
            place = String(place[place.index(after: at)...])
        }
        host = place
        if host.isEmpty { return nil }
    }

    /// `[user@]host`, the half of an `scp` argument before the colon.
    public var target: String { user.map { "\($0)@\(host)" } ?? host }

    /// The machine in one word, as `ssh` and `cx -S` take it.
    public var address: String { port.map { "ssh://\(target):\($0)" } ?? target }

    /// The dial's options in the spelling of `scp`, where the port is `-P`.
    public var scpFlags: [String] {
        var out: [String] = []
        if let port, !port.isEmpty { out += ["-P", port] }
        if let identity, !identity.isEmpty { out += ["-i", (identity as NSString).expandingTildeInPath] }
        if let jump, !jump.isEmpty { out += ["-J", jump] }
        return out
    }
}
