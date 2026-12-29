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
    /// Not one that only passes ports or a connection on.
    public var hasShell = true

    public init(user: String? = nil, host: String, port: String? = nil, identity: String? = nil, jump: String? = nil) {
        self.user = user; self.host = host; self.port = port; self.identity = identity; self.jump = jump
    }

    /// The options of `ssh` that take a value.
    private static let valued = Set("bceilmopBDEFIJLOPQRSwW")

    /// The options are walked as `ssh` walks them, so a value is never taken for
    /// the host. Nil for any other command, and for one without a host.
    public init?(_ words: [String]) {
        guard let name = words.first.map({ ($0 as NSString).lastPathComponent }), ["ssh", "mosh", "autossh", "ssh-copy-id"].contains(name) else { return nil }
        self.init(host: "")
        var rest = words.dropFirst(), place: String?, isLast = false
        // They may stand after the host as well.
        while !isLast, let word = rest.first {
            if word == "--" { rest.removeFirst(); isLast = true } else if word.count > 1, word.hasPrefix("-") {
                rest.removeFirst()
                if !word.hasPrefix("--") { take(options: word.dropFirst(), &rest, of: name) }
                continue
            }
            guard place == nil else { break }
            place = rest.popFirst()
        }
        command = Array(rest)
        guard let place else { return nil }
        take(place: place)
        if host.isEmpty { return nil }
    }

    /// Those of one word, and the next word if the last of them wants a value.
    private mutating func take(options: Substring, _ rest: inout ArraySlice<String>, of name: String) {
        var letters = options
        while let option = letters.popFirst() {
            // Of `mosh` and `autossh`, `-M` is a port of their own.
            guard Self.valued.contains(option) || name != "ssh" && option == "M" else {
                if option == "N" { hasShell = false }
                continue
            }
            // Right after it, as in `-p22`, or the next word.
            guard let value = letters.isEmpty ? rest.popFirst() : String(letters) else { return }
            letters = ""
            switch option {
            // Of `mosh` it is where its own packets go.
            case "p" where name != "mosh": port = value
            case "i": identity = value
            case "J": jump = value
            case "l": user = value
            case "W": hasShell = false
            case "o": take(setting: value)
            default: break
            }
        }
    }

    /// `Port=22`, or with a space between, in any case; the first one counts, as
    /// it does for `ssh`.
    private mutating func take(setting: String) {
        let parts = setting.split(maxSplits: 1) { $0 == "=" || $0 == " " }.map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[1].isEmpty else { return }
        switch parts[0].lowercased() {
        case "port": port = port ?? parts[1]
        case "user": user = user ?? parts[1]
        case "identityfile": identity = identity ?? parts[1]
        case "proxyjump": jump = jump ?? parts[1]
        default: break
        }
    }

    /// `[user@]host`, or that with a port as an address.
    private mutating func take(place: String) {
        var place = place
        if place.hasPrefix(Self.scheme) {
            place.removeFirst(Self.scheme.count)
            if place.hasSuffix("/") { place.removeLast() }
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
    }

    // MARK: In one word

    private static let scheme = "ssh://"

    /// The machine in one word, as `cx -S` takes it: what `ssh` takes too, and a
    /// key file and a jump host after a question mark.
    public var address: String {
        func plain(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .init(charactersIn: "/~@:.,_-").union(.alphanumerics)) ?? s }
        let extra = [identity.map { "key=" + plain($0) }, jump.map { "jump=" + plain($0) }].compactMap { $0 }
        guard port != nil || !extra.isEmpty else { return target }
        return Self.scheme + target + (port.map { ":\($0)" } ?? "") + (extra.isEmpty ? "" : "?" + extra.joined(separator: "&"))
    }

    /// Nil for one that `ssh` could take for something else. An address may come
    /// from a link.
    public init?(address: String) {
        let parts = address.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        self.init(host: "")
        take(place: String(parts[0]))
        for p in parts.count > 1 ? parts[1].split(separator: "&") : [] {
            let half = p.split(separator: "=", maxSplits: 1)
            guard half.count == 2, let value = String(half[1]).removingPercentEncoding, !value.contains(where: \.isNewline) else { return nil }
            switch half[0] {
            case "key": identity = value
            // It becomes part of a command line that `ssh` gives to a shell.
            case "jump":
                guard !value.hasPrefix("-"), value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "@:.,_-[]%".contains($0)) }) else { return nil }
                jump = value
            default: return nil
            }
        }
        guard !host.isEmpty, !target.hasPrefix("-"), !address.contains(where: { $0.isWhitespace || $0 == "\0" }) else { return nil }
    }

    /// Of a machine by any address that Conterm X knows it by.
    public init(machine: String) { self = .init(address: machine) ?? .init(host: machine) }

    /// For `ssh`, up to the command it is to run there.
    public var words: [String] {
        (identity.map { ["-i", $0] } ?? []) + (jump.map { ["-J", $0] } ?? []) + ["--", port.map { "\(Self.scheme)\(target):\($0)" } ?? target]
    }

    /// For `ssh-copy-id`, which has no `-J`.
    public var copyIDWords: [String] {
        (identity.map { ["-i", $0] } ?? []) + (port.map { ["-p", $0] } ?? []) + (jump.map { ["-o", "ProxyJump=" + $0] } ?? []) + [target]
    }

    /// What to call it: without what only `ssh` needs to know. A port is part of
    /// it, as several machines may share an address.
    public var name: String { port.map { $0 == "22" ? host : "\(host):\($0)" } ?? host }

    /// `[user@]host`, the half of an `scp` argument before the colon.
    public var target: String { user.map { "\($0)@\(host)" } ?? host }

    /// The dial's options in the spelling of `scp`, where the port is `-P`.
    public var scpFlags: [String] {
        var out: [String] = []
        if let port, !port.isEmpty { out += ["-P", port] }
        if let identity, !identity.isEmpty { out += ["-i", (identity as NSString).expandingTildeInPath] }
        if let jump, !jump.isEmpty { out += ["-J", jump] }
        return out
    }
}
