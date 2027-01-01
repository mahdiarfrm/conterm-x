import AppKit
import CxCore

/// A session that ends gives its window to the one used before it. Without one
/// there is a new one: what ends is the session and not the app.
extension AppDelegate {
    /// The session `state` shows was asked about, and ends. Like a closed tab's,
    /// its shells run on for some seconds in which that can be undone.
    func end(_ state: AppState) {
        guard let wc = controller(of: state) else { return }
        state.closeOutcome = .end
        if goBack(from: wc) { return }
        // Another window is next, or nobody would see this one change.
        guard isOnlyOne(wc) else { return wc.window.close() }
        openNewWindow(instead: wc)
    }

    /// False leaves the window as it is: there is no session to go to, or another
    /// window is there.
    func goBack(from wc: WindowController) -> Bool {
        guard isOnlyOne(wc), let s = sessionBefore(wc.state) else { return false }
        openSession(s, instead: wc.state)
        return controller(of: wc.state) == nil
    }

    /// What there is to say about it before that.
    func after(_ state: AppState) -> EndQuestion.Then {
        guard let wc = controller(of: state), isOnlyOne(wc) else { return .closes }
        guard let s = sessionBefore(state) else { return .isNew }
        return .goesBack(DetachedSessions.shared.machines.first { $0.host == s.host }?.sessions.first { $0.id == s.id }?.name ?? s.name)
    }

    private func isOnlyOne(_ wc: WindowController) -> Bool {
        func isSeen(_ wc: WindowController) -> Bool { wc.window.isVisible && !wc.window.isMiniaturized }
        return away == nil && !sessions.isDecided && isSeen(wc) && !shownWindows.contains { $0 !== wc && isSeen($0) }
    }

    /// Of those on other machines only what can be shown at once: the window
    /// can't wait for an answer with a session that has ended.
    func sessionBefore(_ state: AppState) -> Cx.SessionInfo? {
        let far = RemoteHosts.shared.hosts.keys.flatMap { host in
            (RemoteHosts.shared.current(host) ?? []).filter { s in
                RemoteHosts.shared.record(s.id, on: host) != nil || kept.has(s.id, on: host)
            }.map { s in
                var s = s
                s.host = host
                return s
            }
        }
        let gone = Set(ClosedSessions.shared.closed.map(\.id)).union(DetachedSessions.ended).union(DetachedSessions.unused)
            .union(shownWindows.map(\.state.sessionID.uuidString))
        return DetachedSessions.before(state.sessionID.uuidString, on: state.host, of: (CxServer.sessions() ?? []) + far, left: DetachedSessions.left, gone: gone)
    }
}

extension AppState {
    /// What its server says about the panes here. Nil if that is on another
    /// machine and doesn't answer at once: what is at hand of it doesn't tell who
    /// has come to look since.
    private func askForPanes(_ then: @escaping @MainActor ([Cx.PaneInfo]?) -> Void) {
        let ids = Set(tabs.flatMap { $0.paneTree.root.leaves() }.map(\.id.uuidString))
        guard let host else { return then(CxServer.panes()?.filter { ids.contains($0.id) }) }
        var isOver = false
        func answer(_ all: [Cx.PaneInfo]?) {
            guard !isOver else { return }
            isOver = true
            then(all?.filter { ids.contains($0.id) })
        }
        RemoteHosts.shared.send(.init(op: .list), to: host, now: true) { answer((try? $0.get())?.panes) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { answer(nil) }
    }

    /// Always asks: unlike a session in a list, this one is being used.
    func askToEndSession() {
        // Asked already, or something else has to be answered first.
        guard let app = NSApp.delegate as? AppDelegate, !isEnding, dropAlert == nil else { return }
        isEnding = true
        askForPanes { [weak self] panes in
            guard let self else { return }
            guard dropAlert == nil, app.controller(of: self) != nil else { return isEnding = false }
            let isShared = panes.map { $0.contains { ($0.viewers ?? 0) > 1 } }
            let question = EndQuestion(name: sessionLabel ?? DetachedSessions.shared.session(of: self)?.name ?? "this session", tabs: tabs.count,
                                       running: Running(in: tabs.flatMap { $0.paneTree.root.leaves() }),
                                       unsaved: (panes ?? []).reduce(0) { $0 + ($1.unsaved ?? 0) }, isElsewhere: isShared == true, then: app.after(self))
            ownWindow?.makeKeyAndOrderFront(nil)
            ask(question.alert) { [weak self] answer in
                guard let self else { return }
                guard answer == 0 else { return isEnding = false }
                // It was to end, also if nobody could say whether others have it open.
                wasShared = isShared ?? true
                app.end(self)
            }
        }
    }
}

/// What is said before a session ends: what stops with it, and what the window
/// shows then.
struct EndQuestion {
    enum Then { case goesBack(String), isNew, closes }
    let name: String, tabs: Int
    var running: Running?
    var unsaved = 0
    /// Another device shows it too.
    var isElsewhere = false
    let then: Then

    var alert: DropAlert {
        let last = switch then {
        case .goesBack(let name): "You go back to “\(name)”."
        case .isNew: "A new session takes its place."
        case .closes: "This window closes."
        }
        let parts = [tabs > 1 ? "Its \(tabs) tabs close." : nil,
                     running.map { "\($0.sentence) It stops with the session." } ?? "Anything running in it stops.",
                     Running.sentence(unsaved: unsaved),
                     isElsewhere ? "It closes on your other devices too." : nil,
                     last]
        return DropAlert(topic: "Sessions", title: "End “\(name)”?", message: parts.compactMap { $0 }.joined(separator: " "),
                         tone: .bad, buttons: ["End Session", "Cancel"])
    }
}
