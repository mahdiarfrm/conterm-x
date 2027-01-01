import AppKit
import CxCore
import SwiftUI

/// The sessions the server holds that no window of this app shows: windows
/// closed with their shells left running, and shells whose session was lost.
/// Read when the palette lists them, and after anything that changes them.
@MainActor
final class DetachedSessions: ObservableObject {
    static let shared = DetachedSessions()
    @Published private(set) var rows: [Cx.SessionInfo] = []
    /// Machines whose sessions can't be listed, and why.
    @Published private(set) var unreachable: [(host: String, error: String)] = []
    /// Every session by the machine that keeps it, this one first. Those that a
    /// window shows are there too.
    @Published private(set) var machines: [Machine] = []

    struct Machine: Identifiable, Equatable {
        /// Nil for this one.
        var host: String?
        var error: String?
        var sessions: [Cx.SessionInfo]
        var id: String { host ?? "" }
    }

    private var sessions: [Cx.SessionInfo] = []
    private var panes: [Cx.PaneInfo] = []
    private var listed: Double?
    /// When a machine was asked for the list that is known, by the clock of
    /// `Pulse`. What was said since may not be in it.
    func listed(on host: String?) -> Double? { host.map { RemoteHosts.shared.hosts[$0]?.listed } ?? listed }

    /// Sessions this app let go of a moment ago. A closed window's surfaces
    /// are freed a couple of seconds later, and until then the server still
    /// counts them as someone looking.
    private var released: [String: Date] = [:]
    func noteReleased(_ id: String) { released[id] = Date() }

    /// The ones with something running, which the window offers.
    var running: [Cx.SessionInfo] { rows.filter(\.isRunning) }

