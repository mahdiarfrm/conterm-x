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
    func list(live: [String: any Block]) -> [Cx.SessionInfo] {
        records.values.map { r in
            var s = r
            s.layout = nil
            return Self.counted(s, live)
        }.sorted { $0.updated > $1.updated }
    }

    func get(_ id: String, live: [String: any Block]) -> Cx.SessionInfo? {
        records[id].map { Self.counted($0, live) }
    }

    private static func counted(_ s: Cx.SessionInfo, _ live: [String: any Block]) -> Cx.SessionInfo {
        var s = s
        let mine = s.panes.compactMap { live[$0] }
        s.live = mine.count
        s.attached = mine.filter { $0.isShown }.count
        let agents = mine.compactMap(\.agent)
        s.agent = agents.first { $0.phase == .attention } ?? agents.first { $0.phase == .working } ?? agents.first
        return s
    }

    func put(_ s: Cx.SessionInfo) throws {
        // The ID becomes a file name.
        guard let id = UUID(uuidString: s.id)?.uuidString else { throw CxSocket.Failure("not a session id: \(s.id)") }
        var s = s
        s.id = id
        s.live = nil
        s.attached = nil
        s.agent = nil
        // What the layout now shows is placed; the rest still waits.
        let waiting = (records[id]?.added ?? []).filter { !s.panes.contains($0.pane) }
        s.added = waiting.isEmpty ? nil : waiting
        s.panes += waiting.map(\.pane)
        let settled = Set(s.settled ?? []), panes = Set(s.panes)
        let left = (records[id]?.regroups ?? []).filter { r in
            !settled.contains(r.id) && r.panes.map { !panes.isDisjoint(with: $0) } ?? true
        }
        s.regroups = left.isEmpty ? nil : left
        s.settled = nil
        try store(s)
    }

    /// Puts a pane started from the command line into a session, or into a
    /// new one when `id` has no record.
    func add(_ p: Cx.Placement, to id: String, label: String?, title: String) throws {
        var s = records[id] ?? Cx.SessionInfo(id: id, label: label, title: title, cwd: p.cwd,
                                              tabs: 0, panes: [], open: false)
        s.added = (s.added ?? []) + [p]
        s.panes.append(p.pane)
        if p.beside == nil { s.tabs += 1 }
        s.updated = Date()
        try store(s)
    }

    /// Keeps a change to the groups until the app has put it in the layout.
    /// One that a later one makes void is dropped, so they don't pile up.
    func regroup(_ id: String, _ r: Cx.Regroup) throws -> Cx.Regroup {
        guard var s = records[id] else { throw CxSocket.Failure("no such session: \(id)") }
        var r = r
        r.id = UUID().uuidString
        r.name = r.name.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
        if let g = r.group {
            guard let uuid = UUID(uuidString: g) else { throw CxSocket.Failure("not a group id: \(g)") }
            guard r.name?.isEmpty == false else { throw CxSocket.Failure("a group needs a name") }
            r.group = uuid.uuidString
        } else { r.name = nil }
        var all = s.regroups ?? []
        if let panes = r.panes {
            guard !panes.isEmpty, Set(panes).isSubset(of: s.panes) else { throw CxSocket.Failure("no such pane in that session") }
            all = all.compactMap { old in
                guard let theirs = old.panes else { return old }
                var old = old
                old.panes = theirs.filter { !panes.contains($0) }
                return old.panes == [] ? nil : old
            }
        } else {
            guard r.group != nil else { throw CxSocket.Failure("regroup needs panes or a group") }
            all.removeAll { $0.panes == nil && $0.group == r.group }
            for i in all.indices where all[i].group == r.group { all[i].name = r.name }
        }
        s.regroups = all + [r]
        try store(s)
        return r
    }

    func rename(_ id: String, _ label: String?) throws {
        guard var s = records[id] else { return }
        s.label = label
        try store(s)
    }

    func setOpen(_ id: String) throws {
        guard var s = records[id], !s.open else { return }
        s.open = true
        try store(s)
    }

    func session(of pane: String) -> String? { records.values.first { $0.panes.contains(pane) }?.id }

    private func store(_ s: Cx.SessionInfo) throws {
        let id = s.id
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
    func dropFinished(after pane: String, live: [String: any Block]) {
        // A pane that ended before the app ever showed it leaves no trace.
        for var s in records.values where s.added?.contains(where: { $0.pane == pane }) == true {
            s.added?.removeAll { $0.pane == pane }
            if s.added?.isEmpty == true { s.added = nil }
            s.panes.removeAll { $0 == pane }
            if s.panes.isEmpty { remove(s.id) } else { try? store(s) }
        }
        for s in records.values where !s.open && s.panes.contains(pane) {
            if !s.panes.contains(where: { live[$0] != nil }) { log("session \(s.id) finished"); remove(s.id) }
        }
    }

    private func file(_ id: String) -> String { dir + "/" + id + ".json" }
}
