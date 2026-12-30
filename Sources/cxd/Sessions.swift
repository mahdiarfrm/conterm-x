import CxCore
import Foundation

/// The sessions the server remembers: which panes belong together and how they
/// are laid out. Each is one file, so a record outlives the server too, and
/// saving one never rewrites another.
///
/// The layout is the server's. Changes are made here, whether or not a window
/// shows the session, and numbered. A window changes its own copy at once and
/// sends all of it, with the number of the last change it has. What it changed
/// is what tells that copy from the layout the session had at that number, and
/// only this is made here; so any number of windows can show one session, and
/// none undoes what another did.
final class Sessions {
    private var records: [String: Cx.SessionInfo] = [:]
    private let disk = Disk.shared
    func has(_ id: String) -> Bool { records[id] != nil }
    /// Whether every record could be read.
    private(set) var isWhole = true
    private let dir = (CxSocket.path as NSString).deletingPathExtension + "-sessions"

    /// Called once the server holds its lock: before that another server may
    /// still be writing these files.
    func load() {
        for name in disk.names(in: dir) where name.hasSuffix(".json") {
            guard let data = disk.contents(dir + "/" + name), let s = try? JSONDecoder().decode(Cx.SessionInfo.self, from: data) else {
                cxd.log("unreadable session \(name), left in place")
                isWhole = false
                continue
            }
            records[s.id] = s
        }
        // An older server gave no numbers. What was left longest ago is likely the oldest.
        for s in records.values.filter({ $0.host == nil && $0.number == nil }).sorted(by: { $0.updated < $1.updated }) {
            do { try store(s) } catch { cxd.log("cannot save session \(s.id): \(error)") }
        }
        for s in Array(records.values) {
            if s.host == nil { resume(s) }
            takeOver(records[s.id] ?? s)
        }
    }

    private var freeNumber: Int {
        let taken = Set(records.values.compactMap(\.number))
        return (1...).first { !taken.contains($0) }!
    }

    /// Of an older server, which left it to the app to put what is new into the
    /// layout.
    private func takeOver(_ s: Cx.SessionInfo) {
        guard s.added != nil || s.regroups != nil else { return }
        var new = s, all = layout(of: s)
        new.added = nil; new.regroups = nil
        for p in s.added ?? [] { make(.init(.place, p.pane, other: p.beside, axis: p.axis, cwd: p.cwd, title: s.title), &new, &all) }
        for r in s.regroups ?? [] { make(.init(.group, regroup: r), &new, &all) }
        do { try store(new, all) } catch { cxd.log("cannot save session \(s.id): \(error)") }
    }

    private func layout(of s: Cx.SessionInfo) -> Arrangement {
        if let d = s.layout {
            if let a = Arrangement(d) { return a }
            // Kept for whoever can read it; from here on it is written anew.
            cxd.log("unreadable layout of session \(s.id); kept beside it")
            try? d.write(to: URL(fileURLWithPath: file(s.id) + ".unreadable"))
        }
        var a = Arrangement()
        for p in s.panes { a.apply(.init(.place, p, title: s.title)) }
        return a
    }

    private var histories: [String: History] = [:]
    /// What each window sent last, and what it had seen then. If the answer
    /// never reached it, it sends that again.
    private var sent: [String: (session: String, seen: UInt64, state: History.State, used: String?)] = [:]

    /// Goes on with the history of a session, and makes the changes in it that
    /// its record lacks: the server ended between the two.
    private func resume(_ s: Cx.SessionInfo) {
        guard let h = History(path: log(s.id)), h.revision >= s.revision ?? 0 else { return }
        histories[s.id] = h
        guard h.revision > s.revision ?? 0 else { return }
        var s = s, now = History.State(layout: layout(of: s), label: s.label)
        for c in h.changes where c.revision > s.revision ?? 0 { now.make(c); s.revision = c.revision }
        s.label = now.label
        do { try store(s, now.layout) } catch { cxd.log("cannot save session \(s.id): \(error)") }
    }
    private func history(of s: Cx.SessionInfo, _ all: @autoclosure () -> Arrangement) -> History {
        if let h = histories[s.id], h.revision == s.revision ?? 0 { return h }
        let h = History(path: log(s.id), revision: s.revision ?? 0, label: s.label, all())
        h.begin()
        histories[s.id] = h
        return h
    }

    /// Makes a change and numbers it. Nil, and no number, if it does nothing.
    @discardableResult
    private func make(_ c: LayoutChange, _ s: inout Cx.SessionInfo, _ all: inout Arrangement) -> LayoutChange? {
        let h = history(of: s, all)
        if c.kind == .name {
            guard s.label != c.title else { return nil }
            s.label = c.title
        } else {
            // A group's new name is for every session that has it, maybe not this.
            guard all.apply(c) || c.kind == .group else { return nil }
        }
        var c = c
        c.revision = (s.revision ?? 0) + 1
        c.at = Date().timeIntervalSince1970
        c.batch = c.batch ?? c.revision
        s.revision = c.revision
        h.add(c)
        return c
    }