    /// Reads this Mac's own once whatever is going on has settled. One look
    /// answers for all that asked before it.
    func refreshSoon() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
            waiting = false
            read()
        }
    }
    private var waiting = false

    /// Before the windows are there, so that their tabs have their names from the
    /// start.
    func readPanes() {
        let at = Pulse.now
        if let now = CxServer.panes() { (panes, listed) = (now, at) }
    }

    private func read() {
        guard CxServer.toolPath != nil else { return update() }
        CxServer.tell(.init(op: .sessions)) { [self] in sessions = $0?.sessions ?? [] }
        let at = Pulse.now
        CxServer.tell(.init(op: .list)) { [self] in
            panes = $0?.panes ?? []
            if $0 != nil { listed = at }
            update()
        }
    }

    func refresh() {
        read()
        // These answer later, and `update` runs again then.
        RemoteHosts.shared.refresh()
    }

    /// Without the machines that couldn't be reached: for asking again and
    /// again, which one that refuses may take for an attack.
    func refreshReachable() {
        read()
        for (name, host) in RemoteHosts.shared.hosts where host.error == nil { RemoteHosts.shared.refresh(name) }
    }

    /// Lists again from what is already known.
    func update() {
        let states = (NSApp?.delegate as? AppDelegate)?.windows.map(\.state) ?? []
        let shown = Set(states.map(\.sessionID.uuidString))
        let shownPanes = Set(states.flatMap(\.tabs).flatMap { $0.paneTree.root.leaves() }.map(\.id.uuidString))
            .union(UndoClose.waiting.keys.map(\.uuidString))
            .union(QuickTerminal.shared.shells.map(\.uuidString))
            // In a session of another machine than the one that lists them.
            .union(sessions.flatMap { $0.hosts?.keys.map { $0 } ?? [] })
            .union(RemoteHosts.shared.hosts.values.flatMap(\.sessions).flatMap { $0.hosts?.keys.map { $0 } ?? [] })
        let hosts = RemoteHosts.shared.hosts.sorted { $0.key < $1.key }
        // What an unreachable machine last had can't be opened now.
        var rows = Self.merged(Self.rows(sessions: sessions, panes: panes, shownSessions: shown, shownPanes: shownPanes),
                           hosts.filter { $0.value.error == nil }.map { host, h in
            (host, Self.rows(sessions: h.sessions, panes: h.panes, shownSessions: shown, shownPanes: shownPanes))
        })
        unreachable = hosts.compactMap { host, h in h.error.map { (host, $0) } }
        released = released.filter { $0.value.timeIntervalSinceNow > -5 }
        for i in rows.indices where released[rows[i].id] != nil { rows[i].attached = 0 }
        let known = Dictionary(uniqueKeysWithValues: hosts.map { ($0.key, $0.value.error) })
        var machines = Self.byMachine(
            Self.rows(sessions: sessions, panes: panes, shownSessions: [], shownPanes: shownPanes),
            hosts.map { host, h in (host, Self.rows(sessions: h.sessions, panes: h.panes, shownSessions: [], shownPanes: shownPanes)) })
        for i in machines.indices {
            machines[i].error = machines[i].host.flatMap { known[$0] ?? nil }
            for j in machines[i].sessions.indices where released[machines[i].sessions[j].id] != nil { machines[i].sessions[j].attached = 0 }
        }
        // Named only now, so that they stay in place as that changes.
        for i in rows.indices { rows[i].title = title(of: rows[i]) }
        for i in machines.indices {
            for j in machines[i].sessions.indices { machines[i].sessions[j].title = title(of: machines[i].sessions[j]) }
        }
        MachineIcons.shared.learn(nil)
        for m in machines where m.error == nil { m.host.map(MachineIcons.shared.learn) }
        if machines != self.machines { withAnimation(Theme.Spring.snappy) { self.machines = machines } }
        // Asked for after every event, and most change nothing.
        if rows != self.rows { withAnimation(Theme.Spring.snappy) { self.rows = rows } }
        Elsewhere.shared.fetchNew()
        (NSApp?.delegate as? AppDelegate)?.sessions.catchUp()
        // Reads the lists above: an agent may wait already when its session is
        // first heard of, and nothing else might change for long.
        WaitingAgents.shared.refresh()
    }

    /// On this Mac, and on each machine that can be reached.
    var allPanes: [Cx.PaneInfo] {
        panes + RemoteHosts.shared.hosts.values.filter { $0.error == nil }.flatMap(\.panes)
    }

    func pane(_ id: String, on host: String?) -> Cx.PaneInfo? {
        (host.map { RemoteHosts.shared.hosts[$0]?.panes ?? [] } ?? panes).first { $0.id == id }
    }

    /// It is elsewhere than when it was listed.
    func note(_ site: Cx.Site, of pane: String, on host: String?) {
        if let host { return RemoteHosts.shared.note(site, of: pane, on: host) }
        panes.firstIndex { $0.id == pane }.map { panes[$0].site = site }
    }

    /// What the programs of a machine's panes offer beside their terminal.
    func streams(on host: String?) -> [String: [String]] {
        let all = host.map { RemoteHosts.shared.hosts[$0]?.sessions ?? [] } ?? sessions
        return all.reduce(into: [:]) { out, s in out.merge(s.streams ?? [:]) { a, _ in a } }
    }

    struct Agent {
        let status: AgentStatus
        /// What it was asked for, or else where it is.
        let about: String?
        let topic: String?
        let session: String
        let place: PanePlace
    }

    /// The agents in all sessions, those that need you first.
    var agents: [Agent] {
        let all = machines.filter { $0.error == nil }.flatMap { m in
            m.sessions.flatMap { s in s.panes.compactMap { id -> Agent? in
                guard let p = pane(id, on: m.host), let agent = p.agent, let pane = UUID(uuidString: id) else { return nil }
                let phase: AgentStatus.Phase = switch agent.phase {
                case .attention: .attention
                case .working: .working
                case .ready: .ready
                }
                return Agent(status: .init(phase: phase, tool: AgentTool(rawValue: agent.tool) ?? .generic),
                             about: [Elsewhere.topic(of: p) ?? s.name, m.host.map { MachineName.text($0) }].compactMap { $0 }.joined(separator: " · "),
                             topic: Elsewhere.topic(of: p), session: s.name,
                             place: PanePlace(pane: pane, session: s.id, host: m.host))
            } }
        }
        return all.filter { $0.status.phase == .attention } + all.filter { $0.status.phase != .attention }
    }

    private func title(of s: Cx.SessionInfo) -> String {
        Elsewhere.title(of: s, s.panes.compactMap { pane($0, on: s.host) })
    }

    static func rows(sessions: [Cx.SessionInfo], panes: [Cx.PaneInfo],
                     shownSessions: Set<String>, shownPanes: Set<String>) -> [Cx.SessionInfo] {
        let recorded = Set(sessions.flatMap(\.panes))
        // A shell with no record would otherwise run on unseen. Attached ones
        // are in use somewhere, and only a UUID can become a pane here.
        let loose = panes.filter {
            !$0.attached && !recorded.contains($0.id) && !shownPanes.contains($0.id)
                && UUID(uuidString: $0.id) != nil
        }.map(Self.loose)
        // One with a host is only a note of a window; its machine lists it.
        return sessions.filter { $0.host == nil && !shownSessions.contains($0.id) } + loose
    }

    nonisolated static func loose(_ p: Cx.PaneInfo) -> Cx.SessionInfo {
        var s = Cx.SessionInfo(id: p.id, label: nil, title: p.title ?? "Shell", cwd: p.cwd, tabs: 1,
                               panes: [p.id], open: false, updated: p.created)
        s.live = 1
        s.attached = 0
        return s
    }

    /// Ours, then each machine's. One machine known by two names is listed once.
    static func merged(_ local: [Cx.SessionInfo], _ remote: [(host: String, rows: [Cx.SessionInfo])]) -> [Cx.SessionInfo] {
        var seen = Set(local.map(\.id))
        return local + remote.flatMap { host, rows in
            rows.filter { seen.insert($0.id).inserted }.map { r in
                var r = r
                r.host = host
                return r
            }
        }
    }

    /// The same, apart. A machine without sessions is still one to go to.
    static func byMachine(_ local: [Cx.SessionInfo], _ remote: [(host: String, rows: [Cx.SessionInfo])]) -> [Machine] {
        let all = Dictionary(grouping: merged(local, remote)) { $0.host }
        // In an order that stays while they are used. An older machine has no
        // numbers, and what stands for a session of another one neither.
        return ([nil] + remote.map { $0.host }).map { host in
            Machine(host: host, sessions: (all[host] ?? []).sorted {
                ($0.number ?? .max, $0.name.lowercased(), $0.id) < ($1.number ?? .max, $1.name.lowercased(), $1.id)
            })
        }
    }

    /// Where to go on when a machine is chosen and no session: the one that was
    /// left for another machine, one that is a window there, or the largest. A
    /// shell somebody opened for a moment is newer than any, and not what is
    /// meant. `host`: as whoever lists them calls the machine, nil if it is
    /// their own.
    nonisolated static func first(of all: [Cx.SessionInfo], on host: String? = nil, last: String? = nil, gone: Set<String> = []) -> Cx.SessionInfo? {
        // One whose shells have ended is only gone back to if there is no other.
        func rank(_ s: Cx.SessionInfo) -> (Int, Int, Int, Int, Date) { ((s.live ?? 0) > 0 ? 1 : 0, s.id == last ? 1 : 0, s.open ? 1 : 0, s.panes.count, s.updated) }
        return all.filter { $0.host == host && !gone.contains($0.id) }.max { rank($0) < rank($1) }
    }

    /// Those that are about to end, unless a window opens one again.
    static var unused: Set<String> = []
    /// Those that were ended for it. A list that was on its way may have them.
    private(set) static var ended: Set<String> = []

    /// At its first prompt. What isn't known counts as
    /// used. A shell that doesn't report its commands still shows by what it
    /// printed after its start that there were some.
    nonisolated static func isUnused(_ p: Cx.PaneInfo) -> Bool {
        guard let changed = p.changed, changed - p.created.timeIntervalSince1970 < 5 else { return false }
        return p.running == false && p.command == nil && p.exitCode == nil && p.agent == nil && p.type == nil && p.label == nil
    }

    /// The program a pane ran last, by its name only: what follows it can hold
    /// a password.
    static func command(of pane: UUID, on host: String?, then: @escaping @MainActor (String?) -> Void) {
        let name: (Cx.Reply?) -> String? = { r in
            r?.panes?.first { $0.id == pane.uuidString }?.command.flatMap { Running.name(of: $0) }
        }
        if let host { RemoteHosts.shared.send(.init(op: .list), to: host) { then(name(try? $0.get())) } }
        else { CxServer.tell(.init(op: .list)) { then(name($0)) } }
    }

    private static let leftKey = "conterm.leftSessions"
    /// Those that windows went away from, the one left last at the end.
    static var left: [String] { InstanceState.defaults.stringArray(forKey: leftKey) ?? [] }

    /// What a window goes back to when the session `id` ends in it: the one left
    /// last that still runs. Where none was left, the newest of the same machine
    /// or of this Mac. One of another machine that was never open here is not
    /// gone back to.
    nonisolated static func before(_ id: String, on host: String?, of all: [Cx.SessionInfo], left: [String], gone: Set<String> = []) -> Cx.SessionInfo? {
        let there = all.filter { $0.isRunning && $0.id != id && !gone.contains($0.id) }
        return left.reversed().lazy.compactMap { l in there.first { $0.id == l } }.first
            ?? there.filter { $0.host == nil || $0.host == host }.max { ($0.host == host ? 1 : 0, $0.updated) < ($1.host == host ? 1 : 0, $1.updated) }
    }

    private static let lastKey = "conterm.lastSessions"
    /// The session last shown here of each machine; "" is this one.
    static func last(on host: String?) -> String? {
        (InstanceState.defaults.dictionary(forKey: lastKey) as? [String: String])?[host ?? ""]
    }
    static func remember(_ id: String, on host: String?) {
        InstanceState.defaults.set(Array((left.filter { $0 != id } + [id]).suffix(30)), forKey: leftKey)
        var all = InstanceState.defaults.dictionary(forKey: lastKey) as? [String: String] ?? [:]
        guard all[host ?? ""] != id else { return }
        all[host ?? ""] = id
        InstanceState.defaults.set(all, forKey: lastKey)
    }

    /// Ends a session that was opened and left without a key typed in it, or
    /// each look at another machine would leave a shell behind. The server is
    /// asked, as something else may have used it meanwhile, and again while
    /// somebody looks at it: a window lets go of its shells only some time
    /// after it closed.
    static func endIfUnused(_ id: String, pane: UUID, on host: String?, tries: Int = 4) {
        unused.insert(id)
        let answered: @MainActor (Cx.Reply?) -> Void = { r in
            // Gone back to meanwhile.
            guard unused.remove(id) != nil else { return }
            // Ending a session ends all in it, also what was added meanwhile.
            guard let all = r?.panes, let p = all.first(where: { $0.id == pane.uuidString }), isUnused(p),
                  p.session == id, all.count(where: { $0.session == id }) == 1 else { return }
            guard p.viewers ?? 0 == 0 else {
                if tries > 1 { endIfUnused(id, pane: pane, on: host, tries: tries - 1) }
                return
            }
            ended.insert(id)
            if let host { return RemoteHosts.shared.end(id, panes: [pane.uuidString], on: host) }
            CxServer.end(id, panes: [pane.uuidString])
            SessionStore.forgetSent(id)
            shared.refreshSoon()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if let host { RemoteHosts.shared.send(.init(op: .list), to: host) { answered(try? $0.get()) } }
            else { CxServer.tell(.init(op: .list), then: answered) }
        }
    }

    /// End a listed session, wherever it is.
    static func end(_ s: Cx.SessionInfo) {
        if let host = s.host { RemoteHosts.shared.end(s.id, panes: s.panes, on: host) }
        else { CxServer.end(s.id, panes: s.panes) }
        for (pane, host) in s.hosts ?? [:] { UUID(uuidString: pane).map { RemoteHosts.shared.kill($0, on: host) } }
        SessionStore.forgetSent(s.id)
        shared.refreshSoon()
    }

    /// Asked only when something is still running in it.
    static func confirmEnd(_ s: Cx.SessionInfo) {
        guard (s.live ?? 0) > 0 else { return end(s) }
        DropAlert(topic: "Sessions", title: "End “\(s.name)”?",
                  message: "\(summary(s)). Anything running in it stops.",
                  tone: .bad, buttons: ["End Session", "Cancel"]).ask { if $0 == 0 { end(s) } }
    }

    /// What a list in a window offers: those that ended are in the palette's
    /// only, where they can be told from the rest and removed.
    /// The one shown comes first, with its tabs.
    nonisolated static func listed(_ all: [Cx.SessionInfo], showing id: String) -> [Cx.SessionInfo] {
        all.filter { $0.id == id } + all.filter { $0.isRunning && $0.id != id }
    }

    static func matches(_ s: Cx.SessionInfo, _ query: String) -> Bool {
        query.isEmpty || s.number.map(String.init) == query
            || [s.name, s.title, s.cwd ?? "", s.host ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// Where it is on a screen already, if anywhere.
    static func whereabouts(_ s: Cx.SessionInfo) -> String? {
        if (NSApp?.delegate as? AppDelegate)?.shows(s) == true { return "in another window" }
        return s.host != nil && s.open ? "open there" : (s.attached ?? 0) > 0 ? "in use elsewhere" : nil
    }

    /// The window's own, as its server has it.
    func session(of state: AppState) -> Cx.SessionInfo? {
        machines.first { $0.host == state.host }?.sessions.first { $0.id == state.sessionID.uuidString }
    }

    /// "3 tabs · 5 shells", or what is left of it.
    static func size(_ s: Cx.SessionInfo) -> String {
        let live = s.live ?? 0
        let shells = live == 0 ? "not running"
            : live < s.panes.count ? "\(live) of \(s.panes.count) shells running"
            : live == 1 ? "1 shell" : "\(live) shells"
        return [s.tabs > 1 ? "\(s.tabs) tabs" : nil, shells].compactMap { $0 }.joined(separator: " · ")
    }

    nonisolated static func says(_ a: Cx.Agent) -> String {
        let name = AgentTool(rawValue: a.tool)?.displayName ?? AgentTool.generic.displayName
        return switch a.phase {
        case .attention: "\(name) needs you"
        case .working: "\(name) is working"
        case .ready: "\(name) is ready"
        }
    }

    /// Its size, led by the agent in it.
    static func summary(_ s: Cx.SessionInfo) -> String {
        [s.agent.map(says), size(s), s.host.map { "on \(CxRemote.display($0))" }].compactMap { $0 }.joined(separator: " · ")
    }
}

extension Cx.SessionInfo {
    /// Whether a shell in it is alive. Without one it is only a record, which
    /// opening starts again.
    var isRunning: Bool { (live ?? 0) > 0 }
}
