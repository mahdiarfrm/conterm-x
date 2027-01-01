import AppKit
import Combine
import CxCore
import GhosttyKit
import SwiftUI

@main
struct ContermApp {
    static func main() {
        // Started as `ghostty +<action>` (the `ghostty` link beside this
        // binary): a libghostty CLI action, run before anything of the app.
        if CommandLine.arguments.dropFirst().first?.hasPrefix("+") == true {
            Ghostty.runCLIAction()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(AppDelegate.inBackground ? .accessory : .regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private(set) var prefs: Preferences!
    private var ghostty: Ghostty.App?
    private(set) var themes: ThemeCatalog!
    private(set) var fonts: FontCatalog!
    private(set) var notifications: NotificationStore!
    private(set) var tabGroups: TabGroupStore!
    var windows: [WindowController] = []
    /// Sessions that no window shows any more, and one may again.
    private(set) lazy var kept = KeptSessions { [weak self] in self?.closeKept($0) }
    /// Each shows one tab of one of `windows`.
    var tabWindows: [WindowController] = []
    private lazy var keys = KeyRouter(self)
    private lazy var pointer = PointerRouter(self)
    private(set) lazy var sessions = SessionCoordinator(self)
    private var sheetFollower: AnyCancellable?
    private var occlusionObservers: [NSObjectProtocol] = []
    /// The prompt before quitting was answered yes, and the quit asked for again
    /// goes straight through.
    var quitConfirmed = false
    /// The next quit ends the app also where it would stay in the background.
    var quitsCompletely = false
    /// Set while the app runs without windows.
    var away: Away?

    /// Convenience accessor for the active key window's state (or the
    /// first window's, as a fallback). Most menu actions and the
    /// shortcut monitor route through here.
    var state: AppState! {
        if let key = NSApp.keyWindow,
           let wc = allWindows.first(where: { $0.window === key }) {
            return wc.state
        }
        return (frontTerminal ?? shownWindows.first ?? windows.first)?.state
    }

    /// The terminal window nearest the front, for when Settings or About is
    /// the key window.
    var frontTerminal: WindowController? {
        NSApp.orderedWindows.lazy
            .compactMap { w in self.allWindows.first { $0.window === w } }
            .first { $0.window.isVisible }
    }

    var window: NSWindow? {
        NSApp.keyWindow ?? (shownWindows.first ?? windows.first)?.window
    }

    /// Reload the libghostty config (picking up an edited
    /// `background-blur`, theme, font, …) and re-apply the window-level
    /// background blur to every window. Used by the Settings "Desktop
    /// blur" slider, which edits the config value rather than setting
    /// the CGS radius directly — so libghostty owns the blur and clips
    /// it to the window's rounded corners.
    func reloadConfigAndReapplyBlur() {
        Ghostty.App.shared?.reloadConfig()
        guard let app = ghostty else { return }
        for wc in allWindows + kept.all {
            let handle = Unmanaged.passUnretained(wc.window).toOpaque()
            ghostty_set_window_background_blur(app.handle, handle)
        }
    }

    /// A link that started the app arrives before there are windows.
    private var linkAtLaunch: SessionLink?
    private var launched = false

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let link = urls.lazy.compactMap({ SessionLink($0.absoluteString) }).first else { return }
        if launched { follow(link) } else { linkAtLaunch = link }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // AppKit takes a field such as a machine's address for part of a login
        // form, and covers what is under it with a list of passwords. It has no
        // public switch.
        // A key that is held is to repeat, as Neovim and shells expect, and not to
        // offer letters with accents.
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicControllerEnabled": false, "ApplePressAndHoldEnabled": false])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defer {
            DispatchQueue.main.async { [self] in
                launched = true
                linkAtLaunch.map(follow)
                linkAtLaunch = nil
            }
        }
        // Before anything reads a preference or a state file: an isolated
        // instance copies the real profile in on its first run, so a build
        // under test opens looking like the Conterm X it was launched beside.
        InstanceState.seedIfNeeded()
        prefs = Preferences()
        if InstanceState.isolated {
            clog("conterm: isolated instance — state under \(InstanceState.home)")
        } else if !InstanceState.ownsSession {
            clog("conterm: another instance owns the session — starting clean")
        }
        ghostty = Ghostty.App()
        // Register the sleep/wake gate early so its NSWorkspace observers
        // are live before the first sleep — it pauses every renderer
        // across the display-sleep boundary to avoid the renderer
        // use-after-free seen after long locked stretches.
        _ = PowerState.shared
        themes = ThemeCatalog()
        themes.bind(prefs)
        fonts = FontCatalog()
        notifications = NotificationStore()
        notifications.onOpen = { [weak self] in self?.show($0) }
        tabGroups = TabGroupStore.shared

        // If the agent integrations are enabled, rewrite their on-disk
        // hooks/plugin to the version shipped in THIS build — so a
        // bug-fix update takes effect on next launch without the user
        // having to re-toggle the setting.
        if InstanceState.mayRefreshTools(home: InstanceState.home, userHome: InstanceState.userHome, realHome: NSHomeDirectory()) {
            AgentHooks.refreshIfInstalled()
            OpenCodeIntegration.refreshIfInstalled()
            CxSkill.refresh(home: InstanceState.userHome)
        }

        MainMenu.install(delegate: self)
        MainMenu.followBackground(prefs)
        LuaActions.shared.state = { [weak self] in self?.state }
        LuaActions.shared.perform = { [weak self] in self?.performAction($0) }
        LuaActions.shared.start()
        // Not of a copy that runs for a capture: it would sit beside the real one.
        if !Self.inBackground { MenuBarItem.shared.follow(prefs) }
        WaitingAgents.shared.follow(prefs)
        AppIcon.follow(prefs)

        QuickTerminal.shared.follow(self)

        // The terminal's opacity is part of its config, and follows these.
        TerminalSheet.shared.refresh()
        sheetFollower = Publishers.MergeMany(
            prefs.$opaquePanes.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            prefs.$glassMode.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            prefs.$lightGlass.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).map { _ in () }.eraseToAnyPublisher())
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] in self?.reloadConfigAndReapplyBlur() }

        // Leftovers from the last run: agent records of sessions that ended
        // with it, and restore files no shell took.
        if InstanceState.ownsSession {
            UndoClose.endLeftovers()
            ClosedSessions.endLeftovers()
            AgentSessionRecord.removeStale()
            RestoreHandoff.removeStale()
        }

        // Try to rehydrate the prior session (if the user enabled
        // "remember windows" + we have a snapshot on disk). Falls
        // through to a single fresh window when nothing's saved or
        // the file is empty.
        if prefs.rememberWindowState {
            for (i, entry) in SessionStore.loadWindows().enumerated() {
                openNewWindow(
                    showLaunchOverlay: i == 0 && prefs.shouldShowLaunchOverlay,
                    restore: entry,
                    rests: entry.rests == true
                )
            }
        }
        if windows.isEmpty {
            // First window — gets the launch overlay if enabled.
            openNewWindow(showLaunchOverlay: prefs.shouldShowLaunchOverlay)
        }

        keys.install()
        pointer.install()
        installOcclusionCoordinator()
        sessions.start()
        runLaunchScaleIn()

        if !Self.inBackground { NSApp.activate(ignoringOtherApps: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Sounds.shared.isReady = true }
        DetachedSessions.shared.refreshSoon()

        InspectionScript(app: self).start()

        // CONTERM_PREVIEW_UPDATE forces the toolbar update pill on (no
        // network, no real release) so the indicator can be eyeballed
        // during development — mirrors the SPLASH_SCREEN preview hook. The
        // value picks the phase: `installing` / `downloading` preview those
        // longer labels; anything else (e.g. `1`) previews `available`.
        if let previewValue = ProcessInfo.processInfo.environment["CONTERM_PREVIEW_UPDATE"] {
            let phase: UpdateChecker.Phase
            switch previewValue.lowercased() {
            case "installing":  phase = .installing
            case "downloading": phase = .downloading
            default:            phase = .available
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                UpdateChecker.shared.showPreview(phase: phase)
            }
        } else {
            UpdateChecker.shared.start(automatic: prefs.autoCheckUpdates)
        }
    }

    nonisolated static let inBackground = ProcessInfo.processInfo.environment["CONTERM_BACKGROUND"] != nil

    /// Menu / manual "Check for Updates…". Always reports its result.
    @objc func checkForUpdates(_ sender: Any?) {
        UpdateChecker.shared.check()
    }

    /// Create another window. Called from File→New Window, Dock-menu
    /// New Window, ⌘N. Subsequent windows skip the launch overlay so
    /// the user doesn't see the intro every time.
    @discardableResult
    func openNewWindow(showLaunchOverlay: Bool = false,
                        restore: SessionStore.Window? = nil,
                        rests: Bool = false,
                        instead old: WindowController? = nil) -> WindowController {
        comeBack(orNew: false)
        if let id = restore?.sessionID {
            ClosedSessions.shared.release("\(id)")
            UUID(uuidString: id).map(kept.letGo)
        }
        var restore = restore
        if let old { restore?.frame = NSStringFromRect(old.window.frame) }
        let given = old.map(giveUpWindow)
        let wc = WindowController(
            prefs: prefs,
            ghostty: ghostty,
            themes: themes,
            fonts: fonts,
            notifications: notifications,
            tabGroups: tabGroups,
            showLaunchOverlay: showLaunchOverlay,
            restore: restore,
            insteadOf: old,
            in: given,
            rests: rests
        )
        // Gone back to before anything was done in it, it still counts as new.
        wc.state.isFresh = restore?.sessionID.map { DetachedSessions.unused.remove($0) != nil } ?? true
        windows.append(wc)
        // Before anything counts who waits: they would seem to begin anew.
        sessions.catchUp()
        if !rests { Sounds.play(old.map { $0.state.closeOutcome == .detach ? .sessionSwitch : .close } ?? .open) }
        DetachedSessions.shared.refreshSoon()
        watchRemoteHosts()
        // Per-window close confirmation routes through windowShouldClose
        // (red button, ⌘⇧W, and the performClose that drains the last pane).
        wc.window.delegate = self
        if let old { leave(old, for: wc) }
        reopenTabWindows(of: wc.state)
        // What it stayed for is gone.
        if wc.isResting, !wc.state.hasTabsOut { wc.window.makeKeyAndOrderFront(nil) }
        clog("conterm: openNewWindow #\(wc.window.windowNumber) → windows=\(windows.count) nsappWindows=\(NSApp.windows.count)")
        return wc
    }

    /// A window for a tab of `home`.
    func newController(showing tab: Tab, of home: AppState, frame: NSRect) -> WindowController {
        WindowController(prefs: prefs, ghostty: ghostty, themes: themes, fonts: fonts, notifications: notifications, tabGroups: tabGroups,
                         showLaunchOverlay: false, showing: (tab, home), frame: frame)
    }

    /// The window of a session, for another one.
    private func giveUpWindow(_ old: WindowController) -> NSWindow {
        guard staysAside(old) else {
            // Nothing of it closes the window any more.
            old.state.ownWindow = nil
            return old.window
        }
        // In full screen it has a size that no other window may have.
        let was = old.window.frame, isFull = old.window.styleMask.contains(.fullScreen)
        return old.stepAside(at: isFull ? was : TabWindows.frame(was.size, droppedAt: nil, from: was, others: allWindows.map(\.window.frame), screens: NSScreen.screens.map(\.visibleFrame)))
    }

    /// The window has gone over to another session. What it showed runs on, or
    /// has ended, and is still in sight while it fades. With tabs in windows of their own the
    /// session stays open here, and they stay where they are.
    private func leave(_ old: WindowController, for wc: WindowController) {
        wc.state.tookPlaceOf = old.state.closeOutcome == .end ? old.state.sessionID.uuidString : nil
        if old.state.closeOutcome != .detach { wc.state.arrived = ProcessInfo.processInfo.systemUptime }
        guard old.isResting else { return settle(old, after: WindowController.faded) }
        guard old.state.hasTabsOut else { return putAside(old) }
        old.window.delegate = self
        // An answer that is still on its way is for the window it had.
        old.state.trip += 1
        old.state.answerDropAlert()
        Transfers.shared.closed(old.state)
        DetachedSessions.remember(old.state.sessionID.uuidString, on: old.state.host)
        CxServer.layoutChanged()
    }

    /// Brings a session that is open here into sight, at that pane. Without a
    /// window on screen it takes the one of `old`, or else its own.
    func bring(_ wc: WindowController, to pane: UUID? = nil, instead old: AppState? = nil) {
        defer { if let pane { wc.state.jumpToPane(pane) } }
        if wc.isResting {
            // A tab that is out can be seen without the rest.
            if let pane, wc.state.tabs.contains(where: { wc.state.isAway($0) && $0.paneTree.root.findLeaf(of: pane) != nil }) { return turnBack(old) }
            if let old = controller(of: old), old !== wc {
                wc.take(giveUpWindow(old), from: old)
                wc.window.delegate = self
                leave(old, for: wc)
                return Sounds.play(old.state.closeOutcome == .detach ? .sessionSwitch : .close)
            }
        }
        if wc.window.isMiniaturized { wc.window.deminiaturize(nil) }
        wc.window.makeKeyAndOrderFront(nil)
        if old != nil { Sounds.play(.sessionSwitch) }
        turnBack(old)
    }

    /// Every way of closing ends here. `closeTab` leaves the last tab as it is,
    /// so that a close that is called off leaves a window that works.
    /// `isRecorded`: its session needs nothing more, as on the way to the background.
    func settle(_ wc: WindowController, after delay: TimeInterval = 0, isRecorded: Bool = false) {
        wc.state.undoClose.flush()
        // Before its surfaces go: the record holds their history.
        if !isRecorded { sessions.settle(wc) }
        // An alert asked here is answered as cancelled, or what awaits it would
        // wait for good.
        wc.state.answerDropAlert()
        Transfers.shared.closed(wc.state)
        if wc.state.closeOutcome == .detach { wc.state.rememberTabWindows() } else { TabWindows.forget(wc.state.sessionID) }
        closeTabWindows(of: wc.state)
        let panes = wc.state.tabs.flatMap { $0.paneTree.root.leaves() }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { panes.forEach { $0.content?.close() } }
        } else {
            panes.forEach { $0.content?.close() }
        }
        // A tab's view holds the state that holds the tab. It has to stay while
        // the window fades.
        let tabs = wc.state.tabs
        DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 0.5)) { tabs.forEach { $0.view = nil } }
        windows.removeAll { $0 === wc }
        DetachedSessions.shared.refreshSoon()
        watchRemoteHosts()
        // It counts the agents of `windows`.
        AgentCenter.shared.noteAgentActivity()
    }

    /// At once and not in a task: AppKit asks right after this whether the last
    /// window is gone.
    func windowWillClose(_ note: Notification) {
        if let window = note.object as? NSWindow {
            // AppKit and SwiftUI keep a closed window's view registered, and with
            // it all of the window's state. The view has to stay while it fades.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.contentView = nil }
        }
        if let wc = tabWindow(note.object as? NSWindow) { return settleTabWindow(wc) }
        if kept.drop(note.object as? NSWindow) { return }
        guard let closing = note.object as? NSWindow, let wc = windows.first(where: { $0.window === closing }) else { return }
        if windows.count == 1, wc.state.closeOutcome == .detach, staysInBackground, !sessions.isDecided {
            return goToBackground(closing: closing)
        }
        settle(wc)
        Sounds.play(.close)
        // Settings or About left open would keep an app without terminals running.
        if windows.isEmpty { UtilityWindow.closeAll() }
        clog("conterm: window#\(closing.windowNumber) closed, \(windows.count) left")
    }

    /// Re-open a window if the user clicks the Dock icon while no
    /// windows are visible (standard macOS Finder/Safari behavior).
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                        hasVisibleWindows: Bool) -> Bool {
        if comeBack() { return false }
        // Becoming active has brought them back a moment ago, which AppKit
        // didn't count.
        if !hasVisibleWindows, !windows.contains(where: \.window.isVisible) {
            openNewWindow()
        }
        return true
    }

    /// Show the "while you were away" card in one window only — the key
    /// one, else the first. Every window shares the same Briefing, so
    /// presenting per window would stack the same summary N times.
    private func presentBriefingIfDue() {
        guard Briefing.shared.shouldPresent else { return }
        Briefing.shared.shouldPresent = false
        let target = windows.first { $0.window.isKeyWindow } ?? shownWindows.first
        guard let target, !target.state.briefingOpen else { return }
        target.state.openBriefing()
    }

    /// App-level occlusion driver. App activation/resign and post-sleep
    /// wake are process-wide events, so one set of observers fans them out
    /// to every window's renderer occlusion — instead of each
    /// WindowController registering its own app-scoped (`object: nil`)
    /// observers, which made a single notification fire once per open
    /// window. Per-window occlusion-state changes stay local to each
    /// WindowController. AppDelegate lives for the process lifetime, so
    /// these are never torn down.
    private func installOcclusionCoordinator() {
        let nc = NotificationCenter.default
        occlusionObservers = [
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.allWindows.forEach { $0.state.syncSurfaceOcclusion() }
                }
            },
            nc.addObserver(forName: NSApplication.didResignActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.allWindows.forEach { $0.state.syncSurfaceOcclusion() }
                }
            },
            // The briefing decides whether a return counts as "away" from
            // its own observer of this notification; the async hop lands
            // after every observer has run, so the answer is settled.
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.presentBriefingIfDue() }
                }
            },
            // Display confirmed awake after sleep: restore each surface's
            // per-tab occlusion, then force one fresh frame (the renderer
            // was paused across sleep so its last frame is stale).
            nc.addObserver(forName: .contermPowerDidWake,
                           object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.allWindows.forEach {
                        $0.state.syncSurfaceOcclusion()
                        $0.state.forceRedrawVisibleSurfaces()
                    }
                }
            },
        ]
    }

    /// Subtle window scale-in when the app first launches — the launch
    /// intro handles the foreground show; this gives the window
    /// itself a tiny rise so it doesn't pop in flat.
    private func runLaunchScaleIn() {
        guard let w = window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        w.alphaValue = 0
        let target = w.frame
        let smaller = target.insetBy(dx: target.width * 0.02,
                                       dy: target.height * 0.02)
        w.setFrame(smaller, display: false)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.45
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            w.animator().alphaValue = 1
            w.animator().setFrame(target, display: true)
        }
    }

    /// Show a session: its window if it has one, else a new window attached
    /// to its shells.
    /// `pane`: the one to go to, else where it was left, also if another has
    /// news: that glows, and whoever goes back to a session goes back to what
    /// they did there. `instead`: the window
    /// that goes over to it. Without one it gets its own. `from`: where its
    /// picture is in that window.
    func openSession(_ info: Cx.SessionInfo, pane: UUID? = nil, from: CGRect = .zero, instead old: AppState? = nil) {
        comeBack(orNew: false)
        if let host = info.host { return openRemoteSession(info.id, pane: pane?.uuidString, on: host, from: from, instead: old) }
        if let wc = windows.first(where: { $0.state.sessionID.uuidString == info.id }) {
            return bring(wc, to: pane, instead: old)
        }
        if bringKept(info.id, pane: pane, on: nil, instead: old) { return }
        let stored = CxServer.session(info.id)
        guard let window = stored.flatMap(SessionStore.window(from:))
                ?? (stored == nil && info.panes == [info.id] ? SessionStore.window(forLooseShell: info) : nil)
        else {
            turnBack(old)
            DropAlert(topic: "Sessions", title: "Can't open this session",
                      message: "Its record is gone or can't be read.", tone: .bad).ask()
            return
        }
        cross(old, to: info, on: nil, at: pane, from: from)
        openNewWindow(restore: SessionStore.aim(window, at: pane), instead: controller(of: old))
        CxServer.layoutChanged()
    }

    /// The pane, in the window that has it or else in this one.
    func show(_ place: PanePlace, instead old: AppState) {
        if let wc = windows.first(where: { $0.state.pane(id: place.pane) != nil }) {
            return bring(wc, to: place.pane, instead: old)
        }
        guard let session = place.session else { return old.crossing.stop(old) }
        if let host = place.host { return openRemoteSession(session, pane: place.pane.uuidString, on: host, instead: old) }
        guard let info = CxServer.session(session) else { return Sounds.play(.error) }
        openSession(info, pane: place.pane, instead: old)
    }

    /// The tab of another session, which the window goes over to.
    func openTab(_ tab: FarTab, from: CGRect = .zero, instead old: AppState? = nil) {
        openSession(tab.session, pane: tab.id, from: from, instead: old)
    }

    /// Nil for the quick terminal, which stays what it is.
    func controller(of state: AppState?) -> WindowController? { windows.first { $0.state === state } }
}
