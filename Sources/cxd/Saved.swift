import CxCore
import Foundation

/// What is kept of a pane so it can come back after a restart of the Mac:
/// its folder, its history and the agent that was in it.
struct SavedPane: Codable {
    var id: String
    var cwd: String?
    var history: Data
    var agent: Cx.Agent?
    /// What a program in it said would bring it back.
    var resume: ResumeReport?
    var label: String?

    /// What takes up again the program that was in it.
    var resumeLine: String? { resume?.line ?? SavedPanes.resume(agent) }
}

/// One file per pane, beside the sessions. Only the user can read them.
final class SavedPanes {
    private let dir = (CxSocket.path as NSString).deletingPathExtension + "-panes"
    private(set) var ids: Set<String> = []

    /// Panes no session has any more are cleared out. `known` is nil when some
    /// can't be told, and then each is kept.
    func load(keeping known: Set<String>?) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
            let id = String(name.dropLast(5))
            if known?.contains(id) != false { ids.insert(id) } else { try? fm.removeItem(atPath: dir + "/" + name) }
        }
    }

    func save(_ p: SavedPane) {
        // The ID becomes a file name; a pane named by hand isn't kept.
        guard UUID(uuidString: p.id) != nil, let data = try? JSONEncoder().encode(p) else { return }
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: URL(fileURLWithPath: file(p.id)), options: .atomic)
            chmod(file(p.id), 0o600)
            ids.insert(p.id)
        } catch { log("cannot save \(p.id): \(error)") }
    }

    func get(_ id: String) -> SavedPane? {
        guard ids.contains(id), let d = FileManager.default.contents(atPath: file(id)) else { return nil }
        return try? JSONDecoder().decode(SavedPane.self, from: d)
    }

    func remove(_ id: String) {
        guard ids.remove(id) != nil else { return }
        try? FileManager.default.removeItem(atPath: file(id))
    }

    private func file(_ id: String) -> String { dir + "/" + id + ".json" }

    /// The line that brings an agent back to its conversation, from what its
    /// hooks or plugin report; nil when that names none. Agents that say
    /// themselves how to bring them back come first, see `ResumeReport`.
    static func resume(_ a: Cx.Agent?) -> String? {
        guard let a, let named = a.transcript else { return nil }
        // What is typed into a shell must be an ID and nothing else.
        let file = ((named as NSString).lastPathComponent as NSString).deletingPathExtension
        switch a.tool {
        case "claude":
            guard UUID(uuidString: file) != nil, let lines = head(of: named) else { return nil }
            // Claude finds a conversation only from the folder it was held
            // in, which the transcript records near its start.
            return go(to: lines.lazy.compactMap(\.cwd).first) + "claude --resume " + file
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
