import AppKit
import CxCore
import Foundation

/// Window/tab restoration. Each window is a session: its frame, tabs, splits
/// and each pane's cwd and recent scrollback or Claude session, recorded with
/// `cxd` when panes open or close, once a minute, and when the window closes
/// or the app quits. The open ones reopen at launch when
/// `prefs.rememberWindowState` is true. Without a server the same snapshot
/// goes to ~/.config/conterm-x/sessions.json.
@MainActor
enum SessionStore {
    /// Test seam: when set, all IO happens at this path instead of the
    /// real sessions.json.
    static var pathOverride: String?

    static var path: String {
        if let pathOverride { return pathOverride }
        return InstanceState.configPath("sessions.json")
    }

    struct Snapshot: Codable {
        var windows: [Window]
        /// State home that wrote this file. A snapshot that arrived from
        /// somewhere else — copied in by a sandbox seeded too eagerly, or by
        /// hand — describes windows this instance does not own, and opening
        /// them is the exact failure the whole mechanism exists to prevent.
        /// Absent in files written before instances were a concept, which
        /// are trusted so an upgrade doesn't lose anyone's windows.
        var stateHome: String?
    }

    struct Window: Codable {
        var frame: String          // NSStringFromRect-encoded
        var tabs: [Tab]
        var selectedIndex: Int     // 0-based, into `tabs`
        /// Per-window terminal theme (a `ThemeCatalog` theme id).
        /// Nil = the window follows the global theme. Optional so
        /// session files written before per-window themes decode.
        var themeID: String? = nil
        /// Follow macOS Light/Dark with the pair below instead of
        /// the fixed `themeID`. Optional for older session files.
        var themeFollowsSystem: Bool? = nil
        var lightThemeID: String? = nil
        var darkThemeID: String? = nil
        /// The session this window shows, permanent across launches.
        var sessionID: String? = nil
        /// The name the user gave the session.
        var label: String? = nil
        /// The machine its shells are on, when not this one.
        var host: String? = nil
        /// The groups its tabs are in, in their order. Only for who reads the
        /// record elsewhere, as the iOS app does: here `TabGroupStore` has them.
        var groups: [Group]? = nil
        /// The server's `regroups` that are in here. Only on the way from the
        /// record to the window: `put` sends them in the record itself.
        var settled: [String]? = nil
        /// The server's last change that is in here; on that way too.
        var revision: UInt64? = nil
        /// What the programs of its panes offer beside their terminal, by pane;
        /// on that way too.
        var streams: [String: [String]]? = nil
        /// Its window was not on screen, only those that tabs of it are in.
        var rests: Bool? = nil
    }

    struct Group: Codable, Equatable {
        var id: String
        var name: String
    }

    static func groups(of tabs: [Tab], in all: [TabGroup]) -> [Group]? {
        let used = Set(tabs.compactMap(\.groupID))
        let mine = all.filter { used.contains($0.id.uuidString) }.map { Group(id: $0.id.uuidString, name: $0.name) }
        return mine.isEmpty ? nil : mine
    }

    struct Tab: Codable {
        var title: String
        var customTitle: Bool
        var cwd: String?
        var indexLabel: String
        /// Pane tree snapshot. Optional for backward-compatibility
        /// with older session files that only stored a single cwd —
        /// when nil we fall back to building a single-leaf tree from
        /// `cwd` at restore time.
        var tree: PaneTreeSnapshot?
        /// Optional tab group membership (UUID), persisted across
        /// launches so the colored stripe / dot survive a quit.
        var groupID: String?
        /// Depth-first leaf index of the active pane within `tree`. Pane
        /// UUIDs are regenerated each launch, so identity is restored
        /// positionally. Optional for older session files (fall back to
        /// the first leaf).
        var activePaneIndex: Int?
    }

