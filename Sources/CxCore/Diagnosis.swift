import CxSys
import Foundation

/// What of the server's log and of the crash reports can be shown to anybody.
public enum Diagnosis {
    /// The words of the server's own messages. Whatever else is in a line was put in
    /// as it ran: an ID, a path, the name of a machine or a person, or what another
    /// program said.
    private static let words = Set("""
        a again already answer are as at back be before beside block bring by caller can can't cannot connections device
        doesn't dropped encode end ended files finished for from go goes guest has here holder https idle in is isn't it its
        kept layout leaving left let listening login long many month name newer no nobody none of on one only open or over own
        page paired pairing panes path pid place poll port printed program reach read refused remove removed replaced running
        runs said save saved screen serve server session shares shells signed since snapshot so something start started
        starting stop tailnet tailscale that the there this to told too took transfer tried unchanged unreadable upload
        version was what will with without
        """.split { $0.isWhitespace }.map(String.init))
    /// Those of the reasons the system gives. Linux has numbers among them, as in
    /// "Level 2 not synchronized", and a number is judged by `counted` alone.
    private static let reasons = Set((1...106).flatMap { words(of: String(cString: strerror($0))) }.filter { !isDigits($0) })
    private static func isDigits(_ s: String) -> Bool { s.utf8.allSatisfy { (48...57).contains($0) } }

    private static let marks = CharacterSet(charactersIn: ".,;:()\"“”?!")
    private static func words(of s: String) -> [String] {
        s.split(separator: " ").map { $0.trimmingCharacters(in: marks) }.filter { !$0.isEmpty }
    }

    /// A line of the log with `…` for all that isn't known to be harmless. Nil for
    /// one the server didn't write: the programs of blocks write there too.
    public static func plain(line: String) -> String? {
        let parts = line.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/) != nil else { return nil }
        return parts[0] + " " + plain(String(parts[1]))
    }

    /// A number is the server's own after one of the first and before one of the
    /// second. Anywhere else it can be a name, or a code that another program gave.
    private static let counted = (after: Set(["pid", "port", "shares"]), before: Set(["panes", "shells"]))

    public static func plain(_ message: String) -> String {
        let parts = message.split(whereSeparator: \.isWhitespace).map(String.init), bare = parts.map { $0.trimmingCharacters(in: marks) }
        var out: [String] = []
        for (i, word) in bare.enumerated() {
            let isNumber = (1...10).contains(word.utf8.count) && isDigits(word)
                && (i > 0 && counted.after.contains(bare[i - 1]) || i + 1 < bare.count && counted.before.contains(bare[i + 1]))
            if isNumber || words.contains(word) || reasons.contains(word) { out.append(parts[i]) } else if out.last != "…" { out.append("…") }
        }
        return out.joined(separator: " ")
    }

    /// The words of a message that `plain` would leave out.
    static func unknown(in message: String) -> [String] { words(of: message).filter { !words.contains($0) } }

    /// The distribution as `/etc/os-release` names it, if it is one that many
    /// have: the image of a company can carry its name there.
    public static func distribution(_ release: String) -> String {
        var said: [String: String] = [:]
        for line in release.split(separator: "\n") {
            let p = line.split(separator: "=", maxSplits: 1)
            if p.count == 2 { said[String(p[0])] = p[1].trimmingCharacters(in: ["\"", "'"]) }
        }
        let known = ["almalinux", "alpine", "amzn", "arch", "centos", "debian", "fedora", "gentoo", "kali", "linuxmint", "manjaro",
                     "nixos", "ol", "opensuse-leap", "opensuse-tumbleweed", "pop", "raspbian", "rhel", "rocky", "sles", "ubuntu", "void"]
        let name = said["ID"].flatMap { known.contains($0) ? $0 : nil } ?? "another distribution"
        let version = (said["VERSION_ID"] ?? "").prefix { $0.isNumber || $0 == "." }
        return version.isEmpty ? name : name + " " + version
    }

    /// The crash reports of our own programs among `names`, the newest last. Older
    /// systems put the name of the Mac into theirs.
    public static func crashes(in names: [String]) -> [String] {
        names.filter { $0.wholeMatch(of: /(ContermX|cx|cxd|cx-hold|cx-tailnet)-\d{4}-\d\d-\d\d-\d{6}(\.\d+)?\.ips/) != nil }
            .sorted { $0.drop { !$0.isNumber } < $1.drop { !$0.isNumber } }
    }
}
