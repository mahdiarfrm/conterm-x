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
    /// Those of `mosh`, where the value isn't part of the word.
    private static let long: Set = ["--client", "--server", "--predict", "--port", "--ssh", "--family", "--bind-server", "--experimental-remote-ip"]

    /// The options are walked as `ssh` walks them, so a value is never taken for
    /// the host. Nil for any other command, for one without a host, and for one
    /// that nobody should follow.
    public init?(_ words: [String]) {
        guard let name = words.first.map({ ($0 as NSString).lastPathComponent }) else { return nil }
        // The client that `mosh` leaves behind has a note of how that was called.
        if name == "mosh-client", words.count > 1, words[1].hasPrefix("-# "), words[1].hasSuffix(" |") {
            self.init(["mosh"] + words[1].dropFirst(3).dropLast(2).split(separator: " ").map(String.init))
            return
        }
        guard ["ssh", "mosh", "autossh", "ssh-copy-id"].contains(name) else { return nil }
        self.init(host: "")
        var rest = words.dropFirst(), place: String?, isLast = false
        // They may stand after the host as well.
        while !isLast, let word = rest.first {
            if word == "--" { rest.removeFirst(); isLast = true } else if word.count > 1, word.hasPrefix("-") {
                rest.removeFirst()
                if !word.hasPrefix("--") { take(options: word.dropFirst(), &rest, of: name) } else if Self.long.contains(word) { rest = rest.dropFirst() }
                continue
            }
            guard place == nil else { break }
            place = rest.popFirst()
        }
        command = Array(rest)
        guard let place else { return nil }
        take(place: place)
        if !isPlain { return nil }
    }

    /// Whether all of it is names. The words may come from a title, which any
    /// program can write, and an address from another machine. `ssh` builds a
    /// command line for a shell with the jump host, where a `%r` stands for the
    /// user, and `ssh-copy-id` one with the key file.
    private var isPlain: Bool {
        func only(_ s: String?, _ more: String) -> Bool {
            guard let s else { return true }
            func among(_ c: Unicode.Scalar, _ signs: String) -> Bool { CharacterSet.alphanumerics.contains(c) || signs.unicodeScalars.contains(c) }
            // At the start, a dash makes an option and a `#` a comment.
            return s.unicodeScalars.first.map { among($0, "._:[") } ?? false && s.unicodeScalars.allSatisfy { among($0, more) }
        }
        // One stands before the name in a Windows domain. Anywhere else it could
        // take the meaning from a quote.
        let slashes = (user ?? "").split(separator: "\\", omittingEmptySubsequences: false).dropFirst()
        guard slashes.allSatisfy({ $0.first.map { $0.isLetter || $0.isNumber } ?? false }) else { return false }
        return only(host, ":.,_-%+/") && only(user, "@._+-\\%#:")
            && (port.map { !$0.isEmpty && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } } ?? true)
            && !(identity ?? "").unicodeScalars.contains { $0.properties.generalCategory == .control || "\"$`\\".unicodeScalars.contains($0) }
            && (jump?.split(separator: ",", omittingEmptySubsequences: false) ?? []).allSatisfy { hop in
                hop.utf8.allSatisfy { $0 < 0x80 } && only(String(hop), "@:._-[]") && !hop.contains("@-") && !hop.contains("[-")
            }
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
        var place = Substring(place)
        let isAddress = place.hasPrefix(Self.scheme)
        if isAddress {
            place.removeFirst(Self.scheme.count)
            if place.hasSuffix("/") { place.removeLast() }
        }
        if let at = place.lastIndex(of: "@") {
            user = String(place[..<at])
            place = place[place.index(after: at)...]
        }
        if isAddress {
            // One of numbers and colons stands in brackets there.
            if place.hasPrefix("["), let end = place.lastIndex(of: "]") {
                let rest = place[end...].dropFirst()
                if !rest.isEmpty { port = rest.hasPrefix(":") ? String(rest.dropFirst()) : "" }
                place = place[..<end].dropFirst()
            } else if let colon = place.lastIndex(of: ":"), colon == place.firstIndex(of: ":") {
                port = String(place[colon...].dropFirst())
                place = place[..<colon]
            }
            user = user.map { $0.removingPercentEncoding ?? "" }
            place = Substring(place.removingPercentEncoding ?? "")
        }
        host = String(place)
    }

    // MARK: In one word

    private static let scheme = "ssh://"

    /// The machine in one word, as `cx -S` takes it: what `ssh` takes too, and a
    /// key file and a jump host after a question mark.
    public var address: String {
        func plain(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .init(charactersIn: "/~@:.,_-").union(.alphanumerics)) ?? s }
        let extra = [identity.map { "key=" + plain($0) }, jump.map { "jump=" + plain($0) }].compactMap { $0 }
        guard port != nil || !extra.isEmpty else { return target }
        let place = (user.map { plain($0) + "@" } ?? "") + (host.contains(":") ? "[\(plain(host))]" : plain(host))
        return Self.scheme + place + (port.map { ":\($0)" } ?? "") + (extra.isEmpty ? "" : "?" + extra.joined(separator: "&"))
    }

    /// Nil for one that isn't made of names only.
    public init?(address: String) {
        let parts = address.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        self.init(host: "")
        take(place: String(parts[0]))
        for p in parts.count > 1 ? parts[1].split(separator: "&") : [] {
            let half = p.split(separator: "=", maxSplits: 1)
            guard half.count == 2, let value = String(half[1]).removingPercentEncoding else { return nil }
            switch half[0] {
            case "key": identity = value
            case "jump": jump = value
            default: return nil
            }
        }
        guard isPlain, !address.contains(where: \.isWhitespace) else { return nil }
    }

    /// Of a machine by any address that Conterm X knows it by.
    public init(machine: String) { self = .init(address: machine) ?? .init(host: machine) }

    /// For `ssh`, up to the command it is to run there. The port is an option, as
    /// `ssh` would read a `%` in the user as the start of a code in an address.
    public var words: [String] {
        (identity.map { ["-i", $0] } ?? []) + (jump.map { ["-J", $0] } ?? []) + (port.map { ["-p", $0] } ?? []) + ["--", target]
    }

    /// The command line that dials it, to be read as one that was typed.
    public var line: String {
        (["ssh"] + words).map { $0.contains(where: \.isWhitespace) || $0.contains("'") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    }

    /// For `ssh-copy-id`, which has no `-J`.
    public var copyIDWords: [String] {
        (identity.map { ["-i", $0] } ?? []) + (port.map { ["-p", $0] } ?? []) + (jump.map { ["-o", "ProxyJump=" + $0] } ?? []) + [target]
    }

    /// What to call it: without what only `ssh` needs to know. A port is part of
    /// it, as several machines may share an address.
    public var name: String { port.map { $0 == "22" ? host : "\(host):\($0)" } ?? host }

    /// `[user@]host`.
    public var target: String { user.map { "\($0)@\(host)" } ?? host }
    /// The half of an `scp` argument before the colon.
    public var scpTarget: String { host.contains(":") ? (user.map { $0 + "@" } ?? "") + "[\(host)]" : target }

    /// The dial's options in the spelling of `scp`, where the port is `-P`.
    public var scpFlags: [String] {
        var out: [String] = []
        if let port, !port.isEmpty { out += ["-P", port] }
        if let identity, !identity.isEmpty { out += ["-i", (identity as NSString).expandingTildeInPath] }
        if let jump, !jump.isEmpty { out += ["-J", jump] }
        return out
    }
}