    /// Changes a session's layout. Gives the change with its number, or nil if
    /// it can't be made.
    func change(_ id: String, _ c: LayoutChange) throws -> LayoutChange? {
        guard var s = records[id] else { throw CxSocket.Failure("no such session: \(id)") }
        guard s.host == nil else { throw CxSocket.Failure("that session is on \(s.host!)") }
        var all = layout(of: s)
        guard let made = make(c, &s, &all) else { return nil }
        s.updated = Date()
        try store(s, all)
        return made
    }

    /// Without layouts, which carry scrollback and can be large.
    func list(live: [String: any Block]) -> [Cx.SessionInfo] {
        records.values.map { r in
            var s = told(r)
            s.layout = nil
            return Self.counted(s, live)
        }.sorted { $0.updated > $1.updated }
    }

    func get(_ id: String, live: [String: any Block]) -> Cx.SessionInfo? {
        records[id].map { Self.counted(told($0), live) }
    }

    /// As others are to see a record.
    private func told(_ s: Cx.SessionInfo) -> Cx.SessionInfo {
        var s = s
        let left = (histories[s.id]?.changes ?? []).filter { $0.revision > s.shown ?? 0 && !told.contains($0.regroup?.id ?? "") }.compactMap(\.regroup)
        s.regroups = left.isEmpty ? nil : left
        s.shown = nil
        return s
    }
    /// Changes of groups that an app from before there were numbers has.
    private var told: Set<String> = []

    private static func counted(_ s: Cx.SessionInfo, _ live: [String: any Block]) -> Cx.SessionInfo {
        var s = s
        let mine = s.panes.compactMap { live[$0] }
        s.live = mine.count + (s.hosts?.keys.filter { live[$0] == nil }.count ?? 0)
        s.attached = mine.filter { $0.isShown }.count
        let streams = Dictionary(mine.compactMap { b in b.placedStreams.map { (b.id, $0) } }) { a, _ in a }
        s.streams = streams.isEmpty ? nil : streams
        let agents = mine.compactMap(\.agent)
        s.agent = agents.first { $0.phase == .attention } ?? agents.first { $0.phase == .working } ?? agents.first
        return s
    }

