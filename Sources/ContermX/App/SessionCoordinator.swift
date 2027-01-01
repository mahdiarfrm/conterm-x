import AppKit
import CxCore

/// Between the windows and the servers: carries out what a server reports, and
/// settles what becomes of a session when its window closes or the app quits.
@MainActor
final class SessionCoordinator {
    private unowned let app: AppDelegate
    private var windows: [WindowController] { app.windows }
    /// Set once a quit has saved or cleared the record, so that nothing after it
    /// writes back what was just thrown away.
    private(set) var isDecided = false
    /// Once a minute, so that a crash or a forced quit comes back as of the last
    /// minute. What didn't change isn't written again.
    private var autosave: Timer?
    init(_ app: AppDelegate) { self.app = app }

    func start() {
        startAutosave()
        ServerEvents.shared.onEvent = { [weak self] in self?.handle($0) }
        ServerEvents.shared.onConnect = { [weak self] in
            // A record sent again brings back what was changed meanwhile.
            for wc in self?.windows ?? [] where wc.state.host == nil { SessionStore.forgetSent(wc.state.sessionID.uuidString) }
            CxServer.layoutChanged()
            BlockModel.reconnected(to: nil)
            BlockModel.learnTypes(of: nil)
            Transfers.shared.connect()
        }
        ServerEvents.shared.start()
        app.startRemoteHosts()
        CxServer.saveLayout = { [weak self] in
            self?.saveIfOpen()
            // The first pane of a machine may have come into a window that is open.
            RemoteHosts.shared.rewatch?()
        }
    }

