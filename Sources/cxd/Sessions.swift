import CxCore
import Foundation

/// The sessions the server remembers: which panes belong together and how they
/// are laid out. Each is one file, so a record outlives the server too, and
/// saving one never rewrites another.
///
/// The layout is the server's. Changes are made here, whether or not a window
/// shows the session, and numbered. A window changes its own copy at once and
/// sends all of it, with the number of the last change it has taken over;
/// later ones are then made again on what it sent, so neither side undoes what
/// the other did.
final class Sessions {
    private var records: [String: Cx.SessionInfo] = [:]
    /// Whether every record could be read.
    private(set) var isWhole = true
    private let dir = (CxSocket.path as NSString).deletingPathExtension + "-sessions"

    /// Called once the server holds its lock: before that another server may
    /// still be writing these files.
    func load() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
            guard let data = fm.contents(atPath: dir + "/" + name), let s = try? JSONDecoder().decode(Cx.SessionInfo.self, from: data) else {
                log("unreadable session \(name), left in place")
                isWhole = false
                continue
            }
            records[s.id] = s
            takeOver(s)
        }
    }

    /// Of an older server, which left it to the app to put what is new into the
    /// layout.
    private func takeOver(_ s: Cx.SessionInfo) {
        guard s.added != nil || s.regroups != nil else { return }
        var new = s, all = layout(of: s)
        new.added = nil; new.regroups = nil
        for p in s.added ?? [] { make(.init(.place, p.pane, other: p.beside, axis: p.axis, cwd: p.cwd, title: s.title), &new, &all) }
        for r in s.regroups ?? [] { make(.init(.group, regroup: r), &new, &all) }
        do { try store(new, all) } catch { log("cannot save session \(s.id): \(error)") }
    }

    private func layout(of s: Cx.SessionInfo) -> Arrangement {
        if let d = s.layout {
            if let a = Arrangement(d) { return a }
            // Kept for whoever can read it; from here on it is written anew.
            log("unreadable layout of session \(s.id); kept beside it")
            try? d.write(to: URL(fileURLWithPath: file(s.id) + ".unreadable"))
        }
        var a = Arrangement()
        for p in s.panes { a.apply(.init(.place, p, title: s.title)) }
        return a
    }

    /// Makes a change and numbers it. False, and no number, if it does nothing.
    @discardableResult
    private func make(_ c: LayoutChange, _ s: inout Cx.SessionInfo, _ all: inout Arrangement) -> Bool {
        // A group's new name is for every session that has it, maybe not this.
        guard all.apply(c) || c.kind == .group else { return false }
        var c = c
        c.revision = (s.revision ?? 0) + 1
        s.revision = c.revision
        s.changes = (s.changes ?? []).suffix(Self.remembered - 1) + [c]
        return true
    }
    /// For windows that were out of reach.
    private static let remembered = 200

    /// Changes a session's layout. Gives the change with its number, or nil if
    /// it can't be made.
    func change(_ id: String, _ c: LayoutChange) throws -> LayoutChange? {
        guard var s = records[id] else { throw CxSocket.Failure("no such session: \(id)") }
        guard s.host == nil else { throw CxSocket.Failure("that session is on \(s.host!)") }
        var all = layout(of: s)
        guard make(c, &s, &all) else { return nil }
        s.updated = Date()
        try store(s, all)
        return s.changes?.last
    }

    /// Without layouts, which carry scrollback and can be large.
    func list(live: [String: any Block]) -> [Cx.SessionInfo] {
        records.values.map { r in
            var s = Self.told(r)
            s.layout = nil
            return Self.counted(s, live)
        }.sorted { $0.updated > $1.updated }
    }

    func get(_ id: String, live: [String: any Block]) -> Cx.SessionInfo? {
        records[id].map { Self.counted(Self.told($0), live) }
    }

    /// As others are to see a record.
    private static func told(_ s: Cx.SessionInfo) -> Cx.SessionInfo {
        var s = s
        let left = (s.changes ?? []).filter { $0.settled != true }.compactMap(\.regroup)
        s.regroups = left.isEmpty ? nil : left
        s.changes = nil
        return s
    }

    private static func counted(_ s: Cx.SessionInfo, _ live: [String: any Block]) -> Cx.SessionInfo {
        var s = s
        let mine = s.panes.compactMap { live[$0] }
        s.live = mine.count + (s.hosts?.keys.filter { live[$0] == nil }.count ?? 0)
        s.attached = mine.filter { $0.isShown }.count
        let agents = mine.compactMap(\.agent)
        s.agent = agents.first { $0.phase == .attention } ?? agents.first { $0.phase == .working } ?? agents.first
        return s
    }

    /// Takes a session as a window has it. Gives what the window lacks.
    func put(_ s: Cx.SessionInfo, isLive: (String) -> Bool) throws -> (revision: UInt64, changes: [LayoutChange]) {
        // The ID becomes a file name.
        guard let id = UUID(uuidString: s.id)?.uuidString else { throw CxSocket.Failure("not a session id: \(s.id)") }
        var s = s
        let old = records[id], seen = s.revision, settled = Set(s.settled ?? [])
        s.id = id
        s.live = nil; s.attached = nil; s.agent = nil
        s.settled = nil; s.added = nil; s.regroups = nil
        s.layout = s.layout ?? old?.layout
        // Kept on another machine, which numbers its changes itself. This is a
        // note of what the window has seen there.
        guard s.host == nil else {
            s.changes = nil
            try store(s)
            return (seen ?? 0, [])
        }
        // Never back to a number the window has seen: it would take the next
        // change for an old one.
        s.revision = max(old?.revision ?? 0, seen ?? 0)
        s.changes = old?.changes
        // Of a newer app, maybe. It is that app's to change, not lost to it.
        let given = s.layout.map(Arrangement.init)
        if case .some(nil) = given {
            try store(s)
            return (s.revision ?? 0, (s.changes ?? []).filter { $0.revision > seen ?? .max })
        }
        var all = (given ?? nil) ?? layout(of: s)
        var lacks: [LayoutChange] = []
        for (i, c) in (s.changes ?? []).enumerated() {
            let has = if let seen { c.revision <= seen } else {
                // An app from before there were numbers names the groups it has
                // seen to, and shows the panes. Other changes it was told of.
                switch c.kind {
                case .place: c.settled == true || all.index(of: c.pane ?? "") != nil || !isLive(c.pane ?? "")
                case .group: c.settled == true || settled.contains(c.regroup?.id ?? "")
                default: true
                }
            }
            if has { s.changes?[i].settled = true } else { all.apply(c); lacks.append(c) }
        }
        try store(s, all, changed: !lacks.isEmpty || s.layout == nil)
        return (s.revision ?? 0, lacks)
    }

    /// Puts a pane started from the command line into a session, or into a
    /// new one when `id` has no record.
    func add(_ p: Cx.Placement, to id: String, label: String?, title: String) throws -> LayoutChange? {
        var s = records[id] ?? Cx.SessionInfo(id: id, label: label, title: title, cwd: p.cwd, tabs: 0, panes: [], open: false)
        var all = layout(of: s)
        make(.init(.place, p.pane, other: p.beside, axis: p.axis, cwd: p.cwd, type: p.type, host: p.host, title: title), &s, &all)
        s.updated = Date()
        try store(s, all)
        return s.changes?.last
    }

    /// Changes the groups of a session's tabs.
    func regroup(_ id: String, _ r: Cx.Regroup) throws -> LayoutChange? {
        guard let s = records[id] else { throw CxSocket.Failure("no such session: \(id)") }
        var r = r
        r.id = UUID().uuidString
        r.name = r.name.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
        if let g = r.group {
            guard let uuid = UUID(uuidString: g) else { throw CxSocket.Failure("not a group id: \(g)") }
            guard r.name?.isEmpty == false else { throw CxSocket.Failure("a group needs a name") }
            r.group = uuid.uuidString
        } else { r.name = nil }
        if let panes = r.panes {
            guard !panes.isEmpty, Set(panes).isSubset(of: s.panes) else { throw CxSocket.Failure("no such pane in that session") }
        } else {
            guard r.group != nil else { throw CxSocket.Failure("regroup needs panes or a group") }
        }
        return try change(id, .init(.group, regroup: r))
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

    /// Takes a pane that runs on another machine out of its session. False if
    /// there is none.
    func dropElsewhere(_ pane: String) throws -> Bool {
        guard let s = records.values.first(where: { $0.host == nil && $0.hosts?[pane] != nil }) else { return false }
        if s.panes == [pane], !s.open { remove(s.id) }
        else if let c = try change(s.id, .init(.remove, pane)) { onRemoved?(s.id, c) }
        return true
    }

    func session(of pane: String) -> String? { records.values.first { $0.panes.contains(pane) }?.id }

    private func store(_ s: Cx.SessionInfo, _ all: Arrangement, changed: Bool = true) throws {
        var s = s
        if changed { s.layout = all.data }
        s.panes = all.panes
        s.hosts = all.hosts.isEmpty ? nil : all.hosts
        s.tabs = all.tabs.count
        try store(s)
    }
    private func store(_ s: Cx.SessionInfo) throws {
        let id = s.id
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Scrollback is in here, so only the user may read it; the folder's
        // mode covers the moment before the file's is set.
        try JSONEncoder().encode(s).write(to: URL(fileURLWithPath: file(id)), options: .atomic)
        chmod(file(id), 0o600)
        records[id] = s
        onStored?()
    }
    /// One was changed or is gone, and with it who may see which pane.
    var onStored: (() -> Void)?

    func remove(_ id: String) {
        guard records.removeValue(forKey: id) != nil else { return }
        try? FileManager.default.removeItem(atPath: file(id))
        onStored?()
    }

    /// A session nobody has open ends when its last shell does, and until then
    /// has no place for one that ended. One that is open belongs to the app,
    /// which decides for itself, but for a pane that it never showed and one
    /// that is no terminal, whose end nothing there could notice.
    func dropFinished(after pane: String, live: [String: any Block], isAttachable: Bool = true) {
        guard live[pane] == nil else { return }
        for s in records.values where s.panes.contains(pane) {
            let shown = s.changes?.contains { $0.kind == .place && $0.pane == pane && $0.settled != true } != true
            if s.open && shown && isAttachable { continue }
            if !s.panes.contains(where: { live[$0] != nil || s.hosts?[$0] != nil }), !s.open || s.panes == [pane] { log("session \(s.id) finished"); remove(s.id); continue }
            do { if let c = try change(s.id, .init(.remove, pane)) { onRemoved?(s.id, c) } } catch { log("cannot save session \(s.id): \(error)") }
        }
    }
    var onRemoved: ((String, LayoutChange) -> Void)?

    private func file(_ id: String) -> String { dir + "/" + id + ".json" }
}
