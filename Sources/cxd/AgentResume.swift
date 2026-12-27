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
            guard UUID(uuidString: file) != nil, let lines = head(of: named) else { return nil }
            // Claude finds a conversation only from the folder it was held
            // in, which the transcript records near its start.
            return go(to: lines.lazy.compactMap(\.cwd).first) + "claude --resume " + file + (forks ? " --fork-session" : "")
        case "codex":
            // rollout-<time>-<ID>.jsonl
            let id = String(file.suffix(36))
            guard UUID(uuidString: id) != nil, let lines = head(of: named) else { return nil }
            return go(to: lines.first?.payload?.cwd) + "codex resume " + id
        case "gemini":
            // The name has only the start of the ID. The folder isn't
            // recorded; the pane comes back in the one it was in. The first
            // message is Gemini's own, and it won't resume with only that.
            guard let lines = head(of: named), let id = lines.first?.sessionId, UUID(uuidString: id) != nil,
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
    private static func go(to cwd: String?) -> String {
        cwd.map { "cd '" + $0.replacingOccurrences(of: "'", with: "'\\''") + "' && " } ?? ""
    }
}