    private func startAutosave() {
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.saveIfOpen() } }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        autosave = timer
    }

    // MARK: The record

    /// Not once a quit or a closing window has decided what the record holds,
    /// which may be nothing.
    private func saveIfOpen() {
        if !isDecided, !windows.isEmpty { save() }
    }

    /// Without "remember windows" the sessions are still recorded, as detached:
    /// their shells run on, and something has to lead back to them.
    private func save(waits: Bool = false) {
        let remember = app.prefs?.rememberWindowState == true
        if remember || CxServer.toolPath != nil { SessionStore.save(windows: windows, open: remember, waits: waits) }
    }

    /// The windows are about to close and the app stays. Recorded as open, so
    /// that they are back also if the app ends meanwhile.
    func pause() {
        autosave?.invalidate()
        autosave = nil
        save(waits: true)
        for wc in windows {
            noteAgents(of: wc)
            let id = wc.state.sessionID.uuidString
            DetachedSessions.shared.noteReleased(id)
            DetachedSessions.remember(id, on: wc.state.host)
            // Others may change the record before the window sends it again.
            SessionStore.forgetSent(id)
        }
    }

    func resume() { startAutosave() }

    /// The app quits as it is.
    func quit() {
        if !windows.isEmpty { save(waits: true) }
        isDecided = true
    }

    /// Ends every session of this Mac, in a window or not. What windows show of
    /// other machines runs on there.
    func quitAndEndAll() {
        let ours = windows.filter { $0.state.host == nil }
        let shown = Set(ours.map(\.state.sessionID.uuidString))
        SessionStore.save(windows: windows.filter { $0.state.host != nil }, open: false, waits: true)
        SessionStore.clear()
        (CxServer.sessions() ?? []).filter { !shown.contains($0.id) }.forEach(DetachedSessions.end)
        for wc in ours {
            ClosedSessions.end(.init(wc.state))
            TabWindows.forget(wc.state.sessionID)
        }
        QuickTerminal.shared.end()
        isDecided = true
    }

    /// For a quit that asked nobody.
    func saveAtTheEnd() {
        if !isDecided, !windows.isEmpty { save(waits: true) }
        CxServer.finish()
    }

    // MARK: What servers report

    private var heard = HeardAgents()

    /// `host`: the machine it happened on, when not this one.
    func handle(_ e: Cx.Event, from host: String? = nil) {
        switch e.event {
        case .opened, .exited, .renamed, .agent, .placed, .arranged:
            if let host { RemoteHosts.shared.refreshSoon(host) } else { DetachedSessions.shared.refreshSoon() }
        default: break
        }
        let wc = windows.first { $0.state.sessionID.uuidString == e.session && $0.state.host == host }
        // Numbered by the server, whatever else the event says for apps that
        // don't know of it.
        if let c = e.change, let wc { return wc.state.take(c) }
        switch e.event {
        case .arranged: break
        case .placed:
            if let p = e.placement { wc?.state.adopt(p) }
        case .show, .focus:
            // Another machine's are for the app over there.
            guard host == nil else { return }
            if let there = e.host {
                if InstanceState.ownsSession || windows.contains(where: { $0.state.host == there }) {
                    app.openRemoteSession(e.session, pane: e.pane, on: there, activate: true)
                }
                return
            }
            // With two copies running, the one showing it answers, else the
            // one that keeps the session.
            guard let id = e.session, wc != nil || InstanceState.ownsSession,
                  let info = CxServer.session(id) else { return }
            app.openSession(info)
            NSApp.activate(ignoringOtherApps: true)
            if let pane = e.pane.flatMap(UUID.init(uuidString:)) {
                windows.first { $0.state.sessionID.uuidString == id }?.state.jumpToPane(pane)
            }
        case .act:
            if let id = e.pane.flatMap(UUID.init(uuidString:)) {
                // For one pane, in whichever window has it.
                let words = (e.command ?? "").split(separator: " ").map(String.init)
                window(with: id, on: host)?.arrange(id, words)
            } else if host == nil, InstanceState.ownsSession, let name = e.command { app.performAction(name) }
        case .regrouped:
            if let r = e.regroup, let wc { wc.state.regroup(r) }
            else if host == nil, InstanceState.ownsSession, let id = e.session { SessionStore.settleRegroups(of: id) }
        case .renamed:
            if let wc, wc.state.sessionLabel != e.label { wc.state.sessionLabel = e.label }
        case .agent: agentReported(e, from: host)
        case .work: worked(e, on: host)
        case .site:
            guard let site = e.site, let id = e.pane.flatMap(UUID.init(uuidString:)) else { return }
            // A window that opens it later has this from the list.
            DetachedSessions.shared.note(site, of: id.uuidString, on: host)
            let aside = app.kept.all.lazy.map(\.state).first { s in s.pane(id: id).map { s.host(of: $0) == host } ?? false }
            guard let state = window(with: id, on: host) ?? aside, let pane = state.pane(id: id) else { return }
            if pane.hear(site, on: host) { state.renamed(pane) }
        case .tool:
            guard let id = e.pane.flatMap(UUID.init(uuidString:)), let pane = window(with: id, on: host)?.pane(id: id),
                  pane.agent.phase != .idle, let call = e.text.flatMap(AgentToolEvent.parse) else { return }
            pane.applyToolEvent(call)
            AgentCenter.shared.scheduleToolEnrichment()
        case .exited:
            e.pane.map { heard.forget($0, on: host) }
            // A shell's own surface says when it ends; a block has none.
            if let id = e.pane.flatMap(UUID.init(uuidString:)),
               window(with: id, on: host)?.pane(id: id)?.content?.seesItsEnd != true { closeEnded(id, on: host) }
        case .block:
            BlockModel.take(e, from: host)
            if e.name == "notice" { noticed(e, from: host) }
            // One in a session of another machine: its own knows of no pane that ends.
            if e.name == "closed", let id = e.block.flatMap(UUID.init(uuidString:)),
               window(with: id, on: host)?.pane(id: id)?.host != nil { closeEnded(id, on: host) }
        case .asked:
            guard let ask = e.text, let id = e.block.flatMap(UUID.init(uuidString:)) else { return }
            Task { [weak self] in
                // Its pane may be on its way here just as well.
                for _ in 0..<40 {
                    guard let self else { return }
                    if let pane = window(with: id, on: host)?.pane(id: id) { pane.blockModel(on: host)?.asked(ask); return }
                    try? await Task.sleep(for: .seconds(0.1))
                }
            }
        case .browse:
            // The window showing it opens it, or whoever is in charge.
            // Another machine may have something opened here only while a window
            // has to do with it: it is followed without one, too.
            guard let what = e.text, wc != nil || InstanceState.ownsSession,
                  host.map({ h in windows.contains { $0.state.machines.contains(h) } }) ?? true else { return }
            FarFiles.open(what, from: host) { [weak self] in self?.app.notifications?.post(tool: .generic, title: $0, message: $1) }
        case .command:
            guard let id = e.pane.flatMap(UUID.init(uuidString:)), let state = window(with: id, on: host), let pane = state.pane(id: id) else { return }
            pane.hear(command: e.command, exit: e.exitCode, did: e.did) { [weak state] in state?.renamed(pane) }
            if e.exitCode != nil { pane.looksHome { [weak state] in state?.renamed(pane) } }
        case .opened, .connection, .output: break
        }
    }

    /// A block has something to say, which can be in a session without a window.
    private func noticed(_ e: Cx.Event, from host: String?) {
        guard let title = e.data?["title"]?.text, let id = (e.data?["pane"]?.text ?? e.block).flatMap(UUID.init(uuidString:)) else { return }
        let state = window(with: id, on: host), pane = state?.pane(id: id)
        guard pane != nil || InstanceState.ownsSession else { return }
        app.notifications?.post(tool: .generic, briefing: .agent, title: title, message: e.data?["text"]?.text ?? "", place: pane.flatMap { state?.place(of: $0) },
                                pane: .init(pane: id, session: e.session, host: host), sound: e.data?["asks"]?.flag == true ? .attention : .done)
    }

    private func worked(_ e: Cx.Event, on host: String?) {
        guard let w = e.work, let id = e.pane.flatMap(UUID.init(uuidString:)), let state = window(with: id, on: host), let pane = state.pane(id: id) else { return }
        let was = pane.work
        pane.hear(w)
        // Of all others the terminal tells, and it knows how they ended.
        guard w.isOver == true, w.isFar == true, was?.name != nil else { return }
        let result = Pane.CommandResult(exitCode: -1, durationNs: UInt64(w.ran * 1e9), at: Date())
        pane.lastCommand = result
        state.commandEnded(in: pane, result, name: Running.name(of: w.command))
    }

    private func window(with pane: UUID, on host: String?) -> AppState? {
        windows.lazy.map(\.state).first { s in s.pane(id: pane).map { s.host(of: $0) == host } ?? false }
    }
    private func closeEnded(_ pane: UUID, on host: String?) {
        guard let state = window(with: pane, on: host),
              let tab = state.tabs.first(where: { $0.paneTree.root.findLeaf(of: pane) != nil }) else { return }
        state.closePane(tab: tab, paneID: pane, exited: true)
    }

    private func agentReported(_ e: Cx.Event, from host: String?) {
        guard let id = e.pane else { return }
        let lists = DetachedSessions.shared
        let before = heard.known(id, on: host, lists.listed(on: host), inList: lists.pane(id, on: host)?.agent?.phase)
        if let uuid = UUID(uuidString: id), let state = window(with: uuid, on: host), let shown = state.pane(id: uuid) {
            heard.hear(id, on: host, e.agent?.phase)
            // The server also speaks of one when something else about it changed.
            state.agent(in: shown, e.agent, isNews: shown.agent.phase != .idle || before.map { $0 != e.agent?.phase } ?? false)
            return
        }
        // Closed a moment ago; what it still does is no news.
        guard UUID(uuidString: id).map({ UndoClose.waiting[$0] == nil }) ?? true else { return }
        heard.hear(id, on: host, e.agent?.phase)
        // One not heard of before has been at it for who knows how long.
        guard let before, InstanceState.ownsSession, let agent = e.agent, let session = e.session,
              agent.phase != before, let notifications = app.notifications else { return }
        let tool = AgentTool(rawValue: agent.tool) ?? .generic
        let record = host.map { h in RemoteHosts.shared.hosts[h]?.sessions.first { $0.id == session } } ?? CxServer.session(session)
        let info = DetachedSessions.shared.pane(id, on: host)
        let place = [record?.label, info?.cwd.map(Elsewhere.folder), MachineName.text(host)].compactMap { $0 }.joined(separator: " · ")
        let topic = info.flatMap { Elsewhere.topic(of: $0) }, pane = UUID(uuidString: id).map { PanePlace(pane: $0, session: session, host: host) }
        if agent.phase == .attention {
            notifications.post(tool: tool, title: "\(tool.displayName) needs you", message: topic ?? "Waiting for your input", place: place, pane: pane, sound: .attention)
        } else if agent.phase == .ready, before == .working {
            let stopped = agent.stopped == true
            notifications.post(tool: tool, title: "\(tool.displayName) \(stopped ? "stopped" : "finished")",
                               message: topic ?? (stopped ? "Before it was done" : "Its answer is there to read"), place: place, pane: pane)
        }
    }

    /// The lists of all panes are asked for after each change, and again once a
    /// lost connection is back. What was missed meanwhile is in them, and what
    /// the agents of a window do that has just come, also in tabs nobody has
    /// looked at yet: no event tells of that.
    /// `back`: a session that was kept aside. What its agents did meanwhile has
    /// been told already.
    func catchUp(back: AppState? = nil) {
        for state in windows.map(\.state) { state.learnStreams(); state.learnDeeds() }
        for state in windows.map(\.state) {
            for pane in state.tabs.flatMap({ $0.paneTree.root.leaves() }) where pane.type == nil {
                let id = pane.id.uuidString, host = state.host(of: pane)
                if let info = DetachedSessions.shared.pane(id, on: host), let listed = DetachedSessions.shared.listed(on: host) { pane.hear(info.work, listed: listed) }
                guard let info = DetachedSessions.shared.pane(id, on: host), heard.isIn(DetachedSessions.shared.listed(on: host), id, on: host),
                      .init(info.agent) != pane.agent.phase, pane.agent.phase != .interrupted else { continue }
                state.agent(in: pane, info.agent, title: info.title, isNews: state !== back && pane.agent.phase != .idle)
            }
        }
    }

    func label(_ id: String, _ label: String?) {
        if let wc = windows.first(where: { $0.state.sessionID.uuidString == id }) {
            wc.state.sessionLabel = label
        } else if let host = DetachedSessions.shared.rows.first(where: { $0.id == id })?.host {
            RemoteHosts.shared.rename(id, label, on: host)
        } else {
            CxServer.rename(id, label)
            SessionStore.forgetSent(id)
        }
        DetachedSessions.shared.refresh()
    }

    /// What its agents were doing in sight is no news once they are out of it.
    private func noteAgents(of wc: WindowController) {
        for pane in wc.state.tabs.flatMap({ $0.paneTree.root.leaves() }) {
            let phase: Cx.Agent.Phase? = switch pane.agent.phase {
            case .attention: .attention
            case .working: .working
            case .ready, .interrupted: .ready
            case .idle: nil
            }
            heard.hear(pane.id.uuidString, on: wc.state.host(of: pane), phase)
        }
    }

    /// Record or end the session of a window that is closing. The last
    /// window's counts as open, so it is there again at the next launch.
    func settle(_ wc: WindowController) {
        // A quit has decided already, for every window.
        guard !isDecided else { return }
        noteAgents(of: wc)
        let others = windows.filter { $0 !== wc }
        let remember = app.prefs?.rememberWindowState == true
        guard CxServer.toolPath != nil else {
            // Without a server the file lists the windows that remain, or the
            // last one as it closes.
            if !others.isEmpty { if remember { SessionStore.save(windows: others) } }
            else if wc.state.closeOutcome == .detach { if remember { SessionStore.save(windows: [wc]) } }
            else { SessionStore.clear() }
            return
        }
        switch wc.state.closeOutcome {
        case .detach:
            SessionStore.save(windows: [wc], open: others.isEmpty && remember, waits: true)
            let id = wc.state.sessionID.uuidString, panes = wc.state.tabs.flatMap { $0.paneTree.root.leaves() }
            DetachedSessions.shared.noteReleased(id)
            if wc.state.isUnused {
                DetachedSessions.endIfUnused(id, pane: panes[0].id, on: wc.state.host)
            } else { DetachedSessions.remember(id, on: wc.state.host) }
        case .end:
            // The record is what undoing opens again.
            SessionStore.save(windows: [wc], open: false, waits: true)
            DetachedSessions.shared.noteReleased(wc.state.sessionID.uuidString)
            var closed = ClosedSessions.Closed(wc.state)
            closed.wasShared = wc.state.wasShared
            ClosedSessions.shared.keep(closed)
        case .exited:
            if let host = wc.state.host { RemoteHosts.shared.forgetIfDead(wc.state.sessionID.uuidString, on: host) }
            CxServer.forgetIfDead(wc.state.sessionID.uuidString)
            SessionStore.forgetSent(wc.state.sessionID.uuidString)
        }
    }
}
