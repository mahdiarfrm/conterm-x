import AppKit
import CxCore

/// Windows whose shells are on another machine.
extension AppDelegate {
    func startRemoteHosts() {
        let hosts = RemoteHosts.shared
        hosts.onEvent = { [weak self] host, e in self?.handle(e, from: host) }
        hosts.onConnect = { [weak self] host in
            // What changed on either side while it was out of reach is settled
            // by sending the record again.
            for wc in self?.windows ?? [] where wc.state.host == host { SessionStore.forgetSent(wc.state.sessionID.uuidString) }
            CxServer.layoutChanged()
        }
        hosts.onRecord = { [weak self] host, there in
            guard let wc = self?.windows.first(where: { $0.state.host == host && $0.state.sessionID.uuidString == there.id })
            else { return }
            there.added?.forEach(wc.state.adopt)
            if wc.state.sessionLabel != there.label { wc.state.sessionLabel = there.label }
        }
        watchRemoteHosts()
    }

    func watchRemoteHosts() { RemoteHosts.shared.watch(Set(windows.compactMap(\.state.host))) }

    func openNewSession(on host: String) {
        guard CxServer.toolPath != nil, CxRemote.isValid(host) else { return NSSound.beep() }
        RemoteHosts.shared.remember(host)
        openNewWindow(restore: SessionStore.window(newOn: host))
        CxServer.layoutChanged()
    }

    /// Shows a session on `host`, or the shell `pane` when no session has it,
    /// once that machine has said what is in it.
    func openRemoteSession(_ id: String?, pane: String? = nil, on host: String, activate: Bool = false) {
        guard CxRemote.isValid(host) else { return NSSound.beep() }
        let show = { [weak self] () -> Bool in
            guard let self, let wc = windows.first(where: { wc in
                wc.state.host == host && (wc.state.sessionID.uuidString == id
                    || pane.flatMap(UUID.init(uuidString:)).flatMap(wc.state.pane(id:)) != nil)
            }) else { return false }
            wc.window.makeKeyAndOrderFront(nil)
            if activate { NSApp.activate(ignoringOtherApps: true) }
            if let pane = pane.flatMap(UUID.init(uuidString:)) { wc.state.jumpToPane(pane) }
            return true
        }
        if show() { return }
        RemoteHosts.shared.session(id, pane: pane, on: host) { [weak self] r in
            // It may have been opened while this was on its way.
            guard let self, !show() else { return }
            switch r {
            case .failure(let e):
                DropAlert(topic: "Sessions", title: "Can't reach \(CxRemote.display(host))", message: "\(e)", tone: .bad).ask()
            case .success(let s):
                guard let s, let window = SessionStore.window(from: s)
                        ?? (s.panes == [s.id] ? SessionStore.window(forLooseShell: s) : nil)
                else {
                    DropAlert(topic: "Sessions", title: "Can't open this session",
                              message: "\(CxRemote.display(host)) no longer has it, or its record can't be read.", tone: .bad).ask()
                    return
                }
                openNewWindow(restore: window)
                CxServer.layoutChanged()
                _ = show()
            }
        }
    }
}
