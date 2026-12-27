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
    private(set) var windows: [WindowController] = []
    private var eventMonitor: Any?
    private var titleBarClickMonitor: Any?
    private var scrollMonitor: Any?
    private var mouseMovedMonitor: Any?
    private var sheetFollower: AnyCancellable?
    private var occlusionObservers: [NSObjectProtocol] = []
    /// Accumulated trackpad scroll travel (points) since the last
    /// palette focus step. A gentle two-finger scroll reports
    /// sub-point deltas that a fixed threshold would drop, so we sum
    /// them and step one row per `paletteScrollStep` points.
    private var paletteScrollAccum: Double = 0

    /// Convenience accessor for the active key window's state (or the
    /// first window's, as a fallback). Most menu actions and the
    /// shortcut monitor route through here.
    var state: AppState! {
        if let key = NSApp.keyWindow,
           let wc = windows.first(where: { $0.window === key }) {
            return wc.state
        }
        return (frontTerminal ?? windows.first)?.state
    }

    /// The terminal window nearest the front, for when Settings or About is
    /// the key window.
    var frontTerminal: WindowController? {
        NSApp.orderedWindows.lazy
            .compactMap { w in self.windows.first { $0.window === w } }
            .first { $0.window.isVisible }
    }

    var window: NSWindow? {
        NSApp.keyWindow ?? windows.first?.window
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
        for wc in windows {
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        defer {
            DispatchQueue.main.async { [self] in
                launched = true
                linkAtLaunch.map(follow)
                linkAtLaunch = nil
            }
        }
        LiquidDropPipeline.prewarm()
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
        tabGroups = TabGroupStore.shared

        // If the agent integrations are enabled, rewrite their on-disk
        // hooks/plugin to the version shipped in THIS build — so a
        // bug-fix update takes effect on next launch without the user
        // having to re-toggle the setting.
        AgentHooks.refreshIfInstalled()
        OpenCodeIntegration.refreshIfInstalled()
        CxSkill.refresh(home: InstanceState.userHome)

        MainMenu.install(delegate: self)
        LuaActions.shared.state = { [weak self] in self?.state }
        LuaActions.shared.perform = { [weak self] in self?.performAction($0) }
        LuaActions.shared.start()
        // Not of a copy that runs for a capture: it would sit beside the real one.
        if !Self.inBackground { MenuBarItem.shared.follow(prefs) }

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
                    restore: entry
                )
            }
        }
        if windows.isEmpty {
            // First window — gets the launch overlay if enabled.
            openNewWindow(showLaunchOverlay: prefs.shouldShowLaunchOverlay)
        }

        installShortcutMonitor()
        installTitleBarDoubleClickMonitor()
        installOcclusionCoordinator()
        startSessionAutosave()
        runLaunchScaleIn()

        if !Self.inBackground { NSApp.activate(ignoringOtherApps: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Sounds.shared.isReady = true }
        DetachedSessions.shared.refreshSoon()

        // CONTERM_OPEN_ON_LAUNCH opens one surface shortly after launch and
        // leaves it open, so its cost at rest can be measured — and the
        // surface captured — from outside without driving the UI. A value
        // is a surface name, optionally `name:argument`:
        //   settings[:page]  about  briefing  agents  activity  other-sessions
        //   history  review  sessions  palette[:<mode>]  search  notifications
        //   rename-tab  rename-session  edit-group  alert  dismiss
        //   welcome, and on it a choice: welcome:light  match  ghostty  solid  15
        //   agents, or connecting and connected for that page's scene
        //   pill  copied  pasted, of the active pane
        //   type:<text>  layout:<tabs>  light  dark  at:<seconds>
        //   tabs[:<n>, picking one], menu-bar[:open], also in the background
        // or a session step: window  tab  split  block[:<type>]  session[:<id>]  label:<name>  detach
        //   new-on:<host>  pick-host
        //   close-window  close-pane  undo-close  zoom  quick  quit  drop:<file>
        // or a look for updates, with a feed in CONTERM_UPDATE_FEED:  update
        // or a key press in the key window, ⇧⌘ first if held: key:⌘w  key:esc
        // or as init.lua writes it: key:ctrl+a  key:n
        // Several, separated by commas, run 1.5 s apart.
        // CONTERM_OPEN_DELAY overrides the wait (seconds, default 6), and
        // CONTERM_BACKGROUND keeps the app from taking the keyboard.
        let env = ProcessInfo.processInfo.environment
        if let request = env["CONTERM_OPEN_ON_LAUNCH"] {
            let delay = env["CONTERM_OPEN_DELAY"].flatMap(Double.init) ?? 6
            // Each a step after the last; `at:<seconds>` sets the time of
            // the next instead, for a recording.
            var at = delay
            for step in request.split(separator: ",") {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                let arg = parts.count > 1 ? parts[1] : nil
                if parts[0] == "at", let t = arg.flatMap(Double.init) { at = t; continue }
                DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                    self?.openForInspection(parts[0].lowercased(), arg)
                }
                at += 1.5
            }
        }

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

    private static func paletteMode(_ name: String) -> AppState.PaletteMode? {
        switch name {
        case "agents":    .agents
        case "commands":  .actions
        case "sessions":  .sessions
        case "history":   .shellHistory
        case "ssh":       .sshHosts
        case "clipboard": .clipboard
        case "groups":    .groups
        case "favorites": .favorites
        case "run-all":   .runAll
        default:          nil
        }
    }

    nonisolated static let inBackground = ProcessInfo.processInfo.environment["CONTERM_BACKGROUND"] != nil

    /// One step of CONTERM_OPEN_ON_LAUNCH.
    private func openForInspection(_ name: String, _ arg: String?) {
        guard let wc = windows.last else { return }
        let state = wc.state
        switch name {
        case "settings":  SettingsModel.shared.show(arg.flatMap(SettingsPage.init))
        case "about":     AboutPanel.shared.show()
        case "tailscale": arg == "sign-out" ? TailnetModel.shared.asksSignOut = true : TailnetModel.shared.startSignIn()
        case "tabs":
            if let n = arg.flatMap(Int.init), state.tabs.indices.contains(n - 1) {
                state.tabOverview.pick(state.tabs[n - 1].id, state)
            } else { state.tabOverview.open(state) }
        case "menu-bar":  MenuBarItem.shared.inspect(open: arg == "open")
        case "pill":      state.selectedTab?.paneTree.activePane?.pillPinned.toggle()
        case "copied", "pasted":
            state.selectedTab?.paneTree.activePane?.clip = Pane.Clip(pasted: name == "pasted", text: arg ?? "text")
        case "briefing":  state.openBriefing()
        case "palette":
            state.paletteOpen = true
            state.paletteMode = arg.flatMap(Self.paletteMode) ?? .commands
        case "agents":    state.openAgentCenter(tab: .live)
        case "activity":  state.openAgentCenter(tab: .activity)
        case "history":   state.openAgentToolsForActivePane()
        case "review":    state.openWorktreeReviewForActivePane()
        case "sessions":
            state.paletteOpen = true
            state.paletteMode = .sessions
        case "other-sessions": state.otherSessionsOpen = true
        case "rename-session": state.beginRenameSession()
        case "rename-tab": state.selectedTab.map(state.beginRename)
        case "edit-group": state.beginRenameGroup(tabGroups.create().id)
        case "search":    state.openSearch(prefill: arg)
        case "notifications": state.notificationsOpen = true
        case "alert":
            state.ask(DropAlert(topic: "Sessions", title: "End “build”?",
                                message: "2 shells. Anything running in it stops.",
                                tone: .bad, buttons: ["End Session", "Cancel"])) { _ in }
        case "dismiss":
            state.paletteOpen = false
            state.searchOpen = false
            state.notificationsOpen = false
            state.otherSessionsOpen = false
            state.agentCenterOpen = false
            state.agentTools = nil
            state.worktreeReview = nil
            state.renameTarget = nil
            state.renameSession = nil
            state.renameGroupID = nil
            if state.briefingOpen { state.closeBriefing() }
            state.answerDropAlert()
            state.answerClosePrompt(confirmed: false)
        case "window":    openNewWindow()
        case "group":
            if let tab = state.selectedTab {
                let g = tabGroups.create()
                tabGroups.assign(tab, to: g.id)
            }
        case "tab":       state.addTab()
        case "split":     state.splitSelected(direction: .horizontal)
        case "block":     state.openBlock(arg ?? "files")
        case "split-down": state.splitSelected(direction: .vertical)
        case "session":
            DetachedSessions.shared.refresh()
            let rows = DetachedSessions.shared.rows
            if let s = arg == nil ? rows.first : rows.first(where: { $0.id == arg }) { openSession(s) }
        case "new-on":    arg.map(openNewSession(on:))
        case "pick-host":
            state.paletteOpen = true
            state.paletteMode = .sshHosts
            state.pickingSessionHost = true
        case "label":     labelSession(state.sessionID.uuidString, arg)
        case "detach":
            state.closeOutcome = .detach
            wc.window.close()
        case "close-window": wc.window.performClose(nil)
        case "close-pane": state.closeActivePaneOrTab()
        case "zoom":      state.toggleZoom()
        case "drop":      _ = arg.map { state.selectedTab?.paneTree.activePane?.controller?.onFileDrop?([$0]) }
        case "undo-close": state.reopenClosed()
        case "quick":     QuickTerminal.shared.toggle()
        case "key":       arg.map(pressForInspection)
        case "type":
            // A letter at a time, as a hand would.
            for (i, c) in (arg ?? "").enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.09) { [weak window = wc.window] in
                    (window?.firstResponder as? NSTextView)?.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            }
        case "layouts":   state.layoutsOpen.toggle()
        case "layout":    arg.flatMap(Preferences.TabOrientation.init).map { prefs.tabOrientation = $0 }
        case "welcome":
            guard let flow = state.welcomeFlow else { return state.setupWizardVisible = true }
            let looks: [String: WelcomeFlow.Look] = ["dark": .dark, "light": .light, "match": .matchMac,
                                                     "ghostty": .use(.ghostty), "conterm": .use(.conterm)]
            if let look = arg.flatMap({ looks[$0] }) { flow.choices.look = look }
            if let size = arg.flatMap(Double.init) { flow.choices.fontSize = size }
            if arg == "agents" { flow.choices.agents.toggle() }
            if arg == "solid" { flow.choices.isBlurred.toggle() }
            if let p = arg.flatMap(WelcomeFlow.Pretence.init) { flow.pretence = p }
        case "light", "dark": prefs.lightGlass = name == "light"
        case "quit":      NSApp.terminate(nil)
        case "update":    UpdateChecker.shared.check()
        default: break
        }
    }

    /// Queued like a real press, so it meets the key monitor and the menus.
    private func pressForInspection(_ key: String) {
        if key.contains("+") || key.count == 1, let c = try? KeyChord(parsing: key) { return pressForInspection(c) }
        guard let window = NSApp.keyWindow ?? (Self.inBackground ? windows.last?.window : nil) else {
            return clog("conterm: no key window for \(key)")
        }
        let named: [String: (String, UInt16)] = ["esc": ("\u{1b}", 53), "return": ("\r", 36), "left": ("\u{F702}", 123),
                                                 "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "delete": ("\u{7f}", 51)]
        let bare = String(key.drop { "⇧⌘".contains($0) })
        let (character, code) = named[bare] ?? (bare, 0)
        var held: NSEvent.ModifierFlags = key.contains("⌘") ? .command : []
        if key.contains("⇧") { held.insert(.shift) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: held,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: character, charactersIgnoringModifiers: character,
                isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// One with modifiers; letters only, by where they are on a US keyboard.
    private func pressForInspection(_ c: KeyChord) {
        let codes: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "h": 4, "g": 5, "x": 7, "y": 16, "r": 15, "n": 45, "l": 37]
        guard let window = NSApp.keyWindow ?? (Self.inBackground ? windows.last?.window : nil), let code = codes[c.key] else { return }
        var flags: NSEvent.ModifierFlags = []
        if c.modifiers.contains(.cmd) { flags.insert(.command) }
        if c.modifiers.contains(.ctrl) { flags.insert(.control) }
        if c.modifiers.contains(.shift) { flags.insert(.shift) }
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: c.key, charactersIgnoringModifiers: c.key,
            isARepeat: false, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// `CxActions.builtin`, as the menus do them.
    static let actionSelectors: [String: Selector] = [
        "new-window": #selector(newWindow), "new-tab": #selector(newTab), "close": #selector(closeActive),
        "close-window": #selector(closeWindow), "split-right": #selector(splitRight), "split-down": #selector(splitDown), "files": #selector(openFiles),
        "next-tab": #selector(selectNextTab), "previous-tab": #selector(selectPreviousTab), "all-tabs": #selector(showAllTabs),
        "palette": #selector(togglePalette), "find": #selector(showSearch), "sessions": #selector(jumpToPane),
        "history": #selector(showShellHistory), "clipboard": #selector(showClipboardHistory), "hosts": #selector(connectToHost),
        "settings": #selector(openSettings), "agents": #selector(toggleAgents), "next-agent": #selector(nextBlockedAgent),
        "notifications": #selector(toggleNotifications), "rename-tab": #selector(renameTab), "rename-session": #selector(renameSession),
        "clear": #selector(clearScreen), "next-prompt": #selector(nextPrompt), "previous-prompt": #selector(previousPrompt),
        "bigger-text": #selector(biggerText), "smaller-text": #selector(smallerText), "actual-size": #selector(actualSizeText),
        "reload": #selector(reloadConfiguration),
        "pane-left": #selector(paneLeft), "pane-right": #selector(paneRight), "pane-up": #selector(paneUp), "pane-down": #selector(paneDown),
        "resize-left": #selector(resizeLeft), "resize-right": #selector(resizeRight), "resize-up": #selector(resizeUp),
        "resize-down": #selector(resizeDown), "zoom": #selector(zoomPane), "undo-close": #selector(undoClose),
        "quick-terminal": #selector(toggleQuickTerminal),
    ]

    private func performAction(_ name: String) {
        guard state != nil, let s = Self.actionSelectors[name] else { return }
        _ = perform(s, with: nil)
    }

    /// Menu / manual "Check for Updates…". Always reports its result.
    @objc func checkForUpdates(_ sender: Any?) {
        UpdateChecker.shared.check()
    }

    /// Create another window. Called from File→New Window, Dock-menu
    /// New Window, ⌘N. Subsequent windows skip the launch overlay so
    /// the user doesn't see the intro every time.
    @discardableResult
    func openNewWindow(showLaunchOverlay: Bool = false,
                        restore: SessionStore.Window? = nil) -> WindowController {
        let wc = WindowController(
            prefs: prefs,
            ghostty: ghostty,
            themes: themes,
            fonts: fonts,
            notifications: notifications,
            tabGroups: tabGroups,
            showLaunchOverlay: showLaunchOverlay,
            restore: restore
        )
        windows.append(wc)
        Sounds.play(.open)
        DetachedSessions.shared.refreshSoon()
        watchRemoteHosts()
        // Per-window close confirmation routes through windowShouldClose
        // (red button, ⌘⇧W, and the performClose that drains the last pane).
        wc.window.delegate = self
        clog("conterm: openNewWindow #\(wc.window.windowNumber) → windows=\(windows.count) nsappWindows=\(NSApp.windows.count)")
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: wc.window,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            guard let closing = note.object as? NSWindow else { return }
            // SYNCHRONOUS remove — Task wrapping was making the removal
            // race with AppKit's check for "is the last window gone?",
            // and AppKit could decide to terminate before our windows[]
            // was up to date.
            MainActor.assumeIsolated {
                let beforeOurs = self.windows.count
                // Free this window's libghostty surfaces as it commits to
                // closing. closeTab leaves the last tab intact (so a
                // cancelled close stays usable), so teardown lands here for
                // every close path — red button, ⌘⇧W, and the performClose
                // that drains the last tab.
                if let wc = self.windows.first(where: { $0.window === closing }) {
                    wc.state.undoClose.flush()
                    // Before its surfaces go: the record holds their history.
                    self.settleSession(of: wc)
                    // An alert asked here is answered as cancelled, so
                    // whatever awaits it doesn't wait on a window that's gone.
                    wc.state.answerDropAlert()
                    for tab in wc.state.tabs {
                        for pane in tab.paneTree.root.leaves() {
                            pane.controller?.forceFreeSurface()
                        }
                    }
                }
                self.windows.removeAll { $0.window === closing }
                Sounds.play(.close)
                DetachedSessions.shared.refreshSoon()
                self.watchRemoteHosts()
                // Settings or About left open would keep an app without
                // terminals running.
                if self.windows.isEmpty { UtilityWindow.closeAll() }
                // Agent presence is counted across `windows`, so it is
                // recounted once this one is out.
                AgentCenter.shared.noteAgentActivity()
                let afterOurs = self.windows.count
                // Count visible windows AppKit knows about (subtract
                // the one currently closing — it's still in NSApp.windows
                // during willCloseNotification).
                let nsappVisible = NSApp.windows.filter {
                    $0.isVisible && $0 !== closing
                }.count
                clog("conterm: window#\(closing.windowNumber) closing — ours \(beforeOurs)→\(afterOurs), nsapp-visible-after=\(nsappVisible)")
            }
        }
        return wc
    }

    /// Dock menu: the two ways to start work, then every agent waiting on
    /// the user — the one thing worth reaching from outside the app — each
    /// jumping to its pane. macOS appends the window list itself.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let newWindow = NSMenuItem(title: "New Window",
                                    action: #selector(newWindow(_:)),
                                    keyEquivalent: "")
        newWindow.target = self
        menu.addItem(newWindow)

        let newTab = NSMenuItem(title: "New Tab",
                                 action: #selector(newTab(_:)),
                                 keyEquivalent: "")
        newTab.target = self
        menu.addItem(newTab)

        let waiting = AgentCenter.shared.entries.filter { $0.phase == .attention }
        if !waiting.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: waiting.count == 1 ? "Waiting on You"
                                                              : "\(waiting.count) Waiting on You",
                                    action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for entry in waiting.prefix(8) {
                let where_ = entry.dirLabel == "—" ? "" : " — \(entry.dirLabel)"
                let mi = NSMenuItem(title: entry.tool.displayName + where_,
                                    action: #selector(jumpToWaitingAgent(_:)),
                                    keyEquivalent: "")
                mi.target = self
                mi.representedObject = entry.id
                menu.addItem(mi)
            }
        }
        return menu
    }

    @objc private func jumpToWaitingAgent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let entry = AgentCenter.shared.entries.first(where: { $0.id == id }) else { return }
        NSApp.activate(ignoringOtherApps: true)
        AgentCenter.shared.jump(to: entry)
    }

    /// Re-open a window if the user clicks the Dock icon while no
    /// windows are visible (standard macOS Finder/Safari behavior).
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                        hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            openNewWindow()
        }
        return true
    }

    // MARK: - Menu actions (called from MainMenu)

    /// Checks the View menu's mode items against the state they mirror, and
    /// greys out what needs a window when none is open.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let windowless: Set<Selector> = [
            #selector(newWindow(_:)), #selector(showAboutPanel(_:)),
            #selector(checkForUpdates(_:)), #selector(quitOrCloseWindow(_:)),
            #selector(openProjectPage(_:)), #selector(openIssues(_:)),
            #selector(toggleQuickTerminal(_:)),
        ]
        if NSApp.keyWindow is QuickPanel {
            return item.action.map { windowless.contains($0) || $0 == #selector(openSettings(_:)) } ?? false
        }
        guard !windows.isEmpty, state != nil else {
            return item.action.map(windowless.contains) ?? false
        }
        // With Settings or About in front, what acts on a terminal is off:
        // its shortcut would change a window the user isn't looking at.
        if NSApp.keyWindow is UtilityWindow {
            let anywhere: Set<Selector> = [
                #selector(openSettings(_:)), #selector(showShortcuts(_:)),
                #selector(reloadConfiguration(_:)), #selector(closeActive(_:)),
                #selector(closeWindow(_:)), #selector(setLayout(_:)),
                #selector(toggleAutoHideSidebar(_:)),
            ]
            guard let action = item.action,
                  windowless.contains(action) || anywhere.contains(action) else { return false }
        }
        // Disabled, their ⌘G chords pass through to the terminal.
        if item.action == #selector(findNext(_:)) || item.action == #selector(findPrevious(_:)) {
            return state.searchOpen
        }
        if item.action == #selector(undoClose(_:)) {
            let last = state.undoClose.closed.last
            item.title = last.map { $0.isTab ? "Undo Close Tab" : "Undo Close Pane" } ?? "Undo Close"
            return last != nil
        }
        if item.action == #selector(zoomPane(_:)) {
            let tree = state.selectedTab?.paneTree
            item.state = check(tree?.zoomed != nil)
            return tree?.root.isLeaf == false
        }
        switch MenuTag(rawValue: item.tag) {
        case .layoutHorizontal: item.state = check(prefs.tabOrientation == .horizontal)
        case .layoutVertical:   item.state = check(prefs.tabOrientation == .vertical)
        case .layoutAgents:     item.state = check(prefs.tabOrientation == .agents)
        case .autoHideSidebar:
            item.state = check(prefs.autoHideSidebar)
            return prefs.tabOrientation == .vertical
        case nil: break
        }
        return true
    }

    private func check(_ on: Bool) -> NSControl.StateValue { on ? .on : .off }

    /// Customized "About Conterm X" panel. Standard macOS layout: big
    /// app icon, name, version, copyright line. Name attribution lives
    /// in the copyright string only — no separate credits block.
    @objc func showAboutPanel(_ sender: Any?) {
        AboutPanel.shared.show()
    }

    @objc func newWindow(_ sender: Any?)         { openNewWindow() }
    @objc func newTab(_ sender: Any?)            { state.addTab() }
    @objc func closeActive(_ sender: Any?) {
        if let utility = NSApp.keyWindow as? UtilityWindow { return utility.performClose(sender) }
        state.closeActivePaneOrTab()
    }
    /// Close only the focused window (⌘⇧W). Routes through performClose so
    /// windowShouldClose can confirm; never quits the app.
    @objc func closeWindow(_ sender: Any?)       { NSApp.keyWindow?.performClose(nil) }

    /// ⌘Q closes just the focused window while more than one is open, and only
    /// quits the app (with its save prompt) when closing the last one.
    @objc func quitOrCloseWindow(_ sender: Any?) {
        if windows.count > 1,
           let key = NSApp.keyWindow,
           windows.contains(where: { $0.window === key }) {
            key.performClose(nil)
        } else {
            NSApp.terminate(sender)
        }
    }
    @objc func splitRight(_ sender: Any?)        { state.splitSelected(direction: .horizontal) }
    @objc func openFiles(_ sender: Any?)         { state.openBlock("files") }
    @objc func splitDown(_ sender: Any?)         { state.splitSelected(direction: .vertical) }
    @objc func paneLeft(_ sender: Any?)          { state.focusPane(.left) }
    @objc func paneRight(_ sender: Any?)         { state.focusPane(.right) }
    @objc func paneUp(_ sender: Any?)            { state.focusPane(.up) }
    @objc func paneDown(_ sender: Any?)          { state.focusPane(.down) }
    @objc func resizeLeft(_ sender: Any?)        { state.resizePane(.left) }
    @objc func resizeRight(_ sender: Any?)       { state.resizePane(.right) }
    @objc func resizeUp(_ sender: Any?)          { state.resizePane(.up) }
    @objc func resizeDown(_ sender: Any?)        { state.resizePane(.down) }
    @objc func undoClose(_ sender: Any?)         { state.reopenClosed() }
    @objc func zoomPane(_ sender: Any?)          { state.toggleZoom() }
    @objc func toggleQuickTerminal(_ sender: Any?) { QuickTerminal.shared.toggle() }
    @objc func togglePalette(_ sender: Any?)     {
        state.togglePalette()
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
    @objc func openSettings(_ sender: Any?)      { SettingsModel.shared.show() }
    @objc func renameTab(_ sender: Any?) {
        guard let tab = state.selectedTab else { return }
        state.beginRename(tab)
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
    @objc func showSearch(_ sender: Any?) {
        state.toggleSearch()
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
    @objc func findNext(_ sender: Any?)     { _ = state.navigateSearch(next: true) }
    @objc func findPrevious(_ sender: Any?) { _ = state.navigateSearch(next: false) }
    @objc func clearScreen(_ sender: Any?) {
        _ = state.selectedTab?.paneTree.activePane?.controller?
            .performBindingAction("clear_screen")
        Sounds.play(.confirm)
    }
    @objc func showAllTabs(_ sender: Any?) {
        state.tabOverview.isOpen ? state.tabOverview.dismiss(state) : state.tabOverview.open(state)
    }
    @objc func toggleAgents(_ sender: Any?) {
        state.toggleAgentCenter()
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
    @objc func toggleNotifications(_ sender: Any?) {
        withAnimation(Theme.Spring.bouncy) { state.notificationsOpen.toggle() }
    }
    @objc func setLayout(_ sender: NSMenuItem) {
        let mode: Preferences.TabOrientation
        switch MenuTag(rawValue: sender.tag) {
        case .layoutVertical: mode = .vertical
        case .layoutAgents:   mode = .agents
        default:              mode = .horizontal
        }
        withAnimation(Theme.Spring.soft) { prefs.tabOrientation = mode }
    }
    @objc func toggleAutoHideSidebar(_ sender: Any?) { prefs.autoHideSidebar.toggle() }
    @objc func previousPrompt(_ sender: Any?) { jumpToPrompt(-1) }
    @objc func nextPrompt(_ sender: Any?)     { jumpToPrompt(1) }
    private func jumpToPrompt(_ delta: Int) {
        _ = state.selectedTab?.paneTree.activePane?.controller?
            .performBindingAction("jump_to_prompt:\(delta)")
        Sounds.play(.move)
    }
    @objc func selectNextTab(_ sender: Any?)     { stepTab(1) }
    @objc func selectPreviousTab(_ sender: Any?) { stepTab(-1) }
    private func stepTab(_ delta: Int) {
        let tabs = state.tabs
        guard tabs.count > 1,
              let at = tabs.firstIndex(where: { $0.id == state.selectedID }) else { return }
        state.select(tabs[((at + delta) % tabs.count + tabs.count) % tabs.count].id)
    }
    @objc func showBriefing(_ sender: Any?)       { state.openBriefing() }
    @objc func showAgentHistory(_ sender: Any?)   { state.openAgentToolsForActivePane() }
    @objc func showWorktreeReview(_ sender: Any?) { state.openWorktreeReviewForActivePane() }
    @objc func biggerText(_ sender: Any?)     { fontBinding("increase_font_size:1") }
    @objc func smallerText(_ sender: Any?)    { fontBinding("decrease_font_size:1") }
    @objc func actualSizeText(_ sender: Any?) { fontBinding("reset_font_size") }
    private func fontBinding(_ action: String) {
        _ = state.selectedTab?.paneTree.activePane?.controller?.performBindingAction(action)
        Sounds.play(.move)
    }
    @objc func reloadConfiguration(_ sender: Any?) { reloadConfigAndReapplyBlur(); Sounds.play(.confirm) }
    @objc func selectTabFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        state.select(id)
    }
    @objc func selectPaneFromMenu(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        state.selectPaneByIndex(index)
    }
    @objc func jumpToPane(_ sender: Any?)       { openPalette(.sessions) }
    @objc func nextBlockedAgent(_ sender: Any?) { AgentCenter.shared.jumpToNextAttention() }
    @objc func showTabGroups(_ sender: Any?)    { openPalette(.groups) }
    @objc func connectToHost(_ sender: Any?)    { openPalette(.sshHosts) }
    @objc func showClipboardHistory(_ sender: Any?) { openPalette(.clipboard) }
    @objc func showShellHistory(_ sender: Any?) { openPalette(.shellHistory) }
    @objc func showFavorites(_ sender: Any?)    { openPalette(.favorites) }
    @objc func showRunInAllTerminals(_ sender: Any?) { openPalette(.runAll) }
    private func openPalette(_ mode: AppState.PaletteMode) {
        state.openPalette(mode: mode)
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
    @objc func openInFinder(_ sender: Any?)  { state.openCurrentDir(in: .finder) }
    @objc func openInCursor(_ sender: Any?)  { state.openCurrentDir(in: .cursor) }
    @objc func openInVSCode(_ sender: Any?)  { state.openCurrentDir(in: .vscode) }
    @objc func showShortcuts(_ sender: Any?) { SettingsModel.shared.show(.shortcuts) }
    @objc func showWelcome(_ sender: Any?) { state?.setupWizardVisible = true }
    @objc func openProjectPage(_ sender: Any?)  { open("https://github.com/mahdiarfrm/conterm-x") }
    @objc func openIssues(_ sender: Any?)       { open("https://github.com/mahdiarfrm/conterm-x/issues") }
    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    /// Catches app-level shortcuts before they reach the SurfaceView.
    /// `nil` swallows; returning the event lets it pass through.
    private func installShortcutMonitor() {
        // Re-arm palette hover on first mouse movement. While the
        // palette is open hover is suppressed so a stationary cursor
        // can't override arrow-key navigation.
        mouseMovedMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            guard let self, self.state != nil else { return event }
            if self.state.paletteOpen, !self.state.paletteHoverArmed {
                self.state.paletteHoverArmed = true
            }
            return event
        }

        // Scroll-wheel events default to the view under the cursor,
        // which is usually a terminal pane, not the palette. While the
        // palette is open we capture them and translate into focus
        // steps, always swallowing the event so the terminal underneath
        // never scrolls.
        //
        // Two device classes need different handling:
        //
        //  • Trackpad / Magic Mouse (`hasPreciseScrollingDeltas`) report
        //    a stream of small pixel deltas — a gentle two-finger scroll
        //    can be well under a point per event, so a fixed magnitude
        //    gate would drop them. Accumulate the deltas and step one row
        //    per `step` points. Momentum (post-lift glide) is ignored so
        //    the selection only tracks the fingers, never coasts.
        //
        //  • A notched mouse wheel reports one discrete event per detent
        //    (often a sub-1.0 delta): one row per detent, no gate.
        //
        // `scrollingDeltaY` (not the deprecated `deltaY`) honors the
        // system natural-scroll direction in both paths.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self, self.state != nil, !(event.window is UtilityWindow) else { return event }
            guard self.state.paletteOpen else { return event }
            let dy = event.scrollingDeltaY
            if event.hasPreciseScrollingDeltas {
                // Skip the inertial glide after the fingers lift.
                guard event.momentumPhase == [] else { return nil }
                self.paletteScrollAccum += dy
                let step = 18.0
                while self.paletteScrollAccum >= step {
                    self.paletteScrollAccum -= step
                    self.state.paletteFocusedIndex -= 1
                }
                while self.paletteScrollAccum <= -step {
                    self.paletteScrollAccum += step
                    self.state.paletteFocusedIndex += 1
                }
                // Don't carry a partial step into the next gesture.
                if event.phase == .ended || event.phase == .cancelled {
                    self.paletteScrollAccum = 0
                }
            } else {
                guard dy != 0 else { return nil }
                self.state.paletteFocusedIndex += dy > 0 ? -1 : 1
            }
            return nil
        }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if QuickTerminal.shared.recording { QuickTerminal.shared.record(event); return nil }
            if let utility = NSApp.keyWindow as? UtilityWindow { return utility.route(event) }
            if let quick = NSApp.keyWindow as? QuickPanel { return quick.route(event) }
            // During the last-window-close race `state` (windows.first?.state)
            // is nil; a dispatched key event would otherwise crash on the IUO.
            guard self.state != nil else { return event }

            // The close/quit prompt and an in-window alert own the keyboard
            // while up: Esc cancels, Return confirms, and nothing else
            // reaches the terminal under them. ⌘-chords still pass.
            if let asking = self.windows.first(where: { $0.state.closePrompt != nil }) {
                switch event.keyCode {
                case 53:      asking.state.answerClosePrompt(confirmed: false); return nil
                case 36, 76:  asking.state.answerClosePrompt(confirmed: true);  return nil
                default:
                    if !event.modifierFlags.contains(.command) { return nil }
                }
            }
            if let asking = self.windows.first(where: { $0.state.dropAlert != nil }),
               let alert = asking.state.dropAlert {
                switch event.keyCode {
                case 53:      asking.state.answerDropAlert(); return nil
                case 36, 76:
                    if alert.returnAnswers { asking.state.answerDropAlert(0) }
                    return nil
                default:
                    if !event.modifierFlags.contains(.command) { return nil }
                }
            }

            // The welcome owns the keyboard while it's up: Return moves on,
            // Esc and ⌘[ go back, the arrows do both, ⌘Q still quits, Tab and
            // Space work its controls, and nothing reaches the terminal behind it.
            // A question it asks is a sheet with keys of its own.
            if let flow = self.state.welcomeFlow, NSApp.keyWindow == nil || NSApp.keyWindow === self.state.ownWindow {
                let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                switch (event.keyCode, mods) {
                // Not a held Return, which would run through every page.
                case (36, []), (76, []):  if !event.isARepeat { flow.next() }
                case (53, []), (33, [.command]): flow.back()
                case (123, _):            flow.back()
                case (124, _):            if !flow.isLast { flow.next() }
                case (12, [.command]):    return event   // ⌘Q
                case (48, []), (48, [.shift]), (49, []):
                    if !(NSApp.keyWindow?.firstResponder is Ghostty.SurfaceView) { return event }
                default:                  break
                }
                return nil
            }

            // Settings has text fields, and is in front of what the rest of
            // the shortcuts act on.
            if self.state.settingsOpen, !self.state.paletteOpen {
                if event.keyCode == 53 { SettingsModel.shared.escape(); return nil }
                switch TextEditingKeys.route(event, in: NSApp.keyWindow) {
                case .done:       return nil
                case .deliver:    return event
                case .notForText: break
                }
                guard event.modifierFlags.contains(.command) else { return event }
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "w", ",":      self.state.settingsOpen = false; return nil
                case "q", "h", "m": return event
                default:            return nil
                }
            }

            if self.state.tabOverview.isOpen, !self.state.paletteOpen, self.state.dropAlert == nil,
               self.state.closePrompt == nil, self.state.tabOverview.key(event, self.state) {
                return nil
            }

            // The keys of init.lua, where the terminal has the keyboard.
            if !self.state.paletteOpen, !self.state.searchOpen, !self.state.agentCenterOpen, self.state.agentTools == nil,
               LuaActions.shared.press(event, typing: NSApp.keyWindow?.firstResponder is NSText) {
                return nil
            }

            // Esc: bump the palette's tick so it can unwind one level
            // before closing.
            if event.keyCode == 53 {
                if self.state.paletteOpen      { self.state.paletteEscTick &+= 1; return nil }
                if self.state.searchOpen       { self.state.toggleSearch();       return nil }
                if self.state.agentTools != nil { self.state.closeAgentTools(); return nil }
                if self.state.agentCenterOpen  { self.state.toggleAgentCenter();  return nil }
                return event
            }

            // Palette navigation: while open, the TextField swallows up/
            // down arrows + return, so SwiftUI's .onMoveCommand on a
            // parent view never fires. We intercept at the monitor level
            // and route to AppState. Codes: 125=↓, 126=↑, 36=⏎, 51=⌫.
            if self.state.paletteOpen {
                let cmdOnly = event.modifierFlags.contains(.command) &&
                              !event.modifierFlags.contains(.option) &&
                              !event.modifierFlags.contains(.control) &&
                              !event.modifierFlags.contains(.shift)
                // ⌘⌫ deletes the focused favorite.
                if event.keyCode == 51, cmdOnly {
                    self.state.paletteDeleteTick &+= 1
                    return nil
                }
                if cmdOnly, let n = Int(event.charactersIgnoringModifiers ?? ""),
                   AppState.paletteCategories.indices.contains(n - 1) {
                    withAnimation(Theme.Spring.snappy) {
                        self.state.paletteMode = AppState.paletteCategories[n - 1].mode
                    }
                    return nil
                }
                switch event.keyCode {
                case 126: self.state.paletteFocusedIndex -= 1; return nil
                case 125: self.state.paletteFocusedIndex += 1;  return nil
                case 36:  self.state.paletteRunTick &+= 1;     return nil
                default: break
                }
            }

            let cmd  = event.modifierFlags.contains(.command)
            let opt  = event.modifierFlags.contains(.option)
            let ctrl = event.modifierFlags.contains(.control)
            let shift = event.modifierFlags.contains(.shift)
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // Standard editing shortcuts for SwiftUI text surfaces (the
            // note editor, palette search, rename fields). The Edit menu
            // deliberately carries no key equivalents so it never shadows
            // libghostty's own ⌘C / ⌘V inside the terminal — so dispatch
            // the selectors here, gated on an NSText first responder. The
            // terminal's SurfaceView isn't NSText, so its copy/paste path
            // stays untouched.
            if cmd, !opt, !ctrl, NSApp.keyWindow?.firstResponder is NSText {
                let action: Selector?
                switch key {
                case "a": action = #selector(NSText.selectAll(_:))
                case "c": action = #selector(NSText.copy(_:))
                case "v": action = #selector(NSText.paste(_:))
                case "x": action = #selector(NSText.cut(_:))
                case "z": action = shift ? Selector(("redo:")) : Selector(("undo:"))
                default:  action = nil
                }
                if let action, NSApp.sendAction(action, to: nil, from: nil) {
                    return nil
                }
            }

            // ⌘↑ / ⌘↓ → jump to the previous / next shell prompt, using
            // libghostty's OSC 133 command marks. Requires shell
            // integration (on by default); `jump_to_prompt` is a no-op
            // returning false when there are no marks or the action
            // isn't supported, in which case the key falls through to
            // the terminal untouched. 126 = ↑, 125 = ↓.
            if cmd && !opt && !ctrl && !shift,
               event.keyCode == 126 || event.keyCode == 125,
               !self.state.paletteOpen, !self.state.searchOpen,
               let surface = self.state.selectedTab?.paneTree.activePane?.controller {
                let delta = event.keyCode == 126 ? "-1" : "1"
                if surface.performBindingAction("jump_to_prompt:\(delta)") {
                    return nil
                }
            }

            // ⌘1..⌘9 → jump to tab N.
            if cmd && !opt && !ctrl && !shift,
               key.count == 1, let digit = Int(key), digit >= 1, digit <= 9 {
                self.state.selectTab(index: digit)
                return nil
            }

            // ⌥1..⌥9 → focus pane N in current tab. Index matches the
            // keybind chip shown in each pane's floating title bar.
            // characters() (not unmodified) on Option-digit yields a
            // symbol on most layouts; we use the unshifted codepoint
            // from charactersIgnoringModifiers instead.
            if opt && !cmd && !ctrl && !shift {
                // `charactersIgnoringModifiers`, because ⌥ composes: the layout
                // turns ⌥A into `å` and there is no digit or letter left to
                // match on the composed form.
                let unshifted = event.charactersIgnoringModifiers ?? ""
                if unshifted.count == 1, let digit = Int(unshifted),
                   digit >= 1, digit <= 9 {
                    self.state.selectPaneByIndex(digit)
                    return nil
                }
            }

            // ⌘⇧D = horizontal split (down); ⌘D = vertical split (right).
            if cmd && shift && key == "d" {
                self.state.splitSelected(direction: .vertical)
                return nil
            }
            // ⌘⇧T = put back what was closed last. Never the terminal's.
            if cmd && shift && !opt && !ctrl && key == "t" {
                self.state.reopenClosed()
                return nil
            }
            // ⌘⇧↩ = the active pane fills its tab, or goes back.
            if cmd && shift && !opt && !ctrl && (event.keyCode == 36 || event.keyCode == 76), self.state.toggleZoom() {
                return nil
            }
            // ⌘⇧A = toggle the agent command center.
            if cmd && shift && key == "a" {
                self.state.toggleAgentCenter()
                NSApp.keyWindow?.makeFirstResponder(nil)
                return nil
            }
            // ⌘⇧K = Favorites, ⌘⇧I = Run in All Terminals; again closes.
            if cmd && shift && !opt && !ctrl && (key == "k" || key == "i") {
                self.state.togglePalette(mode: key == "k" ? .favorites : .runAll)
                NSApp.keyWindow?.makeFirstResponder(nil)
                return nil
            }
            // NB: modified Return (⌘/⌥-Return) is intentionally NOT
            // consumed here. It's handled in SurfaceView.keyDown — we
            // skip forwarding it to libghostty (so it doesn't print the
            // stray ";7;13~" CSI sequence) but let it propagate through
            // AppKit so global shortcuts (e.g. a window-tiling app's
            // maximize) still receive it.
            // ⌘G / ⌘⇧G: step the find matches while a search session is
            // live; otherwise the key reaches the terminal untouched.
            if cmd && !opt && !ctrl && key == "g" {
                if self.state.navigateSearch(next: !shift) { return nil }
                return event
            }
            // Everything else below uses plain ⌘ (no other mods).
            guard cmd, !opt, !ctrl, !shift else { return event }
            switch key {
            case "k":
                self.state.togglePalette()
                // Drop the SurfaceView's first-responder claim so SwiftUI's
                // TextField inside the palette can pull focus. Without this
                // step typing keys still goes into the terminal under the
                // palette.
                NSApp.keyWindow?.makeFirstResponder(nil)
                return nil
            case "t": self.state.addTab();                                  return nil
            case "w": self.state.closeActivePaneOrTab();                    return nil
            case ",": SettingsModel.shared.show();                         return nil
            case "d": self.state.splitSelected(direction: .horizontal);     return nil
            case "f":
                self.state.toggleSearch()
                NSApp.keyWindow?.makeFirstResponder(nil)
                return nil
            case "e":
                // Use selection for find. The core takes the needle and
                // reports back via START_SEARCH, which opens the bar
                // pre-filled. No selection → the key stays with the app.
                if self.state.selectedTab?.paneTree.activePane?.controller?
                    .performBindingAction("search_selection") == true {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    return nil
                }
                return event
            default:  return event
            }
        }
    }

    /// Standard macOS behavior: double-click the title-bar strip
    /// (top ~30 pt of the window content area) to zoom. Our SwiftUI
    /// `.gesture(TapGesture(count: 2))` is attached to the tab bar
    /// only, which leaves the corners (above the traffic lights and
    /// to the far right of the bar) unhandled. This monitor catches
    /// any left-mouse-down with clickCount == 2 in that top strip
    /// and zooms the key window.
    private func installTitleBarDoubleClickMonitor() {
        titleBarClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self,
                  event.clickCount == 2,
                  let window = event.window ?? NSApp.keyWindow,
                  self.windows.contains(where: { $0.window === window })
            else { return event }

            // event.locationInWindow has y measured from BOTTOM-left.
            // Top strip = y between (frame.height - 32) and frame.height.
            let h = window.frame.size.height
            let y = event.locationInWindow.y
            guard y >= h - 32 else { return event }

            // Hit-test the click. If it lands on a tab pill's
            // ClickCatcher view (or any descendant of one), the
            // double-click is for renaming — let it pass through
            // untouched. Only zoom when the click is on EMPTY title-
            // bar space.
            if let hit = window.contentView?.hitTest(event.locationInWindow) {
                var v: NSView? = hit
                while let vv = v {
                    if vv is ClickCatcher.CatcherView { return event }
                    v = vv.superview
                }
            }

            window.performZoom(nil)
            return nil
        }
    }

    /// App-level occlusion driver. App activation/resign and post-sleep
    /// wake are process-wide events, so one set of observers fans them out
    /// to every window's renderer occlusion — instead of each
    /// WindowController registering its own app-scoped (`object: nil`)
    /// observers, which made a single notification fire once per open
    /// window. Per-window occlusion-state changes stay local to each
    /// WindowController. AppDelegate lives for the process lifetime, so
    /// these are never torn down.
    /// Show the "while you were away" card in one window only — the key
    /// one, else the first. Every window shares the same Briefing, so
    /// presenting per window would stack the same summary N times.
    private func presentBriefingIfDue() {
        guard Briefing.shared.shouldPresent else { return }
        Briefing.shared.shouldPresent = false
        let target = windows.first { $0.window.isKeyWindow } ?? windows.first
        guard let target, !target.state.briefingOpen else { return }
        target.state.openBriefing()
    }

    private func installOcclusionCoordinator() {
        let nc = NotificationCenter.default
        occlusionObservers = [
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.windows.forEach { $0.state.syncSurfaceOcclusion() }
                }
            },
            nc.addObserver(forName: NSApplication.didResignActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.windows.forEach { $0.state.syncSurfaceOcclusion() }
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
                    self?.windows.forEach {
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
        guard let w = window else { return }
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

    /// Per-window close guard, asked under the same "Confirm before quit"
    /// preference. Returning false cancels; true closes only THIS window.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let wc = windows.first(where: { $0.window === sender }) else { return true }
        guard prefs?.confirmBeforeQuit == true else { return true }

        // ⌘W on the last pane asks to end it; every other way of closing a
        // window leaves its shells running unless told otherwise.
        let keepDefault = wc.state.closeOutcome != .end
        let paneCount = wc.state.tabs.reduce(0) { $0 + $1.paneTree.root.leaves().count }
        let agents = wc.state.tabs
            .flatMap { $0.paneTree.root.leaves() }
            .filter { $0.agent.phase != .idle }

        let message: String
        if let agent = agents.first {
            message = agents.count == 1
                ? "\(agent.agent.tool.displayName) is running here."
                : "\(agents.count) agents are running in this window."
        } else {
            message = paneCount > 1
                ? "It has \(paneCount) panes."
                : "It has one shell."
        }
        let detaches = CxServer.toolPath != nil
        let restoreDefault = detaches ? keepDefault : prefs?.rememberWindowState == true

        // A window that can't show the in-window prompt asks with the
        // system alert.
        guard sender.isVisible, !sender.isMiniaturized else {
            guard let keep = Self.runCloseAlert(
                title: "Close this window?", message: message, confirm: "Close",
                option: detaches ? "Keep its shells running" : nil, restore: restoreDefault)
            else { wc.state.closeOutcome = .detach; return false }
            wc.state.closeOutcome = keep ? .detach : .end
            return true
        }

        // Asked in the window itself; the close is re-issued on a yes.
        // `close()` does not come back through `windowShouldClose`.
        guard wc.state.closePrompt == nil else { return false }
        wc.state.askBeforeClosing(.window, message: message, restore: restoreDefault) {
            [weak wc, weak sender] confirmed, keep in
            guard let wc, let sender else { return }
            wc.state.closeOutcome = confirmed && !keep ? .end : .detach
            guard confirmed else { return }
            // Let the prompt's drop collapse before the window goes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { sender.close() }
        }
        return false
    }

    /// Close a window and leave its shells running, without asking: nothing
    /// is lost by it.
    @objc func detachSession(_ sender: Any?) {
        guard let wc = windows.first(where: { $0.window === NSApp.keyWindow }) else { return }
        wc.state.closeOutcome = .detach
        wc.window.close()
    }

    @objc func renameSession(_ sender: Any?) { state.beginRenameSession() }
    @objc func copySessionLink(_ sender: Any?) { copyLink(to: state) }
    @objc func copyTabLink(_ sender: Any?) { copyLink(to: state, tab: state.selectedTab) }

    /// Show a session: its window if it has one, else a new window attached
    /// to its shells.
    func openSession(_ info: Cx.SessionInfo) {
        if let host = info.host { return openRemoteSession(info.id, on: host) }
        if let wc = windows.first(where: { $0.state.sessionID.uuidString == info.id }) {
            wc.window.makeKeyAndOrderFront(nil)
            return
        }
        let stored = CxServer.session(info.id)
        guard let window = stored.flatMap(SessionStore.window(from:))
                ?? (stored == nil && info.panes == [info.id] ? SessionStore.window(forLooseShell: info) : nil)
        else {
            DropAlert(topic: "Sessions", title: "Can't open this session",
                      message: "Its record is gone or can't be read.", tone: .bad).ask()
            return
        }
        openNewWindow(restore: window)
        CxServer.layoutChanged()
    }

    // MARK: Server events

    /// Agents in sessions no window shows, to tell a change from a repeat.
    private var hiddenAgents: [String: Cx.Agent.Phase] = [:]

    /// `host`: the machine it happened on, when not this one.
    func handle(_ e: Cx.Event, from host: String? = nil) {
        switch e.event {
        case .opened, .exited, .renamed, .agent, .placed, .arranged: DetachedSessions.shared.refreshSoon()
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
                    openRemoteSession(e.session, pane: e.pane, on: there, activate: true)
                }
                return
            }
            // With two copies running, the one showing it answers, else the
            // one that keeps the session.
            guard let id = e.session, wc != nil || InstanceState.ownsSession,
                  let info = CxServer.session(id) else { return }
            openSession(info)
            NSApp.activate(ignoringOtherApps: true)
            if let pane = e.pane.flatMap(UUID.init(uuidString:)) {
                windows.first { $0.state.sessionID.uuidString == id }?.state.jumpToPane(pane)
            }
        case .act:
            if let id = e.pane.flatMap(UUID.init(uuidString:)) {
                // For one pane, in whichever window has it.
                let words = (e.command ?? "").split(separator: " ").map(String.init)
                window(with: id, on: host)?.arrange(id, words)
            } else if host == nil, InstanceState.ownsSession, let name = e.command { performAction(name) }
        case .regrouped:
            if let r = e.regroup, let wc { wc.state.regroup(r) }
            else if host == nil, InstanceState.ownsSession, let id = e.session { SessionStore.settleRegroups(of: id) }
        case .renamed:
            if let wc, wc.state.sessionLabel != e.label { wc.state.sessionLabel = e.label }
        case .agent: agentReported(e, from: host)
        case .exited:
            e.pane.map { hiddenAgents[$0] = nil }
            // A shell's own surface says when it ends; a block has none.
            if let id = e.pane.flatMap(UUID.init(uuidString:)),
               window(with: id, on: host)?.pane(id: id)?.content?.seesItsEnd != true { closeEnded(id, on: host) }
        case .block:
            BlockModel.take(e, from: host)
            // One in a session of another machine: its own knows of no pane that ends.
            if e.name == "closed", let id = e.block.flatMap(UUID.init(uuidString:)),
               window(with: id, on: host)?.pane(id: id)?.host != nil { closeEnded(id, on: host) }
        case .browse:
            // The window showing it opens it, or whoever is in charge.
            guard let what = e.text, wc != nil || InstanceState.ownsSession else { return }
            FarFiles.open(what, from: host) { [weak self] in self?.notifications?.post(tool: .generic, title: $0, message: $1) }
        case .opened, .command, .connection, .output: break
        }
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
        let shown = windows.lazy.flatMap(\.state.tabs).flatMap { $0.paneTree.root.leaves() }
            .first { $0.id.uuidString == id }
        if let shown {
            // The terminal passes these on too, but only one a second for the
            // whole app; what it drops arrives here.
            let word = switch e.agent?.phase {
            case .working: "prompt"
            case .attention: "attention"
            case .ready: "idle"
            case nil: "end"
            }
            let tool = e.agent?.tool ?? shown.agent.tool.rawValue
            shown.controller?.onAgentNotify?("", "conterm-agent:\(tool):\(word):\(e.agent?.transcript ?? "")")
            hiddenAgents[id] = nil
            return
        }
        // Closed a moment ago; what it still does is no news.
        guard UUID(uuidString: id).map({ UndoClose.waiting[$0] == nil }) ?? true else { return }
        let before = hiddenAgents.updateValue(e.agent?.phase ?? .ready, forKey: id)
        guard InstanceState.ownsSession, let agent = e.agent, let session = e.session,
              agent.phase != before, let notifications else { return }
        let tool = AgentTool(rawValue: agent.tool) ?? .generic
        let name = host.map { h in
            RemoteHosts.shared.hosts[h]?.sessions.first { $0.id == session }.map { "\($0.name) on \(CxRemote.display(h))" } ?? "a session on \(h)"
        } ?? CxServer.session(session)?.name ?? "a detached session"
        if agent.phase == .attention {
            notifications.post(tool: tool, title: "\(tool.displayName) needs you", message: "Waiting in \(name)", sound: .attention)
        } else if agent.phase == .ready, before == .working {
            notifications.post(tool: tool, title: "\(tool.displayName) finished", message: "In \(name)")
        }
    }

    func labelSession(_ id: String, _ label: String?) {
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

    private func endShells(of wc: WindowController) {
        let id = wc.state.sessionID.uuidString
        let all = wc.state.tabs.flatMap { $0.paneTree.root.leaves() }
        for p in all { if let host = p.host { RemoteHosts.shared.kill(p.id, on: host) } }
        let panes = all.filter { $0.host == nil }.map(\.id.uuidString)
        if let host = wc.state.host { RemoteHosts.shared.end(id, panes: panes, on: host) }
        CxServer.end(id, panes: panes)
        SessionStore.forgetSent(id)
    }

    /// Record or end the session of a window that is closing. The last
    /// window's counts as open, so it is there again at the next launch.
    private func settleSession(of wc: WindowController) {
        // A quit has decided already, for every window.
        guard !sessionDecisionMade else { return }
        let others = windows.filter { $0 !== wc }
        let remember = prefs?.rememberWindowState == true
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
            SessionStore.save(windows: [wc], open: others.isEmpty && remember)
            DetachedSessions.shared.noteReleased(wc.state.sessionID.uuidString)
        case .end: endShells(of: wc)
        case .exited:
            if let host = wc.state.host { RemoteHosts.shared.forgetIfDead(wc.state.sessionID.uuidString, on: host) }
            CxServer.forgetIfDead(wc.state.sessionID.uuidString)
            SessionStore.forgetSent(wc.state.sessionID.uuidString)
        }
    }

    /// The window on screen that holds an in-window question: the key one,
    /// else the first visible and not minimised.
    private func frontWindow() -> WindowController? {
        let host = windows.first { $0.window === NSApp.keyWindow }
            ?? frontTerminal
        guard let host, host.window.isVisible, !host.window.isMiniaturized else { return nil }
        return host
    }

    /// Where a `DropAlert` is asked; nil when no window is on screen, the
    /// front one is already asking something, or the question comes from
    /// Settings, which would cover it.
    func alertHost() -> WindowController? {
        guard !(NSApp.keyWindow is UtilityWindow), let host = frontWindow(), host.state.dropAlert == nil,
              host.state.closePrompt == nil else { return nil }
        return host
    }

    /// The system-alert form of the close/quit question, for when no window
    /// can host the in-window prompt. Returns the restore choice, or nil on
    /// cancel.
    private static func runCloseAlert(title: String, message: String,
                                      confirm: String, option: String? = nil,
                                      restore: Bool) -> Bool? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        // Only the copy holding the session lock saves one; a second copy
        // says so instead of offering a choice that does nothing.
        let save = NSButton(checkboxWithTitle: option ?? "Restore tabs & panes on next launch",
                            target: nil, action: nil)
        let offers = option != nil || InstanceState.ownsSession
        if offers {
            save.state = restore ? .on : .off
            alert.accessoryView = save
        } else {
            alert.informativeText = message + "\n\n" + sessionOwnedElsewhere
        }
        alert.addButton(withTitle: confirm)    // .alertFirstButtonReturn
        alert.addButton(withTitle: "Cancel")   // .alertSecondButtonReturn
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return offers && save.state == .on
    }

    /// Why a second running copy of Conterm X neither restores nor saves tabs.
    static let sessionOwnedElsewhere =
        "Another copy of Conterm X is running and keeps the session, so this one's tabs aren't saved."

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Defensive: only terminate when WE have zero windows left.
        // AppKit calls this when it thinks the last window closed; if
        // a second window we created isn't yet in NSApp.windows for
        // some timing reason, the default `true` could quit us with a
        // live window still present. windows.isEmpty is the source of
        // truth on our side.
        let ours = windows.count
        let nsapp = NSApp.windows.filter(\.isVisible).count
        clog("conterm: shouldTerminate? ours=\(ours) nsapp-visible=\(nsapp)")
        return ours == 0
    }

    /// Set once `applicationShouldTerminate` has handled the session
    /// snapshot (saved or cleared), so `applicationWillTerminate`'s
    /// best-effort save doesn't re-write a session the user just chose
    /// to discard.
    private var sessionDecisionMade = false

    /// Saves the session once a minute while windows are open, so a crash
    /// or a forced quit restores the last minute rather than the last clean
    /// quit. Unchanged snapshots aren't rewritten (`SessionStore.write`).
    private var sessionAutosave: Timer?

    private func startSessionAutosave() {
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autosaveSession() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        sessionAutosave = timer
        ServerEvents.shared.onEvent = { [weak self] in self?.handle($0) }
        ServerEvents.shared.onConnect = { [weak self] in
            // A record sent again brings back what was changed meanwhile.
            for wc in self?.windows ?? [] where wc.state.host == nil { SessionStore.forgetSent(wc.state.sessionID.uuidString) }
            CxServer.layoutChanged()
            BlockModel.reconnected(to: nil)
            BlockModel.learnTypes(of: nil)
        }
        ServerEvents.shared.start()
        startRemoteHosts()
        CxServer.saveLayout = { [weak self] in self?.autosaveSession() }
    }

    private func autosaveSession() {
        // Stand down once a quit or a closing window has decided what the
        // file holds, including "don't save".
        guard !sessionDecisionMade, !windows.isEmpty else { return }
        saveAll()
    }

    /// Without "remember windows" the sessions are still recorded, as
    /// detached: their shells run on, and something has to lead back to them.
    private func saveAll() {
        let remember = prefs?.rememberWindowState == true
        guard remember || CxServer.toolPath != nil else { return }
        SessionStore.save(windows: windows, open: remember)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Snapshot HERE — not in applicationWillTerminate. By the time
        // applicationWillTerminate fires, AppKit has already started
        // ordering our windows out, leaving `windows[]` empty so the
        // save would be a no-op (stale-restore bug).

        // Only confirm on an EXPLICIT quit (⌘Q) — i.e. windows are
        // still open. When the user closes the last pane/window with
        // ⌘W, AppKit also routes through here but `windows` is already
        // empty; that's not a "quit", so skip the dialog and just
        // terminate (there's nothing open left to save).
        guard !windows.isEmpty else {
            sessionDecisionMade = true
            return .terminateNow
        }
        if quitConfirmed { return .terminateNow }

        // No confirmation → preserve the prior behaviour (save iff the
        // remember-state preference is on) and quit immediately.
        // To an update the user has agreed already.
        guard prefs?.confirmBeforeQuit == true, !UpdateChecker.shared.isRelaunching else {
            saveAll()
            sessionDecisionMade = true
            return .terminateNow
        }

        let restoreDefault = prefs?.rememberWindowState == true

        // The in-window prompt answers later, so this quit is cancelled and
        // re-issued on a yes. A quit the system is waiting on — log out,
        // restart, shut down carry a reason on the quit event — can't be
        // cancelled without aborting that, and a quit with no window on
        // screen has nowhere to ask: both get the system alert.
        let systemQuit = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(0x7768_793F /* 'why?' */)) != nil
        let message = CxServer.toolPath == nil
            ? "Running commands in your tabs will be ended."
            : systemQuit
            ? "Your tabs, folders, history and Claude conversations come back when you reopen. Other running programs will be ended."
            : "Your shells keep running and come back when you reopen. Turn restore off to end them."
        guard !systemQuit, let host = frontWindow() else {
            guard let restore = Self.runCloseAlert(title: "Quit Conterm X?", message: message,
                                                   confirm: "Quit", restore: restoreDefault)
            else { return .terminateCancel }
            persistQuitChoice(restore: restore)
            return .terminateNow
        }

        if host.state.closePrompt == nil {
            host.window.makeKeyAndOrderFront(nil)
            host.state.askBeforeClosing(.quit, message: message, restore: restoreDefault) {
                [weak self] confirmed, restore in
                guard confirmed, let self else { return }
                self.persistQuitChoice(restore: restore)
                self.quitConfirmed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { NSApp.terminate(nil) }
            }
        }
        return .terminateCancel
    }

    /// Set once the in-window quit prompt was answered yes; the re-issued
    /// terminate passes straight through.
    private var quitConfirmed = false

    private func persistQuitChoice(restore: Bool) {
        if restore {
            SessionStore.save(windows: windows)
        } else {
            // Fresh next launch — drop any saved snapshot, and end the shells
            // it named: nothing would lead back to them.
            SessionStore.clear()
            windows.forEach(endShells)
            QuickTerminal.shared.end()
        }
        sessionDecisionMade = true
    }

    func applicationWillTerminate(_ notification: Notification) {
        defer { RemoteHosts.shared.handOver(); FarFiles.stop() }
        // Nothing can bring these back any more.
        windows.forEach { $0.state.undoClose.flush() }
        QuickTerminal.shared.state?.undoClose.flush()
        // Best-effort second save in case applicationShouldTerminate was
        // bypassed (e.g. uncaught signal). Skip if we already made the
        // save/discard decision above, so a "don't restore" choice
        // isn't undone here.
        guard !sessionDecisionMade, !windows.isEmpty else { return }
        saveAll()
    }
}
