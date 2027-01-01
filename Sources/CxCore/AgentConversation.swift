import Foundation

/// How an agent's hooks name the conversation it is in: the path of its file, or
/// for opencode an ID. The name comes in an escape code, and those can be in all
/// that is printed: a file that is shown, a page that was fetched, the output of
/// another machine. So a path counts only in a folder where that agent keeps its
/// conversations, and no other is opened for it.
public enum AgentConversation {
    /// Beside the settings that the hooks are in. An agent that was told to keep its
    /// files elsewhere reads other settings, and no hook of ours.
    private static let folders = [
        "claude": [".claude/projects"],
        "codex": [".codex/sessions", ".codex/archived_sessions"],
        "gemini": [".gemini/tmp"],
    ]

    /// Those that Conterm X follows. Any program may report how it is doing as they
    /// do.
    public static let agents: Set = ["claude", "codex", "gemini", "opencode"]

    /// Whether `name` can be a conversation of `tool`. Its file may not be there
    /// yet: an agent names it before the first message.
    public static func accepts(_ name: String, of tool: String, home: String) -> Bool {
        if tool == "opencode" { return isSession(name) }
        guard let folders = folders[tool], home.hasPrefix("/"), !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return false }
        // As bytes, which is how the file system reads it: Swift takes a slash and
        // an accent after it for one character.
        let path = Array(name.utf8), parts = path.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).dropFirst()
        guard path.suffix(6) == ArraySlice(".jsonl".utf8), !parts.contains(where: { $0.isEmpty || $0 == ArraySlice(".".utf8) || $0 == ArraySlice("..".utf8) })
        else { return false }
        let root = home.hasSuffix("/") ? String(home.dropLast()) : home
        return folders.contains { path.starts(with: "\(root)/\($0)/".utf8) }
    }

    /// An ID of opencode's, which goes into a command line as it is.
    public static func isSession(_ s: String) -> Bool {
        s.hasPrefix("ses_") && s.utf8.count <= 64
            && s.utf8.dropFirst(4).allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }
}
