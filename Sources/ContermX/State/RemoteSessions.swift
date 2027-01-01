import AppKit
import CxCore

/// Windows whose shells are on another machine.
extension AppDelegate {
    func startRemoteHosts() {
        let hosts = RemoteHosts.shared
        hosts.onEvent = { [weak self] host, e in self?.sessions.handle(e, from: host) }
        hosts.onConnect = { [weak self] host in
            // What changed on either side while it was out of reach is settled
            // by sending the record again.
            for wc in self?.windows ?? [] where wc.state.host == host { SessionStore.forgetSent(wc.state.sessionID.uuidString) }
            CxServer.layoutChanged()
            BlockModel.reconnected(to: host)
            BlockModel.learnTypes(of: host)
        }
        hosts.onRecord = { [weak self] host, there in
            guard let wc = self?.windows.first(where: { $0.state.host == host && $0.state.sessionID.uuidString == there.id })
            else { return }
            if there.revision != nil {
                if let lacks = there.changes { wc.state.take(lacks, upTo: there.revision) }
                else { SessionStore.nothingLacks(wc.state, upTo: there.revision) }
            } else {
                there.added?.forEach(wc.state.adopt)
                there.regroups?.forEach { wc.state.regroup($0) }
            }
            if wc.state.sessionLabel != there.label { wc.state.sessionLabel = there.label }
        }
        hosts.rewatch = { [weak self] in self?.watchRemoteHosts() }
        watchRemoteHosts()
        AutoConnect.shared.start()
        TailnetModel.shared.follow()
    }

    /// Also those of windows that are only away: their agents still have news.
    func watchRemoteHosts() {
        RemoteHosts.shared.watch(windows.reduce(into: (away?.machines ?? []).union(kept.machines)) { $0.formUnion($1.state.machines) })
    }

    /// For a window that asked a machine for a session and waits: whether it
    /// still wants the answer. Not once it was sent elsewhere or closed, or the
    /// answer would open in a window of its own.
    private func trip(of old: AppState?) -> () -> Bool {
        guard let old, controller(of: old) != nil else { return { true } }
        old.trip += 1
        let mine = old.trip
        return { [weak self, weak old] in old.map { $0.trip == mine && self?.controller(of: $0) != nil } ?? false }
    }

    /// The window stays where it is.
    func turnBack(_ old: AppState?) { if let old { old.crossing.stop(old) } }

    /// The window is on its way: what was last seen of the session fills it.
    func cross(_ old: AppState?, to s: Cx.SessionInfo?, on host: String?, at pane: UUID?, from: CGRect) {
        guard let old, controller(of: old) != nil, old.crossing.way == nil else { return }
        // One that ends falls away from before what comes, and from this Mac that
        // is there at once.
        guard host != nil || old.closeOutcome == .detach else { return }
        old.crossing.start(to: host.map(CxRemote.display) ?? s.map { $0.label ?? $0.title } ?? "", s.flatMap { Elsewhere.shared.opening($0, at: pane) }, from: from, in: old)
    }

    /// Shows what is going on over there: see `DetachedSessions.first`. A new
    /// session only if there is none. Nil is this Mac.
    func connect(to host: String?, instead old: AppState? = nil) {
        let isWanted = trip(of: old)
        guard let host else {
            // Asked for now: what was listed last may be from before they were read.
            CxServer.tell(.init(op: .sessions)) { [weak self, weak old] r in
                guard let self, isWanted() else { return }
                let last = DetachedSessions.last(on: nil)
                // A shell that no session has is only in the list, which goes by
                // the shell's own ID. The rest of the list may be out of date.
                let listed = (DetachedSessions.shared.machines.first { $0.host == nil }?.sessions ?? []).filter { $0.panes == [$0.id] }
                if let s = DetachedSessions.first(of: r?.sessions ?? [], last: last, gone: DetachedSessions.ended) ?? DetachedSessions.first(of: listed, last: last, gone: DetachedSessions.ended) { openSession(s, instead: old) }
                else { openNewWindow(instead: controller(of: old)) }
            }
            return
        }
        guard CxServer.toolPath != nil, CxRemote.isValid(host) else { turnBack(old); return Sounds.play(.error) }
        if let all = RemoteHosts.shared.current(host), let s = DetachedSessions.first(of: all, last: DetachedSessions.last(on: host), gone: DetachedSessions.ended) {
            RemoteHosts.shared.remember(host)
            return openRemoteSession(s.id, on: host, instead: old)
        }
        RemoteHosts.shared.send(.init(op: .sessions), to: host, now: true) { [weak self, weak old] r in
            guard let self, isWanted() else { return }
            switch r {
            case .failure(let e):
                turnBack(old)
                DropAlert(topic: "Sessions", title: "Can't reach \(CxRemote.display(host))", message: "\(e)", tone: .bad).ask()
            case .success(let r):
                // Not before it answers: a name typed wrong would stay listed.
                RemoteHosts.shared.remember(host)
                RemoteHosts.shared.refresh(host)
                if let s = DetachedSessions.first(of: r.sessions ?? [], last: DetachedSessions.last(on: host), gone: DetachedSessions.ended) { openRemoteSession(s.id, on: host, instead: old) }
                else { openNewSession(on: host, instead: old) }
            }
        }
    }

