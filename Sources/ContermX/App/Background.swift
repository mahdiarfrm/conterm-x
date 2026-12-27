import AppKit
import CxCore

/// What a quit comes to. The shells belong to the server and outlive every one
/// of these but `askWhatEnds`.
enum Quitting: Equatable {
    /// The app ends.
    case quit
    /// It ends once it was said, one time, that the sessions run on.
    case sayAndQuit
    /// The windows close and the app stays.
    case stay
    /// Shells would end with it.
    case askWhatEnds

    enum Asker: Equatable {
        /// ⌘Q, a menu, or the Dock.
        case person
        /// Logging out, restarting or shutting down, which waits for the answer.
        case system
        /// An installer or a script. It wants the process gone, and may wait for that.
        case program
    }

    /// `completely`: chosen by that name, or the app is about to start again.
    static func answer(to asker: Asker, hasWindows: Bool, serverKeepsShells: Bool,
                       staysInBackground: Bool, completely: Bool, relaunches: Bool) -> Quitting {
        if relaunches { return .quit }
        // A restart ends the shells, whether or not a window shows them.
        if asker == .system { return .askWhatEnds }
        // Without windows it is in the background already, or the last one has
        // just closed, which was settled then.
        if !hasWindows { return .quit }
        if !serverKeepsShells { return .askWhatEnds }
        if asker == .program { return .quit }
        return staysInBackground && !completely ? .stay : .sayAndQuit
    }

    /// Who sent the quit that is being handled. Without an event it came from
    /// this app's own menus. The Dock sends one for its menu and for ⌘Q in the
    /// app switcher.
    static func asker(of event: NSAppleEventDescriptor?) -> Asker {
        guard let event, event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication else { return .person }
        if event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil { return .system }
        return asker(sender: event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value) {
            NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
        }
    }

    static func asker(sender: pid_t?, bundleID: (pid_t) -> String?) -> Asker {
        guard let sender, sender != getpid() else { return .person }
        return bundleID(sender) == "com.apple.dock" ? .person : .program
    }
}

/// The windows that closed when the app went to the background, kept as records
/// so that nothing of them stays in memory.
struct Away {
    struct Window {
        var record: SessionStore.Window
        var isMiniaturized = false
        /// See `AppState.isFresh`.
        var isFresh = false
        /// The machines its panes are on, which are listened to meanwhile.
        var machines: Set<String> = []

        /// What to open again; nil when the session has ended meanwhile.
        /// `known`: the sessions the server has, nil when it can't be asked.
        /// Another device may have changed the session, so the server's record
        /// goes first, but the window opens where it was.
        func restored(known: Set<String>?, stored: (String) -> SessionStore.Window?) -> SessionStore.Window? {
            guard record.host == nil, let known, let id = record.sessionID else { return record }
            guard known.contains(id) else { return nil }
            guard var now = stored(id) else { return record }
            now.frame = record.frame
            return now
        }
    }
    /// The one in front is last.
    var windows: [Window] = []
    var machines: Set<String> { windows.reduce(into: []) { $0.formUnion($1.machines) } }
}

/// The app without windows. It stays an ordinary app with its icon in the Dock,
/// where the badge is and a click brings the windows back. macOS has a label
/// "Running in Background" for the Dock, but only from macOS 27 on, for apps
/// that have ended and left processes behind, and none can ask for it.
extension AppDelegate {
    /// A copy that doesn't keep the sessions hears of no agent without a window,
    /// so it has nothing to stay for.
    var staysInBackground: Bool {
        prefs?.staysInBackground == true && InstanceState.ownsSession && CxServer.toolPath != nil
    }

