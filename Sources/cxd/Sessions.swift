import CxCore
import Foundation

/// The sessions the server remembers: which panes belong together and how the
/// app laid them out. Each is one file, so a record outlives the server too,
/// and saving one never rewrites another. The layout is the app's own JSON;
/// nothing here looks inside it.
final class Sessions {
    private var records: [String: Cx.SessionInfo] = [:]
    private let dir = (CxSocket.path as NSString).deletingPathExtension + "-sessions"

    /// Called once the server holds its lock: before that another server may
    /// still be writing these files.
    func load() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
            guard let data = fm.contents(atPath: dir + "/" + name) else { continue }
            if let s = try? JSONDecoder().decode(Cx.SessionInfo.self, from: data) { records[s.id] = s }
            else { log("unreadable session \(name), left in place") }
        }
    }

    /// Without layouts, which carry scrollback and can be large.
    func list(live: [String: Pane]) -> [Cx.SessionInfo] {
        records.values.map { r in
            var s = r
            s.layout = nil
            return Self.counted(s, live)
        }.sorted { $0.updated > $1.updated }
    }

    func get(_ id: String, live: [String: Pane]) -> Cx.SessionInfo? {
        records[id].map { Self.counted($0, live) }
    }

    private static func counted(_ s: Cx.SessionInfo, _ live: [String: Pane]) -> Cx.SessionInfo {
        var s = s
        let mine = s.panes.compactMap { live[$0] }
        s.live = mine.count
        s.attached = mine.filter { $0.client != nil }.count
        return s
    }

    func put(_ s: Cx.SessionInfo) throws {
        // The ID becomes a file name.
        guard let id = UUID(uuidString: s.id)?.uuidString else { throw CxSocket.Failure("not a session id: \(s.id)") }
        var s = s
        s.id = id
        s.live = nil
        s.attached = nil
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Scrollback is in here, so only the user may read it; the folder's
        // mode covers the moment before the file's is set.
        try JSONEncoder().encode(s).write(to: URL(fileURLWithPath: file(id)), options: .atomic)
        chmod(file(id), 0o600)
        records[id] = s
    }

    func remove(_ id: String) {
        guard records.removeValue(forKey: id) != nil else { return }
        try? FileManager.default.removeItem(atPath: file(id))
    }

    /// A session nobody has open ends when its last shell does. One that is
    /// open belongs to the app, which decides for itself.
    func dropFinished(after pane: String, live: [String: Pane]) {
        for s in records.values where !s.open && s.panes.contains(pane) {
            if !s.panes.contains(where: { live[$0] != nil }) { log("session \(s.id) finished"); remove(s.id) }
        }
    }

    private func file(_ id: String) -> String { dir + "/" + id + ".json" }
}