    /// Codable mirror of `PaneNode`. Indirect so split nodes can
    /// hold child snapshots recursively.
    indirect enum PaneTreeSnapshot: Codable {
        case leaf(cwd: String?, scrollback: String?, agentSession: String?, paneID: String? = nil,
                  /// Of a block that is no terminal.
                  type: String? = nil,
                  /// See `Pane.host`.
                  host: String? = nil)
        case split(axis: String, fraction: Double,
                   first: PaneTreeSnapshot, second: PaneTreeSnapshot)

        /// This tree with `leaf` split off the pane `id`; nil if it isn't here.
        func splitting(_ id: String, axis: Cx.Axis, with leaf: PaneTreeSnapshot) -> PaneTreeSnapshot? {
            switch self {
            case .leaf(_, _, _, let mine, _, _):
                guard mine == id else { return nil }
                return .split(axis: axis.rawValue, fraction: 0.5, first: self, second: leaf)
            case .split(let a, let f, let one, let two):
                if let new = one.splitting(id, axis: axis, with: leaf) { return .split(axis: a, fraction: f, first: new, second: two) }
                if let new = two.splitting(id, axis: axis, with: leaf) { return .split(axis: a, fraction: f, first: one, second: new) }
                return nil
            }
        }

        var paneIDs: Set<String> {
            switch self {
            case .leaf(_, _, _, let id, _, _): return id.map { [$0] } ?? []
            case .split(_, _, let one, let two): return one.paneIDs.union(two.paneIDs)
            }
        }

        private enum Kind: String, Codable {
            case leaf, split
        }
        private enum CodingKeys: String, CodingKey {
            case kind, cwd, scrollback, agentSession, paneID, type, host, axis, fraction, first, second
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .leaf(let cwd, let scrollback, let agentSession, let paneID, let type, let host):
                try c.encode(Kind.leaf, forKey: .kind)
                try c.encodeIfPresent(cwd, forKey: .cwd)
                try c.encodeIfPresent(scrollback, forKey: .scrollback)
                try c.encodeIfPresent(agentSession, forKey: .agentSession)
                try c.encodeIfPresent(paneID, forKey: .paneID)
                try c.encodeIfPresent(type, forKey: .type)
                try c.encodeIfPresent(host, forKey: .host)
            case .split(let axis, let frac, let a, let b):
                try c.encode(Kind.split, forKey: .kind)
                try c.encode(axis, forKey: .axis)
                try c.encode(frac, forKey: .fraction)
                try c.encode(a, forKey: .first)
                try c.encode(b, forKey: .second)
            }
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch try c.decode(Kind.self, forKey: .kind) {
            case .leaf:
                self = .leaf(cwd: try c.decodeIfPresent(String.self, forKey: .cwd),
                             scrollback: try c.decodeIfPresent(String.self, forKey: .scrollback),
                             agentSession: try c.decodeIfPresent(String.self, forKey: .agentSession),
                             paneID: try c.decodeIfPresent(String.self, forKey: .paneID),
                             type: try c.decodeIfPresent(String.self, forKey: .type),
                             host: try c.decodeIfPresent(String.self, forKey: .host))
            case .split:
                self = .split(
                    axis: try c.decode(String.self, forKey: .axis),
                    fraction: try c.decode(Double.self, forKey: .fraction),
                    first: try c.decode(PaneTreeSnapshot.self, forKey: .first),
                    second: try c.decode(PaneTreeSnapshot.self, forKey: .second)
                )
            }
        }
    }

    /// Records each window as a session with the server. `open` sessions come
    /// back with the app; the others wait in the palette. Falls back to the
    /// file when there is no server to tell.
    /// `waits` is for the last record of a window or the app; see `CxServer.put`.
    static func save(windows: [WindowController], open: Bool = true, waits: Bool = false) {
        // A second copy of the app keeps its windows' records apart by ID, but
        // must not have them reopened by the first.
        let open = open && InstanceState.ownsSession
        if CxServer.toolPath != nil {
            // Every window is tried, whatever becomes of the one before it.
            var left = windows.count, failed = false
            for wc in windows {
                put(wc, open: open, waits: waits) { taken in
                    left -= 1
                    failed = failed || !taken
                    guard left == 0 else { return }
                    if failed { saveToFile(windows, open: open) }
                    else if InstanceState.ownsSession, FileManager.default.fileExists(atPath: path) { clear() }
                }
            }
        } else { saveToFile(windows, open: open) }
    }

    private static func saveToFile(_ windows: [WindowController], open: Bool) {
        // A second instance restoring these windows would be surprising;
        // a second instance *overwriting* them is the bug. Only the lock
        // holder writes.
        guard open else { return }
        // Skip if there's nothing to remember (don't clobber a previous
        // snapshot with an empty one when the user closes everything and
        // just quits).
        guard !windows.isEmpty else { return }
        write(Snapshot(windows: windows.map { window($0) }, stateHome: InstanceState.home))
    }

    /// The last record sent per session, so an unchanged window costs no
    /// write. The date is left out: it alone would make every record new.
    private static var lastPut: [String: Cx.SessionInfo] = [:]

    private static func put(_ wc: WindowController, open: Bool, waits: Bool, then: @escaping @MainActor (_ taken: Bool) -> Void) {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        guard let layout = try? enc.encode(window(wc, scrollback: false)) else { return then(false) }
        let state = wc.state
        // Their panes change with the layout.
        state.rememberTabWindows()
        let tab = state.chosenTab ?? state.tabs.first
        var info = Cx.SessionInfo(
            id: state.sessionID.uuidString, label: state.sessionLabel,
            title: tab?.title ?? "Session", cwd: tab?.paneTree.activePane?.cwd, tabs: state.tabs.count,
            panes: state.tabs.flatMap { $0.paneTree.root.leaves() }.map(\.id.uuidString),
            open: open, updated: .distantPast, layout: layout)
        info.host = state.host
        info.settled = state.settledRegroups.isEmpty ? nil : state.settledRegroups
        info.revision = state.layoutRevision
        if lastPut[info.id] == info { return then(true) }
        lastPut[info.id] = info
        info.updated = Date()
        if let host = state.host {
            RemoteHosts.shared.put(info, from: state.windowID, on: host)
            // The session is kept over there. A note of it here only serves to
            // bring its window back.
            if !open {
                CxServer.end(info.id)
                return then(true)
            }
        }
        CxServer.put(info, from: state.windowID, waits: waits) { [weak wc] reply in
            guard let reply else { lastPut[info.id] = nil; return then(false) }
            then(true)
            if let lacks = reply.changes {
                // Later, as this may be a window's last record: then the server
                // has them, and the next window gets them from there.
                DispatchQueue.main.async {
                    guard let wc, (NSApp?.delegate as? AppDelegate)?.windows.contains(where: { $0 === wc }) == true else { return }
                    wc.state.take(lacks, upTo: reply.revision)
                }
            } else if state.host == nil { nothingLacks(state, upTo: reply.revision) }
        }
    }

    /// The server has numbered what was new in the record. It is the same record
    /// for it, and need not be sent again.
    static func nothingLacks(_ state: AppState, upTo number: UInt64?) {
        state.take([], upTo: number)
        lastPut[state.sessionID.uuidString]?.revision = state.layoutRevision
    }

    /// A record changed or removed by other means must be sent again.
    static func forgetSent(_ id: String) { lastPut[id] = nil }

    /// The windows to open at launch: the server's open sessions, then any
    /// the file holds that the server doesn't know.
    static func loadWindows() -> [Window] {
        guard InstanceState.ownsSession else { return [] }
        guard CxServer.start(), let known = CxServer.sessions() else { return load()?.windows ?? [] }
        DetachedSessions.shared.readPanes()
        let open = known.filter(\.open).reversed().compactMap { CxServer.session($0.id).flatMap(window) }
        let ids = Set(known.map(\.id))
        return open + (load()?.windows ?? []).filter { $0.sessionID.map { !ids.contains($0) } ?? true }
    }

    /// The open windows as the file would hold them, for a backup.
    static func openWindowsJSON() -> String? {
        guard let windows = (NSApp?.delegate as? AppDelegate)?.windows, !windows.isEmpty else { return nil }
        let snap = Snapshot(windows: windows.map { window($0) }, stateHome: InstanceState.home)
        return (try? JSONEncoder().encode(snap)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// A stored session as a window to open.
    static func window(from info: Cx.SessionInfo) -> Window? {
        guard info.host.map(CxRemote.isValid) ?? true else { return nil }
        var w: Window
        if let data = info.layout {
            guard let stored = try? JSONDecoder().decode(Window.self, from: data) else { return nil }
            w = stored
        } else {
            // Started from the command line and never shown.
            w = Window(frame: "", tabs: [], selectedIndex: 0)
        }
        if let seen = info.revision {
            w.revision = seen
            takeGroups(of: w, changed: info.regroups ?? [], in: .shared)
        } else {
            // From a server that leaves the layout to the app.
            for p in info.added ?? [] { place(p, in: &w, title: info.title) }
            if let changes = info.regroups { regroup(&w, changes, in: .shared) }
        }
        guard !w.tabs.isEmpty else { return nil }
        w.sessionID = info.id
        w.label = info.label
        // Not what the layout says: that was written by whichever machine showed it.
        w.host = info.host
        w.streams = info.streams
        return w
    }

    /// To open at that pane. Gone to only afterwards, another tab is seen first.
    static func aim(_ w: Window, at pane: UUID?) -> Window {
        guard let id = pane?.uuidString, let i = w.tabs.firstIndex(where: { $0.tree?.orderedPanes.contains(id) == true }) else { return w }
        var w = w
        w.selectedIndex = i
        w.tabs[i].activePaneIndex = w.tabs[i].tree?.orderedPanes.firstIndex(of: id)
        return w
    }

    /// The layout has its tabs in their groups. The names are the app's, for
    /// all its windows.
    static func takeGroups(of w: Window, changed: [Cx.Regroup], in store: TabGroupStore) {
        for r in changed { store.take(r) }
        for g in w.groups ?? [] { store.take(.init(panes: [], group: g.id, name: g.name)) }
    }

    /// The changes to the groups that another device made while no window
    /// showed the session.
    static func regroup(_ w: inout Window, _ changes: [Cx.Regroup], in store: TabGroupStore) {
        for r in changes {
            let group = store.take(r)
            guard let panes = r.panes else { continue }
            for i in w.tabs.indices where !(w.tabs[i].tree?.paneIDs ?? []).isDisjoint(with: panes) {
                w.tabs[i].groupID = group?.uuidString
            }
        }
        w.settled = changes.map(\.id)
    }

    /// Puts them in the record of a session that no window shows, so that other
    /// devices read it as it is now.
    static func settleRegroups(of id: String) {
        guard var info = CxServer.session(id), info.regroups != nil, var w = window(from: info) else { return }
        // Then its layout has them. Sending it back says that they were seen.
        if info.revision != nil { CxServer.put(info); return forgetSent(id) }
        info.settled = w.settled
        w.settled = nil
        w.streams = nil
        w.groups = groups(of: w.tabs, in: TabGroupStore.shared.groups)
        guard let layout = try? JSONEncoder().encode(w) else { return }
        info.layout = layout
        info.tabs = w.tabs.count
        info.updated = Date()
        CxServer.put(info)
        forgetSent(id)
    }

    private static func place(_ p: Cx.Placement, in w: inout Window, title: String) {
        let leaf = PaneTreeSnapshot.leaf(cwd: p.cwd, scrollback: nil, agentSession: nil, paneID: p.pane, type: p.type, host: p.host)
        if let beside = p.beside {
            for i in w.tabs.indices {
                guard let tree = w.tabs[i].tree?.splitting(beside, axis: p.axis ?? .horizontal, with: leaf) else { continue }
                w.tabs[i].tree = tree
                return
            }
        }
        w.tabs.append(Tab(title: title, customTitle: false, cwd: p.cwd,
                          indexLabel: "Terminal \(w.tabs.count + 1)", tree: leaf))
    }

    /// A window for a shell that no session accounts for.
    static func window(forLooseShell info: Cx.SessionInfo) -> Window {
        let tree = PaneTreeSnapshot.leaf(cwd: info.cwd, scrollback: nil, agentSession: nil, paneID: info.panes.first)
        return Window(frame: "", tabs: [Tab(title: info.title, customTitle: false, cwd: info.cwd,
                                            indexLabel: "Terminal 1", tree: tree)], selectedIndex: 0, host: info.host)
    }

    /// A window with one new shell on another machine, in the home folder there.
    static func window(newOn host: String) -> Window {
        let tree = PaneTreeSnapshot.leaf(cwd: nil, scrollback: nil, agentSession: nil)
        return Window(frame: "", tabs: [Tab(title: "Terminal 1", customTitle: false, cwd: nil,
                                            indexLabel: "Terminal 1", tree: tree)], selectedIndex: 0, host: host)
    }

    /// `scrollback`: what the terminals show, for a file. The server keeps that
    /// of its shells itself.
    private static func window(_ wc: WindowController, scrollback: Bool = true) -> Window {
        // (No `isVisible` guard — by the time AppKit dispatches willClose /
        // willTerminate, our windows may be flagged not-visible even though
        // their state is still meaningful.)
        let tabs: [Tab] = wc.state.tabs.map { tab in
            let leaves = tab.paneTree.root.leaves()
            let activeIdx = leaves.firstIndex(where: {
                $0.id == tab.paneTree.activePaneID
            })
            return Tab(title: tab.title,
                customTitle: tab.customTitle,
                cwd: tab.paneTree.activePane?.cwd,
                indexLabel: tab.indexLabel,
                tree: tab.paneTree.root.toSnapshot(scrollback: scrollback && wc.state.host == nil),
                groupID: tab.groupID?.uuidString,
                activePaneIndex: activeIdx)
        }
        return Window(
            frame: NSStringFromRect(wc.window.frame),
            tabs: tabs,
            selectedIndex: wc.state.tabs.firstIndex { $0.id == wc.state.selectedID } ?? 0,
            themeID: wc.state.theme.fixed,
            themeFollowsSystem: wc.state.theme.followsSystem,
            lightThemeID: wc.state.theme.light,
            darkThemeID: wc.state.theme.dark,
            sessionID: wc.state.sessionID.uuidString,
            label: wc.state.sessionLabel,
            host: wc.state.host,
            groups: groups(of: tabs, in: TabGroupStore.shared.groups),
            rests: wc.isResting && wc.state.hasTabsOut ? true : nil
        )
    }

    /// For a window whose app goes to the background.
    static func away(_ wc: WindowController) -> Away.Window {
        var record = window(wc, scrollback: false)
        record.settled = wc.state.settledRegroups
        record.revision = wc.state.layoutRevision
        return Away.Window(record: record, isMiniaturized: wc.window.isMiniaturized,
                           isFresh: wc.state.isFresh, machines: wc.state.machines)
    }

    /// Encode + atomically write a snapshot. The IO half of `save`,
    /// split out so the round-trip is exercisable without live windows.
    /// A snapshot identical to the last one written to the same path is
    /// skipped, so the periodic autosave costs no disk write while nothing
    /// changes.
    static func write(_ snap: Snapshot) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(snap) else { return }
        if let last = lastWritten, last.path == path, last.data == data,
           FileManager.default.fileExists(atPath: path) { return }
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir,
                                                  withIntermediateDirectories: true)
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            lastWritten = (path, data)
        } catch {
            lastWritten = nil
        }
    }

    private static var lastWritten: (path: String, data: Data)?

    static func load() -> Snapshot? {
        // Another instance owns these windows and is still in them: open
        // clean rather than a second copy of someone else's session.
        guard InstanceState.ownsSession else { return nil }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data),
              !snap.windows.isEmpty
        else { return nil }
        guard snap.stateHome == nil || snap.stateHome == InstanceState.home else {
            clog("conterm: session written by \(snap.stateHome ?? "?") — not ours to restore")
            return nil
        }
        return snap
    }

    static func clear() {
        guard InstanceState.ownsSession else { return }
        try? FileManager.default.removeItem(atPath: path)
        lastWritten = nil
    }
}