    /// `closing`: the last window, which AppKit is closing already.
    func goToBackground(closing: NSWindow? = nil) {
        guard away == nil else { return }
        let order = NSApp.orderedWindows
        let backToFront = windows.sorted {
            (order.firstIndex(of: $0.window) ?? .max) > (order.firstIndex(of: $1.window) ?? .max)
        }
        away = Away(windows: backToFront.map(SessionStore.away))
        sessions.pause()
        UtilityWindow.closeAll()
        QuickTerminal.shared.hide()
        for wc in windows {
            settle(wc, isRecorded: true)
            if wc.window !== closing { wc.window.close() }
        }
        clog("conterm: in the background, \(backToFront.count) windows kept")
        Sounds.play(.close)
        // The next app comes to the front, as after a quit. While hidden this one
        // is only made active by somebody who wants it. AppKit is still closing
        // a window here.
        DispatchQueue.main.async { [self] in if away != nil { NSApp.hide(nil) } }
    }

    /// The last window closed with its session ended. With other work going on
    /// the app stays for that; with none it quits.
    func staysWithoutWindows() -> Bool {
        if away != nil { return true }
        guard staysInBackground, !sessions.isDecided, hasRunningSessions else { return false }
        goToBackground()
        return true
    }

    /// Opens the session again whose last tab was closed last.
    @discardableResult
    func reopenClosedSession() -> Bool {
        guard let session = ClosedSessions.shared.closed.last else { return false }
        // Before it opens, which takes a while on another machine.
        ClosedSessions.shared.release(session.id)
        openSession(session.id, on: session.host)
        return true
    }

    /// Without windows and with nothing left running there is no reason to stay.
    func quitIfNothingIsLeft() {
        guard let away, away.windows.isEmpty, windows.isEmpty else { return }
        // The shells take a moment to end.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            guard self.away?.windows.isEmpty == true, windows.isEmpty, ClosedSessions.shared.closed.isEmpty,
                  !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }),
                  !hasRunningSessions else { return }
            NSApp.terminate(nil)
        }
    }

    private var hasRunningSessions: Bool {
        (CxServer.sessions() ?? []).contains { ($0.live ?? 0) > 0 }
            || DetachedSessions.shared.running.contains { $0.host != nil }
    }

    /// Every way to a window comes through here first, so that none opens
    /// without those that were there. `orNew`: a new one if none is left.
    @discardableResult
    func comeBack(orNew: Bool = true) -> Bool {
        guard let away else { return false }
        self.away = nil
        if Self.inBackground { NSApp.unhideWithoutActivation() } else { NSApp.unhide(nil) }
        sessions.resume()
        let known = CxServer.sessions().map { Set($0.map(\.id)) }
        for w in away.windows {
            guard let record = w.restored(known: known, stored: { CxServer.session($0).flatMap(SessionStore.window(from:)) }) else { continue }
            if w.isFresh, let id = record.sessionID { DetachedSessions.unused.insert(id) }
            let wc = openNewWindow(restore: record)
            if w.isMiniaturized { wc.window.miniaturize(nil) }
        }
        if orNew, windows.isEmpty, !reopenClosedSession() { openNewWindow() }
        clog("conterm: back with \(windows.count) of \(away.windows.count) windows")
        return true
    }

    /// The Dock was clicked, a notification was, or ⌘⇥ chose the app.
    func applicationDidBecomeActive(_ notification: Notification) { comeBack() }

    /// To an agent's pane from outside the windows. A session that no window
    /// shows gets one.
    func show(_ place: PanePlace) {
        comeBack(orNew: false)
        if !Self.inBackground { NSApp.activate(ignoringOtherApps: true) }
        if let wc = windows.first(where: { $0.state.pane(id: place.pane) != nil }) {
            if wc.window.isMiniaturized { wc.window.deminiaturize(nil) }
            wc.window.makeKeyAndOrderFront(nil)
            return wc.state.jumpToPane(place.pane)
        }
        if let host = place.host { return openRemoteSession(place.session, pane: place.pane.uuidString, on: host, activate: !Self.inBackground) }
        guard let info = place.session.flatMap(CxServer.session) else {
            if windows.isEmpty { openNewWindow() }
            return Sounds.play(.error)
        }
        openSession(info)
        windows.first { $0.state.pane(id: place.pane) != nil }?.state.jumpToPane(place.pane)
    }
}