    struct Taken {
        var revision: UInt64
        /// What brings the layout that was sent to the one there is now.
        var lacks: [LayoutChange] = []
        /// What was new in it.
        var made: [LayoutChange] = []
    }
    /// The layout as a window has it. `elsewhere`: a window of another machine,
    /// whose place on the screen is of no use here and which doesn't decide
    /// whether the session opens with the app.
    func put(_ s: Cx.SessionInfo, window: String? = nil, elsewhere: Bool = false, who: String? = nil, isLive: (String) -> Bool) throws -> Taken {
        // The ID becomes a file name.
        guard let id = UUID(uuidString: s.id)?.uuidString else { throw CxSocket.Failure("not a session id: \(s.id)") }
        var s = s
        let old = records[id], seen = s.revision ?? 0, isNumbered = s.revision != nil, settled = Set(s.settled ?? [])
        s.id = id
        s.live = nil; s.attached = nil; s.agent = nil; s.streams = nil
        s.settled = nil; s.added = nil; s.regroups = nil; s.changes = nil
        s.layout = s.layout ?? old?.layout
        // Kept on another machine, which numbers its changes itself. This is a
        // note of what the window has seen there.
        guard s.host == nil else {
            try store(s)
            return Taken(revision: seen)
        }
        s.shown = max(old?.shown ?? 0, seen)
        if elsewhere, let old { s.open = old.open }
        // Closed here, it is not to come back here for a window elsewhere.
        s.openElsewhere = elsewhere ? s.openElsewhere ?? old?.openElsewhere : old?.open == true && !s.open ? nil : old?.openElsewhere
        let sentRevision = max(old?.revision ?? 0, seen)
        s.revision = sentRevision
        let given = s.layout.map(Arrangement.init)
        // Of a newer app, maybe. It is that app's to change, not lost to it.
        if case .some(nil) = given {
            try store(s)
            return Taken(revision: sentRevision)
        }
        let theirs = (given ?? nil) ?? layout(of: s)
        guard let old, old.host == nil else {
            try store(s, theirs, changed: s.layout == nil)
            _ = history(of: s, theirs)
            return Taken(revision: sentRevision)
        }
        var all = layout(of: old), out = Taken(revision: 0)
        let label = s.label
        s.label = old.label
        // From a window that has seen more than is here, which was lost.
        s.revision = max(old.revision ?? 0, seen)

        guard let window, isNumbered else {
            // An app from before windows sent only changes. Its layout counts,
            // with what it can't have known of.
            var new = theirs
            for c in histories[id]?.changes ?? [] where c.by != Self.unnamed && !c.isNew {
                let has = if isNumbered { c.revision <= seen } else {
                    // Or from before there were numbers: it names the groups it
                    // has seen to, and shows the panes.
                    switch c.kind {
                    case .place: c.revision <= old.shown ?? 0 || new.index(of: c.pane ?? "") != nil || !isLive(c.pane ?? "")
                    case .group: c.revision <= old.shown ?? 0 || settled.contains(c.regroup?.id ?? "")
                    default: true
                    }
                }
                if !has { new.apply(c); out.lacks.append(c) }
            }
            told.formUnion(settled)
            s.shown = max(old.shown ?? 0, isNumbered ? max(seen, out.lacks.last?.revision ?? 0) : 0)
            if let changes = all.changes(to: new) {
                for var c in changes { c.by = Self.unnamed; make(c, &s, &all).map { out.made.append($0) } }
                all.takeDetails(from: theirs, all: !elsewhere)
                theirs.inUse.map { all.use($0) }
            } else { all = new }
            if label != s.label { var c = LayoutChange(.name); c.title = label; c.by = Self.unnamed; make(c, &s, &all).map { out.made.append($0) } }
            out.revision = s.revision ?? 0
            try store(s, all)
            return out
        }

        let last = sent[window].flatMap { $0.session == id && $0.seen == seen ? $0.state : nil }
        let had = last ?? (seen > old.revision ?? 0 ? .init(layout: all, label: old.label) : history(of: old, all).state(at: seen))
        var new: [LayoutChange]
        if let had, let changes = had.layout.changes(to: theirs) {
            new = changes
            if had.label != label { var c = LayoutChange(.name); c.title = label; new.append(c) }
        } else {
            // Longer away than is remembered: what it changed can't be told, but
            // no shell that runs in it is to be lost.
            new = theirs.panes.filter { p in isLive(p) && session(of: p) == nil }.map { .init(.place, $0) }
        }
        let batch = (s.revision ?? 0) + 1
        for var c in new {
            c.by = window; c.who = who; c.batch = batch
            make(c, &s, &all).map { out.made.append($0) }
        }
        // The pane last gone to, in whichever window that was. One that is only
        // open somewhere sends its own too, and that is no news.
        let used = theirs.inUse, isNews = used != nil && sent[window]?.used != used, before = all.inUse
        all.takeDetails(from: theirs, all: !elsewhere)
        (isNews ? used : before).map { all.use($0) }
        out.revision = s.revision ?? 0
        s.shown = out.revision
        out.lacks = theirs.changes(to: all) ?? []
        if label != s.label { var c = LayoutChange(.name); c.title = s.label; out.lacks.append(c) }
        for i in out.lacks.indices { out.lacks[i].revision = out.revision }
        sent[window] = (id, seen, .init(layout: theirs.plain, label: label), used)
        try store(s, all)
        return out
    }
    /// In place of a window's name, for apps that don't give one.
    private static let unnamed = "-"

    // MARK: Going back

    func note(_ m: Cx.Moment, in id: String) { records[id].flatMap { s in s.host == nil ? history(of: s, layout(of: s)) : nil }?.note(m) }
    func timeline(_ id: String, last n: Int) throws -> [Cx.Moment] {
        try kept(id).history.timeline(n)
    }
    private func kept(_ id: String) throws -> (record: Cx.SessionInfo, history: History, layout: Arrangement) {
        guard let s = records[id] else { throw CxSocket.Failure("no such session: \(id)") }
        guard s.host == nil else { throw CxSocket.Failure("that session is on \(s.host!)") }
        let all = layout(of: s)
        return (s, history(of: s, all), all)
    }
    /// The session as it was, or with nil as it is.
    func state(_ id: String, at n: UInt64?) throws -> (record: Cx.SessionInfo, state: History.State) {
        let k = try kept(id)
        guard let n else { return (k.record, .init(layout: k.layout, label: k.record.label)) }
        guard let s = k.history.state(at: n) else { throw CxSocket.Failure("nothing is known of number \(n); see cx timeline") }
        guard !s.layout.panes.isEmpty else { throw CxSocket.Failure("it had no panes then") }
        return (k.record, s)
    }