    func openNewSession(on host: String, instead old: AppState? = nil) {
        guard CxServer.toolPath != nil, CxRemote.isValid(host) else { return Sounds.play(.error) }
        RemoteHosts.shared.remember(host)
        openNewWindow(restore: SessionStore.window(newOn: host), instead: controller(of: old))
        CxServer.layoutChanged()
    }

    /// A session by its ID, on the machine that keeps it.
    func openSession(_ id: String, on host: String?, instead old: AppState? = nil) {
        if let host { return openRemoteSession(id, on: host, activate: true, instead: old) }
        if let info = CxServer.session(id) { openSession(info, instead: old) }
    }

    // MARK: Links

    func link(to state: AppState, tab: Tab? = nil) -> String {
        let machine = state.host ?? SessionLink.here(tailnet: TailnetModel.shared.here?.name)
        return SessionLink(machine: machine, session: state.sessionID.uuidString, pane: tab?.paneTree.activePane?.id.uuidString).text
    }

    func copyLink(to state: AppState, tab: Tab? = nil) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link(to: state, tab: tab), forType: .string)
    }

    /// Shows what a link names. Links come from anywhere, so one only ever
    /// leads to a session that is there already, on a machine used before.
    func follow(_ link: SessionLink) {
        comeBack(orNew: false)
        let pane = link.pane.flatMap(UUID.init(uuidString:))
        if windows.contains(where: { $0.state.host == nil && $0.state.sessionID.uuidString == link.session }) || CxServer.session(link.session) != nil {
            if let info = CxServer.session(link.session) { openSession(info) }
            guard let wc = windows.first(where: { $0.state.host == nil && $0.state.sessionID.uuidString == link.session }) else { return }
            bring(wc, to: pane)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        if let host = RemoteHosts.shared.hosts.keys.sorted().first(where: link.isOn) {
            return openRemoteSession(link.session, pane: link.pane, on: host, activate: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        let here = link.isOn(SessionLink.here(tailnet: TailnetModel.shared.here?.name))
        DropAlert(topic: "Sessions", title: "Can't open this session",
                  message: here ? "It has ended." : "It is on \(link.machine). Open a session there once, then the link works.", tone: .bad).ask()
    }

    /// Shows a session on `host`, or the shell `pane` when no session has it,
    /// once that machine has said what is in it.
    func openRemoteSession(_ id: String?, pane: String? = nil, on host: String, activate: Bool = false, from: CGRect = .zero, instead old: AppState? = nil) {
        comeBack(orNew: false)
        guard CxRemote.isValid(host) else { turnBack(old); return Sounds.play(.error) }
        // Closed a moment ago, it would end while it is on its way back.
        if let id { ClosedSessions.shared.release(id) }
        let show = { [weak self] (old: AppState?) -> Bool in
            guard let self, let wc = windows.first(where: { wc in
                wc.state.host == host && (wc.state.sessionID.uuidString == id
                    || pane.flatMap(UUID.init(uuidString:)).flatMap(wc.state.pane(id:)) != nil)
            }) else { return false }
            bring(wc, to: pane.flatMap(UUID.init(uuidString:)), instead: old)
            if activate { NSApp.activate(ignoringOtherApps: true) }
            return true
        }
        if show(old) { return }
        if bringKept(id, pane: pane.flatMap(UUID.init(uuidString:)), on: host, instead: old) {
            if activate { NSApp.activate(ignoringOtherApps: true) }
            return
        }
        cross(old, to: DetachedSessions.shared.machines.first { $0.host == host }?.sessions.first { $0.id == id }, on: host, at: pane.flatMap(UUID.init(uuidString:)), from: from)
        let isWanted = trip(of: old)
        // What is different by now comes with the answer to the record that the new
        // window sends.
        if let id, let s = RemoteHosts.shared.record(id, on: host), let window = SessionStore.window(from: s) {
            RemoteHosts.shared.remember(host)
            openNewWindow(restore: SessionStore.aim(window, at: pane.flatMap(UUID.init(uuidString:))), instead: controller(of: old))
            CxServer.layoutChanged()
            _ = show(nil)
            return
        }
        RemoteHosts.shared.refresh(host)
        RemoteHosts.shared.session(id, pane: pane, on: host) { [weak self, weak old] r in
            // It may have been opened while this was on its way.
            // A window that is no longer to go there has another way by now, or none.
            guard let self, isWanted() else { return }
            // The window that comes takes the picture with it.
            guard !show(old) else { return }
            switch r {
            case .failure(let e):
                turnBack(old)
                // The Dock was clicked for it, and there must be something to see.
                if windows.isEmpty, away == nil { openNewWindow() }
                DropAlert(topic: "Sessions", title: "Can't reach \(CxRemote.display(host))", message: "\(e)", tone: .bad).ask()
            case .success(let s):
                guard let s, let window = SessionStore.window(from: s)
                        ?? (s.panes == [s.id] ? SessionStore.window(forLooseShell: s) : nil)
                else {
                    turnBack(old)
                    if windows.isEmpty, away == nil { openNewWindow() }
                    DropAlert(topic: "Sessions", title: "Can't open this session",
                              message: "\(CxRemote.display(host)) no longer has it, or its record can't be read.", tone: .bad).ask()
                    return
                }
                openNewWindow(restore: SessionStore.aim(window, at: pane.flatMap(UUID.init(uuidString:))), instead: controller(of: old))
                CxServer.layoutChanged()
                _ = show(nil)
            }
        }
    }
}
