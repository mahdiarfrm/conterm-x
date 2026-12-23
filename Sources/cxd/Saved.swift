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
}

/// One file per pane, beside the sessions. Only the user can read them.
final class SavedPanes {
    private let dir = (CxSocket.path as NSString).deletingPathExtension + "-panes"
    private(set) var ids: Set<String> = []

    /// Panes no session has any more are cleared out.
    func load(keeping known: Set<String>) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
            let id = String(name.dropLast(5))
            if known.contains(id) { ids.insert(id) } else { try? fm.removeItem(atPath: dir + "/" + name) }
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

    /// The line that brings an agent back, or nil when there is nothing to go
    /// back to. Only Claude Code names its conversation in what it reports.
    static func resume(_ a: Cx.Agent?) -> String? {
        guard let a, a.tool == "claude", let path = a.transcript, path.hasSuffix(".jsonl"),
              let f = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? f.close() }
        // It is typed into a shell, so it must be an ID and nothing else.
        let id = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard UUID(uuidString: id) != nil else { return nil }
        // Claude finds a conversation only from the folder it was held in,
        // which the transcript records near its start.
        struct Line: Decodable { var cwd: String? }
        let head = (try? f.read(upToCount: 256 << 10)) ?? Data()
        let cwd = head.split(separator: 0x0A).lazy.compactMap { try? JSONDecoder().decode(Line.self, from: $0).cwd }.first
        let go = cwd.map { "cd '" + $0.replacingOccurrences(of: "'", with: "'\\''") + "' && " } ?? ""
        return go + "claude --resume " + id
    }
}
