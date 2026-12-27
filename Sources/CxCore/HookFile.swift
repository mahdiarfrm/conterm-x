import Foundation

/// An agent's JSON file with a top-level `hooks` object keyed by event, as
/// Claude Code, Codex and Gemini CLI have it. The user's own keys and hooks
/// are kept; ours are told apart by a mark in their command.
public struct HookFile: Sendable {
    public let path: String
    public init(_ path: String) { self.path = path }

    /// Nil also for a file that isn't a JSON object, which must not be written
    /// over: that would lose every key in it.
    public func read() -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public func write(_ root: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: URL(fileURLWithPath: Self.linkTarget(of: path)), options: .atomic)
    }

    public func has(_ mark: String, in event: String) -> Bool {
        let groups = (read()?["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.contains { Self.commands($0).contains { $0.contains(mark) } }
    }

    /// `groups` with `command` as the one hook that carries `mark`. It stays
    /// where it was: Codex records the user's trust by a hook's position.
    /// `matcher` names the tool it is for; nil is any.
    public static func setting(_ command: String, mark: String, matcher: String? = nil, in groups: [[String: Any]]) -> [[String: Any]] {
        var ours: [String: Any] = ["hooks": [["type": "command", "command": command]]]
        ours["matcher"] = matcher
        guard let i = groups.firstIndex(where: { commands($0).contains { $0.contains(mark) } }) else { return groups + [ours] }
        // One the user put into a group of theirs leaves it.
        guard commands(groups[i]).count == 1 else { return removing(mark, from: groups) + [ours] }
        return groups[..<i] + [ours] + removing(mark, from: Array(groups[(i + 1)...]))
    }

    public static func removing(_ mark: String, from groups: [[String: Any]]) -> [[String: Any]] {
        groups.compactMap { g in
            guard var inner = g["hooks"] as? [[String: Any]], commands(g).contains(where: { $0.contains(mark) }) else { return g }
            inner.removeAll { ($0["command"] as? String)?.contains(mark) == true }
            if inner.isEmpty { return nil }
            var g = g
            g["hooks"] = inner
            return g
        }
    }

    private static func commands(_ group: [String: Any]) -> [String] {
        (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
    }

    /// The file a write to `path` lands in. An atomic write renames a new
    /// file over its destination, so writing to a symlink would replace the
    /// link (a dotfiles checkout) with a plain file; writing to the final
    /// target keeps the link. Relative links resolve against their own
    /// directory, and the hop limit matches the kernel's MAXSYMLINKS.
    public static func linkTarget(of path: String) -> String {
        var p = path
        for _ in 0..<32 {
            guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: p) else { break }
            p = to.hasPrefix("/") ? to : ((p as NSString).deletingLastPathComponent as NSString).appendingPathComponent(to)
        }
        return p
    }
}
