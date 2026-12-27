import CxCore
import Foundation

enum AgentResume {
    /// The line that brings an agent back to its conversation, from what its
    /// hooks or plugin report; nil when that names none. Agents that say
    /// themselves how to bring them back come first, see `ResumeReport`.
    static func line(_ a: Cx.Agent?, forks: Bool = false) -> String? {
        guard let a, let named = a.transcript else { return nil }
        // What is typed into a shell must be an ID and nothing else.
        let file = ((named as NSString).lastPathComponent as NSString).deletingPathExtension
        switch a.tool {
        case "claude":
            guard isID(file), let lines = head(of: named), let cd = go(to: lines.lazy.compactMap(\.cwd).first) else { return nil }
            // Claude finds a conversation only from the folder it was held
            // in, which the transcript records near its start.
            return cd + "claude --resume " + file + (forks ? " --fork-session" : "")
        case "codex":
            // rollout-<time>-<ID>.jsonl
            let id = String(file.suffix(36))
            guard isID(id), let lines = head(of: named), let cd = go(to: lines.first?.payload?.cwd) else { return nil }
            return cd + "codex resume " + id
        case "gemini":
            // The name has only the start of the ID. The folder isn't
            // recorded; the pane comes back in the one it was in. The first
            // message is Gemini's own, and it won't resume with only that.
            guard let lines = head(of: named), let id = lines.first?.sessionId, isID(id),
                  lines.count(where: { $0.type != nil }) > 1 else { return nil }
            return "gemini --resume " + id
        case "opencode":
            guard named.hasPrefix("ses_"), named.utf8.count <= 64,
                  named.dropFirst(4).utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
            return "opencode --session " + named
        default: return nil
        }
    }

    private struct Line: Decodable {
        struct Payload: Decodable { var cwd: String? }
        var cwd: String?, sessionId: String?, type: String?, payload: Payload?
    }
    private static func head(of path: String) -> [Line]? {
        guard path.hasSuffix(".jsonl"), let f = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? f.close() }
        return ((try? f.read(upToCount: 256 << 10)) ?? Data()).split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Line.self, from: $0) }
    }
    /// Foundation takes one with anything after a null byte, too.
    private static func isID(_ s: String) -> Bool { UUID(uuidString: s)?.uuidString == s.uppercased() }
    /// Nil if it can't be typed. Quotes hold for the shell, but a control
    /// character is for its line editor, which knows no quotes.
    private static func go(to cwd: String?) -> String? {
        guard let cwd else { return "" }
        guard !cwd.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return "cd '" + cwd.replacingOccurrences(of: "'", with: "'\\''") + "' && "
    }
}