    /// What takes back the last change, or with `again` makes the last one that
    /// was taken back.
    func undoing(_ id: String, again: Bool) throws -> (changes: [LayoutChange], undoes: UInt64) {
        let k = try kept(id), nothing = CxSocket.Failure("there is nothing to \(again ? "redo" : "undo")")
        guard let last = k.history.last(again: again), var out = last.after.layout.changes(to: last.before.layout) else { throw nothing }
        if last.after.label != last.before.label { var c = LayoutChange(.name); c.title = last.before.label; out.append(c) }
        // A session has a pane at least.
        var then = k.layout
        for c in out { then.apply(c) }
        guard !out.isEmpty, !then.panes.isEmpty else { throw nothing }
        return (out, last.batch)
    }
    func make(_ all: [LayoutChange], undoes: UInt64, in id: String, who: String?) throws -> [LayoutChange] {
        var (s, _, now) = try kept(id)
        let batch = (s.revision ?? 0) + 1
        let made = all.compactMap { c in
            var c = c
            c.batch = batch; c.undoes = undoes; c.who = who
            return make(c, &s, &now)
        }
        s.updated = Date()
        try store(s, now)
        return made
    }

    /// Puts a pane started from the command line into a session, or into a
    /// new one when `id` has no record.
    func add(_ p: Cx.Placement, to id: String, label: String?, title: String) throws -> LayoutChange? {
        var s = records[id] ?? Cx.SessionInfo(id: id, label: label, title: title, cwd: p.cwd, tabs: 0, panes: [], open: false)
        var all = layout(of: s)
        var c = LayoutChange(.place, p.pane, other: p.beside, axis: p.axis, cwd: p.cwd, type: p.type, host: p.host, title: title)
        c.streams = p.streams
        let made = make(c, &s, &all)
        s.updated = Date()
        try store(s, all)
        return made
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

    func rename(_ id: String, _ label: String?) throws -> LayoutChange? {
        guard records[id]?.host == nil else {
            guard var s = records[id] else { return nil }
            s.label = label
            try store(s)
            return nil
        }
        var c = LayoutChange(.name)
        c.title = label
        return try change(id, c)
    }

    func setOpen(_ id: String) throws {
        guard var s = records[id], !s.open else { return }
        s.open = true
        try store(s)
    }

    /// The machine has restarted: a session that had a window anywhere is to
    /// have one here. Only a Mac has windows, and an app to close them.
    func reopen() {
        guard CxTools.isMac else { return }
        for var s in records.values where s.host == nil && !s.open && s.openElsewhere == true {
            s.open = true
            do { try store(s) } catch { cxd.log("cannot save session \(s.id): \(error)") }
        }
    }

    /// The terminals of each session, the one used last first.
    var terminals: [(session: String, panes: [(id: String, folder: String?)])] {
        records.values.filter { $0.host == nil }.sorted { $0.updated > $1.updated }.map { ($0.id, layout(of: $0).terminals) }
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
        var s = s
        // Not the sender's to say. One on another machine has its number there.
        s.number = s.host == nil ? records[id]?.number ?? freeNumber : nil
        disk.write(file(id), json: s)
        records[id] = s
        onStored?()
    }
    /// One was changed or is gone, and with it who may see which pane.
    var onStored: (() -> Void)?

    func remove(_ id: String) {
        guard records.removeValue(forKey: id) != nil else { return }
        disk.remove(file(id))
        disk.remove(log(id))
        histories[id] = nil
        onGone?(id)
        sent = sent.filter { $0.value.session != id }
        onStored?()
    }

    /// A session nobody has open ends when its last shell does, and until then
    /// has no place for one that ended. One that is open belongs to the app,
    /// which decides for itself, but for a pane that it never showed and one
    /// that is no terminal, whose end nothing there could notice.
    func dropFinished(after pane: String, live: [String: any Block], isAttachable: Bool = true) {
        guard live[pane] == nil else { return }
        for s in records.values where s.panes.contains(pane) {
            let shown = histories[s.id]?.changes.contains { $0.kind == .place && $0.pane == pane && $0.revision > s.shown ?? 0 } != true
            if s.open && shown && isAttachable { continue }
            if !s.panes.contains(where: { live[$0] != nil || s.hosts?[$0] != nil }), !s.open || s.panes == [pane] { cxd.log("session \(s.id) finished"); remove(s.id); continue }
            do { if let c = try change(s.id, .init(.remove, pane)) { onRemoved?(s.id, c) } } catch { cxd.log("cannot save session \(s.id): \(error)") }
        }
    }
    var onRemoved: ((String, LayoutChange) -> Void)?
    var onGone: ((String) -> Void)?

    private func file(_ id: String) -> String { dir + "/" + id + ".json" }
    private func log(_ id: String) -> String { dir + "/" + id + ".log" }
}
