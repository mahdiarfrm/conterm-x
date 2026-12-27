import AppKit
import CxCore
import Combine
import Foundation
import SwiftUI

/// App-level observable state. Holds the libghostty `App`, the tab list,
/// the focused tab, and command-palette visibility. Pinned to main.
@MainActor
final class AppState: ObservableObject {
    @Published var tabs: [Tab] = []
    @Published var selectedID: UUID? {
        didSet { syncSurfaceOcclusion() }
    }
    @Published var paletteOpen: Bool = false {
        didSet {
            if !paletteOpen { pickingSessionHost = false }
            hear(oldValue, paletteOpen)
        }
    }
    @Published var launchOverlayVisible: Bool = false

    /// Index of the focused row in the palette (0-based). Updated by the
    /// event monitor on up/down; consumed by CommandPalette for rendering
    /// and by Enter to invoke the focused command.
    @Published var paletteFocusedIndex: Int = 0 {
        // Under the pointer it would sound with every row passed over.
        didSet { if paletteOpen, !paletteHoverArmed, paletteFocusedIndex != oldValue { Sounds.play(.move) } }
    }

    /// While `false`, palette rows ignore `onHover` events so the
    /// (often hidden) cursor sitting on top of a row can't snap focus
    /// back when the user is navigating with arrow keys. Re-armed
    /// the moment the mouse moves (see `AppDelegate` monitors).
    @Published var paletteHoverArmed: Bool = true
    /// Bumped each time the event monitor fires Enter while the palette
    /// is open. CommandPalette watches it and runs the focused command.
    @Published var paletteRunTick: Int = 0 { didSet { Sounds.play(.confirm) } }
    /// Bumped each time the event monitor fires Esc while the palette
    /// is open — lets the palette unwind one mode level at a time
    /// (edit → list → command-root → closed).
    @Published var paletteEscTick: Int = 0
    /// Bumped on ⌘⌫ while palette open — palette interprets it
    /// contextually (delete focused note in list mode, delete current
    /// note in edit mode).
    @Published var paletteDeleteTick: Int = 0

    /// Notification-center glass panel (bell button next to search).
    @Published var notificationsOpen: Bool = false { didSet { hear(oldValue, notificationsOpen) } }
    @Published var otherSessionsOpen = false { didSet { hear(oldValue, otherSessionsOpen) } }
    /// The layout button is showing all three.
    @Published var layoutsOpen = false
    let tabOverview = TabOverviewModel()

    /// Agent command center (this window): a roster of every running agent
    /// across all windows, with jump + inline control. Toggled by ⌘⇧A or
    /// the toolbar button; presented as a docked right rail.
    @Published var settingsOpen = false
    @Published var agentCenterOpen: Bool = false { didSet { hear(oldValue, agentCenterOpen) } }

    /// Which section of the agent center is showing: the live roster, or
    /// the activity log (the old notification center, folded in).
    enum AgentCenterTab: String { case live, activity }
    @Published var agentCenterTab: AgentCenterTab = .live

    /// Find bar (per-window). Terminal scope drives libghostty's search
    /// engine — the renderer highlights matches and scrolls to the
    /// selection, and the active pane mirrors count/selected. The
    /// conversation scope searches the pane's agent transcript instead:
    /// a Claude Code fullscreen session lives on the alternate screen,
    /// so its conversation never enters scrollback and the transcript
    /// is the only searchable record of it.
    enum SearchScope: String { case terminal, conversation }
    @Published var searchOpen: Bool = false { didSet { hear(oldValue, searchOpen) } }
    @Published var searchQuery: String = ""
    @Published var searchScope: SearchScope = .terminal
    /// The pane the current find session targets, captured at open —
    /// switching panes mid-search must end THIS pane's session, not
    /// whichever pane is active by then.
    weak var searchPane: Pane?

    /// The welcome, in this window only: on first run it is the intro,
    /// and it comes back at each launch until finished or skipped.
    /// Settings ▸ Run setup wizard opens it again. Setting this starts or
    /// ends a run in `welcomeFlow`.
    @Published var setupWizardVisible: Bool = false {
        didSet {
            guard setupWizardVisible != oldValue else { return }
            if setupWizardVisible { startWelcome() } else { welcomeFlow = nil; welcomeLight = nil }
        }
    }
    /// The run on screen while the welcome is up.
    @Published private(set) var welcomeFlow: WelcomeFlow?
    /// The look picked there, shown by the window before it is saved.
    @Published private(set) var welcomeLight: Bool?

    /// Current palette mode. Controls what the palette renders and how
    /// arrow/enter/esc are interpreted.
    /// The lists the palette opens on, each under ⌘ and its place here.
    static let paletteCategories: [(mode: PaletteMode, title: String, symbol: String)] = [
        (.actions, "Commands", "command"), (.sessions, "Sessions", "macwindow"), (.agents, "Agents", "sparkles"),
        (.shellHistory, "History", "clock"), (.sshHosts, "Hosts", "network"), (.clipboard, "Clipboard", "doc.on.doc"),
    ]

    enum PaletteMode: Equatable {
        case commands              // default: the lists to pick from, or what a search finds
        case actions               // every command, the most used first
        case sessions              // browse all open panes across windows
        case agents                // panes with a live agent, needs-you first
        case shellHistory          // fuzzy-search the user's zsh/bash history
        case sshHosts              // pick an ssh host (recents first, then all)
        case clipboard             // recent copies from panes (session-only)
        case groups                // manage tab groups: rename / recolor / reorder
        case favorites             // saved commands: run one here, or save the query
        case runAll                // type one command into every terminal at a prompt

    }
    @Published var paletteMode: PaletteMode = .commands {
        didSet { if paletteMode != .sshHosts { pickingSessionHost = false } }
    }
    /// The SSH hosts list is up to choose where a new session goes, rather
    /// than to connect in a tab.
    @Published var pickingSessionHost = false

    let ghostty: Ghostty.App?
    let prefs: Preferences

    /// This window's own terminal theme (a `ThemeCatalog` theme id).
    /// Nil = follow the global theme (`ThemeCatalog.current`, or the
    /// user's config when `prefs.themeFromConfig` is on). Applied to
    /// this window's surfaces only — see `setWindowTheme` — and
    /// persisted per window by `SessionStore`.
    @Published var windowThemeID: String?

    /// When true, this window ignores `windowThemeID` and themes
    /// itself from the light/dark pair below, switching live with
    /// macOS appearance. Both slots nil = follow the global theme.
    @Published var windowThemeFollowsSystem: Bool = false
    @Published var windowLightThemeID: String?
    @Published var windowDarkThemeID: String?

    /// The theme this window renders right now (nil = global).
    var effectiveWindowThemeID: String? {
        ThemeCatalog.effectiveThemeID(
            fixed: windowThemeID, light: windowLightThemeID,
            dark: windowDarkThemeID,
            followsSystem: windowThemeFollowsSystem,
            isDark: ThemeCatalog.systemIsDark)
    }

    /// True when the window carries any theme of its own, fixed or
    /// following macOS — drives the picker's scope and reset button.
    var hasWindowTheme: Bool {
        windowThemeID != nil || windowLightThemeID != nil
            || windowDarkThemeID != nil
    }

    /// The `.contermConfigReloaded` observer. A global reload pushes
    /// the global config to EVERY surface, so a window holding an
    /// override re-applies its own theme on top (see init).
    private var configReloadObserver: NSObjectProtocol?

    /// Fires when macOS switches Light/Dark; a following window
    /// re-themes itself (see `systemAppearanceChanged`).
    private var appearanceObserver: NSObjectProtocol?

    /// Weak handle to THIS state's NSWindow. Set by WindowController
    /// right after AppState is created. Used by closeTab so we close
    /// the window that owns this state, not whichever window happens
    /// to be key at the moment.
    weak var ownWindow: NSWindow?

    /// The quick terminal's: a pane, and none of a window's bars and panels.
    var isQuick = false

    /// What was closed here in the last seconds.
    private(set) lazy var undoClose = UndoClose(host: host)

    /// Designated init takes injected shared deps so multiple AppState
    /// instances (one per window) all use the same libghostty App,
    /// and Preferences. The first AppState in the process
    /// creates the libghostty App via `Ghostty.App()`; everything else
    /// passes that same reference in.
    init(prefs: Preferences,
         ghostty: Ghostty.App?,
         showLaunchOverlay: Bool,
         restore: SessionStore.Window? = nil) {
        self.sessionID = restore?.sessionID.flatMap(UUID.init(uuidString:)) ?? UUID()
        self.sessionLabel = restore?.label
        self.settledRegroups = restore?.settled ?? []
        self.layoutRevision = restore?.revision ?? 0
        self.host = restore?.host
        self.prefs = prefs
        self.ghostty = ghostty
        // Drop a saved theme whose file is gone (renamed/removed
        // theme, older build): the window follows the global theme
        // and the picker shows no dead selection.
        let restoredThemeID = ThemeCatalog.validatedThemeID(restore?.themeID)
        self.windowThemeID = restoredThemeID
        if restore?.themeID != nil, restoredThemeID == nil {
            clog("conterm: saved window theme '\(restore?.themeID ?? "")' "
                 + "no longer exists — following the global theme")
        }
        // Same validation for the follow-macOS pair; following with
        // both slots gone is no override at all, so drop that too.
        let restoredLight = ThemeCatalog.validatedThemeID(restore?.lightThemeID)
        let restoredDark = ThemeCatalog.validatedThemeID(restore?.darkThemeID)
        self.windowLightThemeID = restoredLight
        self.windowDarkThemeID = restoredDark
        self.windowThemeFollowsSystem = restore?.themeFollowsSystem == true
            && (restoredLight != nil || restoredDark != nil)
        // On a first run the welcome is the intro: it replaces the launch
        // overlay in the launch window and is up from the first frame, so
        // the terminal never shows beneath it first. SPLASH_SCREEN keeps
        // the overlay for previewing it.
        let env = ProcessInfo.processInfo.environment
        let welcomeFirst = showLaunchOverlay
            && env["SPLASH_SCREEN"] == nil
            && (env["SETUP_WIZARD"] != nil || prefs.needsWelcome)
            && !AppState.wizardPresentedThisLaunch
        if welcomeFirst { AppState.wizardPresentedThisLaunch = true }
        self.launchOverlayVisible = showLaunchOverlay && !welcomeFirst
        self.setupWizardVisible = welcomeFirst
        // A global config reload (theme pick, font change, blur
        // slider…) pushes the global config to every surface,
        // clobbering this window's theme. Re-apply the override on
        // top. Registered before any surface exists; the surfaces a
        // restored window creates later pick the theme up in
        // `makePaneSurface` instead.
        //
        // Deliberately synchronous (no queue): `reloadConfig` posts
        // this from the main actor, and the re-apply must land in the
        // same turn — queued for the next runloop pass, a themed
        // window renders one frame of global colors on every reload.
        configReloadObserver = NotificationCenter.default.addObserver(
            forName: .contermConfigReloaded, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyWindowTheme() }
        }
        appearanceObserver = DistributedNotificationCenter.default()
            .addObserver(
                forName: NSNotification.Name(
                    "AppleInterfaceThemeChangedNotification"),
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.systemAppearanceChanged()
                }
            }
        if let r = restore, !r.tabs.isEmpty {
            // Rehydrate every saved tab, splits included.
            for entry in r.tabs {
                let title = entry.customTitle ? entry.title : entry.indexLabel
                let tab = Tab(indexLabel: entry.indexLabel,
                              customTitle: entry.customTitle ? title : nil)
                if let treeSnap = entry.tree {
                    // Full pane-tree restore: rebuild splits + cwds, then
                    // restore focus to the saved active pane by its
                    // depth-first leaf index (UUIDs are regenerated).
                    let restored = PaneTree()
                    restored.root = PaneNode.from(snapshot: treeSnap)
                    let leaves = restored.root.leaves()
                    let activeIdx = entry.activePaneIndex ?? 0
                    if leaves.indices.contains(activeIdx) {
                        restored.activePaneID = leaves[activeIdx].id
                    } else if let firstLeaf = leaves.first {
                        restored.activePaneID = firstLeaf.id
                    }
                    tab.paneTree = restored
                } else if let leaf = tab.paneTree.root.leaves().first {
                    // Legacy snapshot (cwd only): single-leaf fallback.
                    leaf.startingDir = entry.cwd
                    leaf.cwd = entry.cwd
                }
                if let gid = entry.groupID, let uuid = UUID(uuidString: gid) {
                    tab.groupID = uuid
                }
                tabs.append(tab)
            }
            let idx = max(0, min(r.selectedIndex, tabs.count - 1))
            selectedID = tabs[idx].id
            focusActiveSurface()
        } else {
            addTab()
        }
        // Assigned during init, so its didSet didn't run.
        if setupWizardVisible { startWelcome() }
        // Guarantee the launch overlay tears down on a fixed wall-clock
        // schedule, independent of any SwiftUI view lifecycle.
        scheduleLaunchOverlayDismissIfNeeded()
    }

    /// Starts a welcome run over this window. Settings and the palette
    /// close first, since the stage covers them and takes the keyboard.
    private func startWelcome() {
        let flow = WelcomeFlow(prefs: prefs)
        flow.onLook = { [weak self] in self?.welcomeLight = $0 }
        flow.onDone = { [weak self] in
            withAnimation(.easeOut(duration: 0.15)) { self?.setupWizardVisible = false }
        }
        welcomeFlow = flow
        settingsOpen = false
        if paletteOpen { togglePalette() }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// True once the launch overlay's guaranteed teardown has been
    /// scheduled, so we never schedule it twice (and re-fired view
    /// `onAppear`s can't compound it).
    private var launchDismissScheduled = false

    /// Schedule a single, view-independent teardown of the launch
    /// overlay. It isn't left to the overlay: its `onAppear` fires again
    /// whenever its place in the ZStack changes (any sibling overlay
    /// toggling), and a dismissal timed there would restart each time.
    func scheduleLaunchOverlayDismissIfNeeded() {
        guard launchOverlayVisible else {
            // No launch overlay will play (animation off + already
            // launched) — still surface the first-run wizard shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.maybeShowSetupWizard()
            }
            return
        }
        guard !launchDismissScheduled else { return }
        launchDismissScheduled = true
        // The intro ends itself at about 2.6 s; this is the backstop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self] in
            guard let self else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                self.launchOverlayVisible = false
            }
            self.prefs.hasLaunched = true
            self.maybeShowSetupWizard()
        }
    }

    /// Once per app launch, in a single window, present the first-run
    /// setup wizard if it hasn't been completed or skipped yet.
    private static var wizardPresentedThisLaunch = false
    func maybeShowSetupWizard() {
        // `SETUP_WIZARD=1` in the env forces the wizard on for visual
        // testing, bypassing `needsWelcome`.
        let forced = ProcessInfo.processInfo.environment["SETUP_WIZARD"] != nil
        guard (forced || prefs.needsWelcome),
              !AppState.wizardPresentedThisLaunch else { return }
        AppState.wizardPresentedThisLaunch = true
        withAnimation(Theme.Spring.bouncy) { setupWizardVisible = true }
    }

    func dismissLaunchOverlay() {
        launchOverlayVisible = false
        prefs.hasLaunched = true
    }

    isolated deinit {
        if let configReloadObserver {
            NotificationCenter.default.removeObserver(configReloadObserver)
        }
        if let appearanceObserver {
            DistributedNotificationCenter.default()
                .removeObserver(appearanceObserver)
        }
    }

    // MARK: - Per-window theme

    /// Set this window's fixed terminal theme and push it to every
    /// live pane in the window; nil drops the whole override (fixed,
    /// follow-macOS, and both slots) back to the global theme. Other
    /// windows keep the global theme (`ThemeCatalog.current`).
    /// Persisted per window by `SessionStore`.
    func setWindowTheme(_ id: String?) {
        windowThemeID = id
        windowThemeFollowsSystem = false
        if id == nil {
            windowLightThemeID = nil
            windowDarkThemeID = nil
        }
        pushWindowTheme()
    }

    /// Switch this window between its fixed theme and following
    /// macOS Light/Dark. Turning follow on seeds the current
    /// appearance's slot from the fixed theme when the pair is
    /// empty; turning it off keeps the theme currently on screen
    /// as the fixed one, so the window doesn't jump.
    func setWindowThemeFollowsSystem(_ on: Bool) {
        if on {
            if windowLightThemeID == nil, windowDarkThemeID == nil,
               let fixed = windowThemeID {
                if ThemeCatalog.systemIsDark {
                    windowDarkThemeID = fixed
                } else {
                    windowLightThemeID = fixed
                }
            }
            windowThemeFollowsSystem = true
        } else {
            // Unconditionally: an older fixed theme must not come
            // back over the pair theme currently on screen.
            let shown = effectiveWindowThemeID
            windowThemeFollowsSystem = false
            windowThemeID = shown
        }
        pushWindowTheme()
    }

    /// Fill one follow-macOS slot (the picker's Light/Dark chips
    /// choose which) and push the result.
    func setWindowSlotTheme(_ id: String?, dark: Bool) {
        if dark { windowDarkThemeID = id } else { windowLightThemeID = id }
        pushWindowTheme()
    }

    /// macOS switched Light/Dark: a following window swaps themes.
    /// (Queued delivery is fine here — the system animates its own
    /// transition, unlike the reload path's flash constraint.)
    func systemAppearanceChanged() {
        guard windowThemeFollowsSystem else { return }
        applyWindowTheme()
    }

    /// Push the effective theme to this window's surfaces. While
    /// the user's config owns the colors, push the plain chain
    /// instead — the config wins, matching the picker's disabled
    /// state.
    private func pushWindowTheme() {
        guard let ghostty else { return }
        ghostty.applyTheme(
            prefs.themeFromConfig ? nil : effectiveWindowThemeID,
            to: liveControllers)
    }

    /// Re-apply this window's override after a global reload pushed
    /// the global config to every surface. Windows without an
    /// override already hold the right config, so they skip the
    /// rebuild entirely.
    func applyWindowTheme() {
        guard let id = effectiveWindowThemeID, !prefs.themeFromConfig,
              let ghostty else { return }
        ghostty.applyTheme(id, to: liveControllers)
    }

    /// Every live pane surface in this window.
    private var liveControllers: [Ghostty.SurfaceController] {
        tabs.flatMap { $0.paneTree.root.leaves() }
            .compactMap(\.controller)
    }

    /// The palette's Settings command.
    func toggleSettings() { SettingsModel.shared.show() }

    func toggleAgentCenter() {
        withAnimation(Theme.Spring.bouncy) { agentCenterOpen.toggle() }
    }

    /// Open the agent center to a specific section — the bell targets
    /// Activity, the palette's Agents command targets Live.
    func openAgentCenter(tab: AgentCenterTab) {
        agentCenterTab = tab
        guard !agentCenterOpen else { return }
        withAnimation(Theme.Spring.bouncy) { agentCenterOpen = true }
    }

    /// ⌘F / toolbar toggle for the find bar.
    func toggleSearch() {
        if searchOpen { closeSearch() } else { openSearch(prefill: nil) }
    }

    /// Open the find bar, optionally seeded with a needle (the core's
    /// `search_selection` path). Scope defaults to whatever can actually
    /// see the pane's content: an agent on the alternate screen keeps
    /// its conversation in the transcript, not scrollback.
    func openSearch(prefill: String?) {
        if let prefill, !prefill.isEmpty {
            searchQuery = prefill
        } else if !searchOpen {
            searchQuery = ""
        }
        let pane = selectedTab?.paneTree.activePane
        if let block = pane?.block { block.filter = block.filter ?? ""; return }
        searchPane = pane
        if prefill == nil, let pane, pane.agent.phase != .idle,
           pane.noScrollback, pane.agentTranscriptPath != nil {
            searchScope = .conversation
        } else {
            searchScope = .terminal
        }
        guard !searchOpen else { return }
        withAnimation(Theme.Spring.bouncy) { searchOpen = true }
    }

    /// Open the find bar pinned to the focused pane's agent
    /// conversation — the Agent Center's per-agent search.
    func openConversationSearch() {
        openSearch(prefill: nil)
        if selectedTab?.paneTree.activePane?.agentTranscriptPath != nil {
            searchScope = .conversation
        }
    }

    /// Close the bar and end the core session (clears the in-terminal
    /// highlights).
    func closeSearch() {
        guard searchOpen else { return }
        (searchPane ?? selectedTab?.paneTree.activePane)?.controller?.endSearch()
        dismissSearchBar()
    }

    /// Core-initiated end (an `end_search` keybind fired inside the
    /// terminal): hide the bar without echoing `end_search` back.
    func searchEndedByCore() {
        guard searchOpen else { return }
        dismissSearchBar()
    }

    private func dismissSearchBar() {
        withAnimation(Theme.Spring.snappy) { searchOpen = false }
        searchQuery = ""
        searchPane = nil
        focusActiveSurface()
    }

    /// ⌘G / ⌘⇧G. Consumed (true) only while a search session is live,
    /// so the key otherwise reaches the terminal untouched.
    @discardableResult
    func navigateSearch(next: Bool) -> Bool {
        guard let pane = searchPane ?? selectedTab?.paneTree.activePane,
              pane.searchTotal != nil else { return false }
        pane.controller?.navigateSearch(next: next)
        return true
    }

    // MARK: - Remote file drop (scp)

    /// Best ssh target for a detected host: the user's own most recent `ssh`
    /// invocation of it (which carries the login, `root@web-01`), else the
    /// bare host.
    private static func resolveHostTarget(_ host: String) -> String {
        SSHHistory.recentTargets(limit: 50)
            .first { $0 == host || $0.hasSuffix("@\(host)") } ?? host
    }

    weak var notificationStore: NotificationStore?

    /// A file dropped on an SSH pane uploads to the pane's remote
    /// working directory instead of pasting a meaningless local path;
    /// on success the remote paths are typed at the prompt — the same
    /// affordance a local drop gives (and what agents read). Returns
    /// false when the pane isn't remote, so the caller falls back to
    /// the local path-paste.
    func uploadDroppedFiles(_ paths: [String], to pane: Pane) -> Bool {
        if let host = host(of: pane), pane.remoteHost == nil || pane.remoteHost == CxRemote.display(host), !paths.isEmpty { return copyDropped(paths, to: pane, on: host) }
        guard let host = pane.remoteHost, !paths.isEmpty else { return false }
        // The dial is how the shell reached this machine; the host alone is
        // whatever the far end calls itself, which may resolve nowhere here
        // or resolve on the wrong port.
        let dial = pane.remoteDial
        let target = dial?.target ?? Self.resolveHostTarget(host)
        // Only the far end can say where the remote shell is. Until it has
        // reported one, `cwd` holds a local path that means nothing there,
        // so those uploads land in the remote $HOME instead.
        let cwd = pane.cwd ?? ""
        let dir = (pane.cwdIsRemote && cwd.hasPrefix("/")) ? cwd : ""
        let names = paths.map { ($0 as NSString).lastPathComponent }
        let label = names.count == 1 ? names[0] : "\(names.count) files"
        pane.upload = Pane.Upload(label: label, phase: .uploading)
        Task.detached(priority: .userInitiated) {
            // A dropped folder is a directory tree; without -r scp refuses it.
            let recursive = paths.contains { path in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
                    && isDir.boolValue
            }
            let destination = "\(target):\(dir.isEmpty ? "" : dir + "/")"
            let args = InstanceState.sshArguments
                + ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-q"]
                + (recursive ? ["-r"] : [])
                + (dial?.scpFlags ?? [])
                + paths + [destination]
            clog("upload: scp " + args.joined(separator: " "))
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/scp")
            p.arguments = args
            let err = Pipe()
            p.standardOutput = FileHandle.nullDevice
            p.standardError = err
            do {
                try p.run()
            } catch {
                await MainActor.run {
                    Self.settleUpload(pane, label: label, phase: .failed)
                    self.notificationStore?.post(tool: .generic,
                                                 title: "Upload failed",
                                                 message: error.localizedDescription)
                }
                return
            }
            p.waitUntilExit()
            let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(),
                                encoding: .utf8) ?? ""
            let status = p.terminationStatus
            clog("upload: scp exited \(status)"
                 + (stderr.isEmpty ? "" : " — " + stderr
                    .trimmingCharacters(in: .whitespacesAndNewlines)))
            await MainActor.run {
                if status == 0 {
                    Self.settleUpload(pane, label: label, phase: .done)
                    for name in names {
                        let remote = dir.isEmpty ? name : dir + "/" + name
                        pane.controller?.sendText(Self.quoteForShell(remote) + " ")
                    }
                    self.notificationStore?.post(tool: .generic,
                        title: "Uploaded to \(target)",
                        message: "\(names.joined(separator: ", ")) → \(dir.isEmpty ? "~" : dir)")
                } else {
                    Self.settleUpload(pane, label: label, phase: .failed)
                    self.notificationStore?.post(
                        tool: .generic,
                        title: "Upload failed",
                        message: Self.uploadFailure(stderr, status: status, target: target))
                }
            }
        }
        return true
    }

    /// scp's own first line, unless it names a cause the user can act on.
    /// A GUI process has no terminal to ask a passphrase on, so every
    /// interactive path shows up here as a refusal.
    private static func uploadFailure(_ stderr: String, status: Int32,
                                      target: String) -> String {
        let line = stderr.split(whereSeparator: \.isNewline)
            .map(String.init)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            ?? "scp exited \(status)"
        let low = line.lowercased()
        if low.contains("permission denied") || low.contains("publickey") {
            return "\(target) refused the key. Uploads can't type a password — "
                + "load the key with ssh-add first."
        }
        if low.contains("could not resolve hostname") {
            return "\(target) isn't a name this Mac can reach. Connect by the "
                + "name in ~/.ssh/config so the upload can follow."
        }
        if low.contains("host key verification failed") {
            return "\(target)'s host key isn't trusted for this login yet."
        }
        return line
    }

    /// Flip the pane's upload badge to its verdict, then retire it —
    /// unless a newer drop has already replaced it.
    /// The same for a window whose shells are all on another machine, over
    /// the connection it has. The paths are typed as a drop here types them,
    /// so an agent there sees the files.
    private func copyDropped(_ paths: [String], to pane: Pane, on host: String) -> Bool {
        let label = paths.count == 1 ? (paths[0] as NSString).lastPathComponent : "\(paths.count) files"
        pane.upload = Pane.Upload(label: label, phase: .uploading)
        FarFiles.upload(paths, to: host) { [weak self] r in
            switch r {
            case .success(let there):
                Self.settleUpload(pane, label: label, phase: .done)
                for p in there { pane.controller?.sendText(Self.quoteForShell(p) + " ") }
            case .failure(let e):
                Self.settleUpload(pane, label: label, phase: .failed)
                self?.notificationStore?.post(tool: .generic, title: "Upload failed", message: e.description)
            }
        }
        return true
    }

    private static func settleUpload(_ pane: Pane, label: String,
                                     phase: Pane.Upload.Phase) {
        let settled = Pane.Upload(label: label, phase: phase)
        pane.upload = settled
        DispatchQueue.main.asyncAfter(deadline: .now()
                                      + (phase == .failed ? 4.0 : 2.5)) {
            if pane.upload == settled { pane.upload = nil }
        }
    }

    /// Bring an arbitrary pane forward from anywhere in the app: locate the owning window /
    /// tab, select + focus it, key the window, then claim the surface's first
    /// responder on the next turn.
    func jumpToPane(_ paneID: UUID) {
        guard let wc = (NSApp.delegate as? AppDelegate)?.windows.first(where: { wc in
            wc.state.tabs.contains { $0.paneTree.root.leaves().contains { $0.id == paneID } }
        }) else { return }
        let st = wc.state
        guard let tab = st.tabs.first(where: {
            $0.paneTree.root.leaves().contains { $0.id == paneID } }),
              let pane = tab.paneTree.root.leaves().first(where: { $0.id == paneID })
        else { return }
        st.select(tab.id)
        tab.paneTree.focus(pane)
        wc.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { st.focusActiveSurface() }
    }

    /// Single-quote-wrap for POSIX shells; safe for spaces, `$`,
    /// backticks, glob chars. Embedded `'` becomes `'\''`.
    nonisolated private static func quoteForShell(_ s: String) -> String {
        if s.range(of: #"[^A-Za-z0-9_/.\-]"#, options: .regularExpression) == nil {
            return s
        }
        return "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Working-tree review overlay, keyed by repository root. Holds the
    /// root rather than a pane: two agents in one repo share a tree, and
    /// the review outlives the pane that opened it.
    @Published var worktreeReview: String?

    func openWorktreeReview(root: String) {
        WorktreeWatch.shared.pin(root: root)
        withAnimation(Theme.Spring.bouncy) { worktreeReview = root }
    }

    /// Open the review for the focused pane's repo. Resolving the root can
    /// need a subprocess, so it answers asynchronously; outside a repo it
    /// never opens, which lets the palette offer the command everywhere.
    func openWorktreeReviewForActivePane() {
        let cwd = selectedTab?.paneTree.activePane?.cwd
        WorktreeWatch.shared.resolveRoot(forCwd: cwd) { [weak self] root in
            guard let self, let root else { return }
            self.openWorktreeReview(root: root)
        }
    }

    func closeWorktreeReview() {
        guard worktreeReview != nil else { return }
        withAnimation(Theme.Spring.snappy) { worktreeReview = nil }
        focusActiveSurface()
    }

    /// Agent tools panel: the infrastructure calls the agent in a pane has
    /// made, optionally opened on one of them. nil when closed.
    struct AgentToolsTarget: Equatable {
        let paneID: UUID
        var runID: String?
    }
    @Published var agentTools: AgentToolsTarget?

    func openAgentTools(paneID: UUID, runID: String? = nil) {
        withAnimation(Theme.Spring.bouncy) {
            agentTools = AgentToolsTarget(paneID: paneID, runID: runID)
        }
    }

    /// The focused pane's record, empty or not — the palette offers the
    /// command everywhere.
    func openAgentToolsForActivePane() {
        guard let id = selectedTab?.paneTree.activePaneID else { return }
        openAgentTools(paneID: id)
    }

    func closeAgentTools() {
        guard agentTools != nil else { return }
        withAnimation(Theme.Spring.snappy) { agentTools = nil }
        focusActiveSurface()
    }

    /// The pane with this id in this window, if it still exists.
    func pane(id: UUID) -> Pane? {
        for tab in tabs {
            if let p = tab.paneTree.root.leaves().first(where: { $0.id == id }) { return p }
        }
        return nil
    }

    // MARK: Close / quit prompt

    /// The confirmation shown before a window closes or the app quits.
    /// The session this window shows; permanent, and the server's key for it.
    let sessionID: UUID
    /// The machine that keeps this window's session, when not this one. Its
    /// panes run there too, but for those with a machine of their own.
    let host: String?
    /// The machine a pane runs on, when not this one.
    func host(of pane: Pane) -> String? { pane.host ?? host }
    /// Every other machine this window has to do with.
    var machines: Set<String> { Set(tabs.flatMap { $0.paneTree.root.leaves() }.compactMap(\.host) + [host].compactMap { $0 }) }
    /// Changes to the groups that came from another device and are in this
    /// window. The server drops them once a record says so.
    private(set) var settledRegroups: [String] = []

    func regroup(_ r: Cx.Regroup, in store: TabGroupStore = .shared) {
        guard !settledRegroups.contains(r.id) else { return }
        settledRegroups.append(r.id)
        withAnimation(Theme.Spring.snappy) {
            let group = store.take(r)
            for t in tabs where t.paneTree.root.leaves().contains(where: { r.panes?.contains($0.id.uuidString) == true }) {
                store.assign(t, to: group)
            }
        }
        CxServer.layoutChanged()
    }

    /// The last of the server's changes to the layout that is in this window.
    private(set) var layoutRevision: UInt64 = 0
    /// What the server knows this window by, to tell its changes from those of
    /// others that show the same session.
    let windowID = UUID().uuidString

    /// Takes over a change the server told of. After a gap it asks for what is
    /// missing: changes only make sense in their order.
    func take(_ c: LayoutChange) {
        guard c.revision > layoutRevision else { return }
        if c.by == windowID, c.revision == layoutRevision + 1 { layoutRevision = c.revision; return }
        guard c.revision == layoutRevision + 1 else {
            SessionStore.forgetSent(sessionID.uuidString)
            return CxServer.layoutChanged()
        }
        carryOut(c)
    }
    /// All that the server says this window lacks to be at `number`. If it has
    /// come further since, by the changes themselves, there is nothing to do.
    func take(_ all: [LayoutChange], upTo number: UInt64? = nil) {
        let before = layoutRevision
        for c in all where c.revision > before { carryOut(c) }
        layoutRevision = max(layoutRevision, number ?? 0)
    }

    private func carryOut(_ c: LayoutChange) {
        layoutRevision = c.revision
        let id = c.pane.flatMap(UUID.init(uuidString:)), other = c.other.flatMap(UUID.init(uuidString:))
        let tab = id.flatMap { id in tabs.first { $0.paneTree.root.findLeaf(of: id) != nil } }
        switch c.kind {
        case .place: if let p = c.placement { adopt(p) }
        case .move: if let id { movePane(id, beside: other, down: c.axis == .vertical) }
        case .swap: if let id, let other { tab?.paneTree.swap(id, other) }
        case .resize:
            if let id, let d = c.direction.flatMap({ PaneTree.Direction(rawValue: $0.rawValue) }), let step = c.step {
                tab?.paneTree.resize(id, d, by: step)
            }
        case .remove: if let id, let tab { closePane(tab: tab, paneID: id, exited: true) }
        case .group: if let r = c.regroup { regroup(r) }
        case .arrange: if let t = c.tree { arrange(t, near: id) }
        case .divide: if let id, let other, let share = c.share { tab?.paneTree.divide(id, other, at: share) }
        case .title: if let tab { if let t = c.title { renameTab(tab, to: t) } else { tab.customTitle = false; tab.refreshTitleFromMetadata() } }
        case .order:
            if let tab, let to = c.index, let from = tabs.firstIndex(where: { $0 === tab }) {
                withAnimation(Theme.Spring.snappy) { tabs.insert(tabs.remove(at: from), at: min(max(to, 0), tabs.count)) }
            }
        case .name: sessionLabel = c.title
        case .other: break
        }
        CxServer.layoutChanged()
    }

    private func arrange(_ outline: JSON, near id: UUID?) {
        let panes = Arrangement.Node.panes(outline: outline).compactMap(UUID.init(uuidString:))
        guard let tab = ([id].compactMap { $0 } + panes).lazy.compactMap({ id in self.tabs.first { $0.paneTree.root.findLeaf(of: id) != nil } }).first,
              let there = tab.paneTree.root.leaves().first?.id else { return }
        for p in panes where tab.paneTree.root.findLeaf(of: p) == nil { movePane(p, beside: there) }
        tab.paneTree.arrange(outline)
        refreshAfterRelayout(tab)
    }

    /// A pane the user asked for that is still on its way here.
    var awaited: UUID?

    /// The name the user gave it.
    @Published var sessionLabel: String? {
        didSet { CxServer.layoutChanged() }
    }

    /// What becomes of this window's shells as it closes.
    enum CloseOutcome {
        /// They run on; the session waits in the palette.
        case detach
        /// They are ended.
        case end
        /// The last one exited, so there is nothing to keep or end.
        case exited
    }
    var closeOutcome = CloseOutcome.detach

    struct ClosePrompt: Equatable, Identifiable {
        enum Kind { case window, quit }
        let id = UUID()
        let kind: Kind
        /// What closing will end, in a sentence.
        let message: String
    }

    @Published var closePrompt: ClosePrompt? { didSet { hear(oldValue != nil, closePrompt != nil) } }
    /// The prompt's switch: keep the shells when a window closes, restore at
    /// the next launch when quitting.
    @Published var closePromptRestore = false
    /// Receives the answer: confirmed, and whether to keep the session.
    private var closePromptAnswer: ((Bool, Bool) -> Void)?

    func askBeforeClosing(_ kind: ClosePrompt.Kind, message: String, restore: Bool,
                          answer: @escaping (_ confirmed: Bool, _ restore: Bool) -> Void) {
        // Closing outranks whatever else this window was asking.
        answerDropAlert()
        closePromptRestore = restore
        closePromptAnswer = answer
        closePrompt = ClosePrompt(kind: kind, message: message)
    }

    func answerClosePrompt(confirmed: Bool) {
        guard closePrompt != nil else { return }
        let answer = closePromptAnswer
        closePromptAnswer = nil
        closePrompt = nil
        if !confirmed {
            focusActiveSurface()
        }
        answer?(confirmed, closePromptRestore)
    }

    // MARK: In-window alerts

    /// The alert this window is asking; see `DropAlert.ask`.
    @Published var dropAlert: DropAlert? { didSet { hear(oldValue != nil, dropAlert != nil) } }
    private var dropAlertAnswer: ((Int) -> Void)?

    func ask(_ alert: DropAlert, answer: @escaping (Int) -> Void) {
        dropAlertAnswer = answer
        dropAlert = alert
    }

    /// Answer with the button at `index`; nil answers as the alert's cancel.
    func answerDropAlert(_ index: Int? = nil) {
        guard let alert = dropAlert else { return }
        let answer = dropAlertAnswer
        dropAlertAnswer = nil
        dropAlert = nil
        answer?(index ?? alert.cancelIndex)
    }

    /// "While you were away" card. One window shows it — the app delegate
    /// picks the key one — so a return doesn't stack the same summary on
    /// every open window.
    @Published var briefingOpen = false { didSet { hear(oldValue, briefingOpen) } }

    /// A panel that opens or goes away.
    private func hear(_ was: Bool, _ now: Bool) {
        if was != now { Sounds.play(now ? .open : .close) }
    }

    func openBriefing() {
        Briefing.shared.willPresent()
        withAnimation(Theme.Spring.bouncy) { briefingOpen = true }
    }

    func closeBriefing() {
        guard briefingOpen else { return }
        withAnimation(Theme.Spring.snappy) { briefingOpen = false }
        focusActiveSurface()
    }


    var selectedTab: Tab? {
        tabs.first(where: { $0.id == selectedID })
    }

    @discardableResult
    func addTab(title: String? = nil) -> Tab {
        // Assign the next "Terminal N" label, finding the smallest free
        // integer (so closing tab 2 and opening a new one gets "2" back).
        let inUse = Set(tabs.compactMap { Int($0.indexLabel.dropFirst("Terminal ".count)) })
        var n = 1
        while inUse.contains(n) { n += 1 }
        // Inherit cwd from the currently-active pane in the currently-
        // selected tab so the new tab opens "where I am right now".
        // `tab-inherit-working-directory = false` suppresses it, leaving
        // the cwd to libghostty's `working-directory`.
        let inherits = Ghostty.App.shared?.inheritWorkingDirectory
            .applies(to: .tab) ?? true
        let inheritedCwd = inherits ? selectedTab?.paneTree.activePane?.cwd : nil
        clog("conterm: addTab inheritedCwd=\(inheritedCwd ?? "<nil>")")
        let tab = Tab(indexLabel: "Terminal \(n)", customTitle: title)
        if let firstPane = tab.paneTree.root.leaves().first {
            firstPane.surfaceContext = .tab
            firstPane.startingDir = inheritedCwd
        }
        withAnimation(Theme.Spring.crisp) {
            tabs.append(tab)
            selectedID = tab.id
        }
        Sounds.play(.tabAdd)
        focusActiveSurface()
        return tab
    }

    /// Open a new tab and run `command` in its first pane. The command
    /// is sent once the pane's surface mounts (retry-poll, same as the
    /// palette's run-in-new-tab).
    @discardableResult
    func openTabRunning(command: String, title: String? = nil,
                        in dir: String? = nil) -> Tab {
        let inUse = Set(tabs.compactMap { Int($0.indexLabel.dropFirst("Terminal ".count)) })
        var n = 1
        while inUse.contains(n) { n += 1 }
        let tab = Tab(indexLabel: "Terminal \(n)", customTitle: title)
        if let firstPane = tab.paneTree.root.leaves().first {
            firstPane.surfaceContext = .tab
            firstPane.startingDir = dir
        }
        withAnimation(Theme.Spring.crisp) {
            tabs.append(tab)
            selectedID = tab.id
        }
        Sounds.play(.tabAdd)
        focusActiveSurface()
        if let pane = tab.paneTree.activePane {
            Self.sendWhenMounted(pane, command: command)
        }
        return tab
    }

    /// Type a command into a pane as soon as its surface mounts
    /// (retry-poll — surfaces attach a few runloop ticks after the
    /// pane exists).
    private static func sendWhenMounted(_ pane: Pane, command: String,
                                        attempts: Int = 0) {
        if let ctrl = pane.controller {
            // Surface-mounted ≠ shell-ready: wait out the launch delay so a
            // slow rc doesn't swallow the command, then paste atomically.
            let delay = Preferences.resolvedLaunchDelay
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                ctrl.sendText(command)
                ctrl.sendReturn()
            }
            return
        }
        guard attempts < 40 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            Task { @MainActor in
                sendWhenMounted(pane, command: command, attempts: attempts + 1)
            }
        }
    }

    /// Open a new tab whose first pane starts in `dir` and immediately runs
    /// an agent CLI (`claude` / `opencode`). Backs the agents sidebar's
    /// "add agent" action.
    @discardableResult
    func openAgent(command: String, in dir: String) -> Tab {
        let leaf = (dir as NSString).lastPathComponent
        let tab = openTabRunning(command: command,
                                 title: leaf.isEmpty ? nil : leaf, in: dir)
        // A directory Claude has never seen stops on its trust prompt before
        // anything runs — no transcript, no phase, and a session that reads as
        // a dormant shell when it is in fact waiting on a person.
        if command.hasPrefix("claude"), !ClaudeProjects.isTrusted(dir),
           let pane = tab.paneTree.activePane {
            pane.awaitingTrust = true
            Self.clearTrustFlagWhenAnswered(pane, dir: dir)
        }
        return tab
    }

    /// Drop the trust flag once the session is running. Polled, because the
    /// signal is a transcript appearing on disk; it gives up after a couple of
    /// minutes so a prompt you walked away from doesn't want you forever.
    private static func clearTrustFlagWhenAnswered(_ pane: Pane, dir: String,
                                                   attemptsLeft: Int = 60) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak pane] in
            guard let pane, pane.awaitingTrust else { return }
            if pane.agent.phase != .idle || ClaudeProjects.isTrusted(dir) || attemptsLeft <= 0 {
                pane.awaitingTrust = false
                return
            }
            clearTrustFlagWhenAnswered(pane, dir: dir, attemptsLeft: attemptsLeft - 1)
        }
    }

    /// `exited`: the shell in it ended by itself or was taken over by another
    /// client, so it is not this app's to end.
    func closeTab(_ tab: Tab, exited: Bool = false) {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        // Draining the last tab closes the window. Route through the
        // window's close path (performClose → windowShouldClose) so its
        // confirmation runs BEFORE any teardown — a cancelled close must
        // not leave a half-emptied window. The willClose handler frees
        // this window's surfaces once the close actually commits.
        if tabs.count == 1 {
            if exited {
                closeOutcome = .exited
                ownWindow?.close()
            } else {
                closeOutcome = .end
                ownWindow?.performClose(nil)
            }
            return
        }
        // Free EVERY libghostty surface in this tab's pane tree NOW.
        // Without this, closing a tab only dropped the Swift objects
        // and relied on ARC/deinit to call ghostty_surface_free — but a
        // lingering reference (SwiftUI diff state, the host NSView)
        // keeps the SurfaceController alive, so the surface, its pty,
        // and its renderer/io threads leak forever. Over a long session
        // of opening/closing tabs these zombies pile up (11 live
        // surfaces for ~6 visible panes) → growing battery/energy cost.
        // `forceFreeSurface()` is idempotent, so the eventual deinit
        // calling it again is a safe no-op.
        for pane in tab.paneTree.root.leaves() { pane.controller?.forceFreeSurface() }
        if !exited { undoClose.keep(.tab(tab, index: idx)) }
        CxServer.layoutChanged()
        Sounds.play(.tabRemove)
        withAnimation(Theme.Spring.crisp) {
            tabs.remove(at: idx)
            if selectedID == tab.id {
                let next = min(idx, tabs.count - 1)
                selectedID = tabs[next].id
            }
        }
        // A closed pane sends no agent event, so presence is recounted here.
        AgentCenter.shared.noteAgentActivity()
    }

    /// Push real visibility into every pane's renderer: a surface
    /// renders only while its tab is selected AND the window is at
    /// least partially on screen. All tabs stay mounted (their shells,
    /// ptys, and OSC callbacks keep running), but a hidden pane with
    /// streaming content — an agent mid-turn, a build, htop — would
    /// otherwise keep libghostty's Metal renderer and the compositor's
    /// glass re-blur busy at up to 60fps for pixels nobody can see.
    /// Driven by selectedID's didSet, WindowController's occlusion
    /// observer, and surface creation.
    /// Supersedes any pending deferred occlusion pause: a later sync
    /// (re-show, tab switch) bumps this so an earlier scheduled pause
    /// becomes a no-op without tracking DispatchWorkItems.
    private var occlusionGeneration = 0

    func syncSurfaceOcclusion() {
        let windowVisible = ownWindow?.occlusionState.contains(.visible) ?? true
        occlusionGeneration &+= 1
        if windowVisible {
            applySurfaceVisibility(windowVisible: true)
            return
        }
        // occlusionState briefly drops `.visible` for transient system
        // overlays — notably the green traffic-light tiling menu's
        // full-window preview. Pausing the renderer there blanks the
        // active terminal (translucent panes show the desktop through the
        // glass). Defer the pause and re-check: only a window that's still
        // hidden after a short settle is genuinely occluded (covered,
        // minimized, off-space) and worth pausing for battery.
        clog("conterm: window occluded — pause deferred 0.35s")
        let gen = occlusionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.occlusionGeneration == gen else { return }
                let stillHidden = !(self.ownWindow?
                    .occlusionState.contains(.visible) ?? true)
                clog("conterm: occlusion re-check stillHidden=\(stillHidden)")
                self.applySurfaceVisibility(windowVisible: !stillHidden)
            }
        }
    }

    private func applySurfaceVisibility(windowVisible: Bool) {
        logVisibilityInputs(windowVisible: windowVisible)
        for tab in tabs {
            let visible = windowVisible && tab.id == selectedID
            let zoomed = tab.paneTree.zoomed
            for pane in tab.paneTree.root.leaves() {
                pane.controller?.setVisible(visible && (zoomed == nil || zoomed == pane.id))
            }
        }
    }

    /// Record what this sync is about to decide from, but only when it
    /// changes at least one pane. Every pause of a visible pane has a
    /// reason among these inputs; the log line pairs with the
    /// `surface PAUSED` line each controller writes.
    private func logVisibilityInputs(windowVisible: Bool) {
        guard DiagnosticLog.isEnabled else { return }
        let changes = tabs.contains { tab in
            let visible = windowVisible && tab.id == selectedID
            return tab.paneTree.root.leaves().contains { pane in
                guard let ctrl = pane.controller else { return false }
                let zoomed = tab.paneTree.zoomed
                return (visible && (zoomed == nil || zoomed == pane.id)) != ctrl.isVisible
            }
        }
        guard changes else { return }
        clog("conterm: visibility sync window=\(windowVisible) "
             + "selected=\(selectedID.map { String($0.uuidString.prefix(8)) } ?? "none") "
             + "asleep=\(PowerState.shared.isAsleep)")
    }

    /// Force a fresh frame for every on-screen surface. Used on wake:
    /// the renderer was paused across sleep, so its last presented frame
    /// is stale until cell content next changes.
    func forceRedrawVisibleSurfaces() {
        guard ownWindow?.occlusionState.contains(.visible) ?? true else { return }
        for tab in tabs {
            // The selected tab, plus any pane mounted away in a dock or a
            // floating window — a terminal docked from another tab is on
            // screen too, and leaving it out of the post-wake redraw left it
            // holding a frame from before the machine slept.
            let onScreen = tab.id == selectedID
            for pane in tab.paneTree.root.leaves()
            where onScreen {
                pane.controller?.draw()
            }
        }
    }

    func select(_ id: UUID) {
        let changed = id != selectedID
        withAnimation(Theme.Spring.snappy) {
            selectedID = id
        }
        focusActiveSurface()
        if changed { Sounds.play(.tabSwitch) }
    }

    /// Jump to a tab by its 1-based index. No-op when out of range. Hooked
    /// up to ⌘1..⌘9 in the AppDelegate event monitor.
    func selectTab(index: Int) {
        guard index >= 1, index <= tabs.count else { return }
        select(tabs[index - 1].id)
    }

    /// Focus a pane in the current tab by its 1-based depth-first index.
    /// Hooked up to ⌥1..⌥9 in the AppDelegate event monitor; the same
    /// index is shown in each pane's title-bar keybind chip.
    func selectPaneByIndex(_ n: Int) {
        guard let tab = selectedTab else { return }
        let leaves = tab.paneTree.root.leaves()
        guard n >= 1, n <= leaves.count else { return }
        tab.paneTree.focus(leaves[n - 1])
        focusActiveSurface()
    }

    func togglePalette() {
        if paletteOpen {
            withAnimation(Theme.Spring.bouncy) { paletteOpen = false }
        } else {
            presentPalette(in: .commands)
        }
    }

    /// Opens the palette already showing `mode`. The mode is set before the
    /// palette mounts: a mode switch during the open transition keeps the
    /// outgoing mode's search field alive beside the new one, and the field
    /// that claims the keyboard last can be the one being removed.
    private func presentPalette(in mode: PaletteMode) {
        paletteMode = mode
        paletteFocusedIndex = 0
        // Disarm hover so a stationary cursor over a palette row can't
        // steal focus from keyboard navigation. The hover flag re-arms on
        // the first real mouse movement (see AppDelegate.mouseMovedMonitor).
        NSCursor.setHiddenUntilMouseMoves(true)
        paletteHoverArmed = false
        NSApp.keyWindow?.acceptsMouseMovedEvents = true
        withAnimation(Theme.Spring.bouncy) { paletteOpen = true }
    }

    /// Open the palette straight into one of its lists, as the matching
    /// palette command does from the root.
    func openPalette(mode: PaletteMode) {
        if paletteOpen {
            withAnimation(Theme.Spring.soft) { paletteMode = mode }
            paletteFocusedIndex = 0
        } else {
            presentPalette(in: mode)
        }
    }

    /// A list's own shortcut: opens the palette on it, or closes the
    /// palette when that list is already showing.
    func togglePalette(mode: PaletteMode) {
        if paletteOpen && paletteMode == mode { togglePalette() }
        else { openPalette(mode: mode) }
    }

    enum OpenTarget { case finder, cursor, vscode }

    /// Open the active pane's directory in Finder or an editor. Beeps when
    /// the pane has no directory on this machine.
    func openCurrentDir(in target: OpenTarget) {
        guard let pane = selectedTab?.paneTree.activePane, host(of: pane) == nil, let cwd = pane.cwd, !cwd.isEmpty else {
            Sounds.play(.error)
            return
        }
        switch target {
        case .finder:
            NSWorkspace.shared.open(URL(fileURLWithPath: cwd))
        case .cursor:
            // The `cursor` CLI on PATH when it's installed, else the app.
            let task = Process()
            task.launchPath = "/usr/bin/env"
            task.arguments = ["sh", "-c",
                "cursor \(shellQuote(cwd)) 2>/dev/null || open -a Cursor \(shellQuote(cwd))"]
            try? task.run()
        case .vscode:
            let task = Process()
            task.launchPath = "/usr/bin/env"
            task.arguments = ["sh", "-c",
                "code \(shellQuote(cwd)) 2>/dev/null || open -a 'Visual Studio Code' \(shellQuote(cwd))"]
            try? task.run()
        }
    }

    func renameTab(_ tab: Tab, to name: String) {
        tab.title = name
        tab.customTitle = true
        CxServer.layoutChanged()
    }

    /// Tab being renamed via the focused glass overlay (nil = closed).
    /// Rename moved out of an inline tab-bar TextField — that couldn't
    /// hold first responder against the terminal NSView + context-menu
    /// focus restoration. The overlay reuses the proven search/palette
    /// focus path instead.
    @Published var renameTarget: Tab?

    /// Tab-group rename overlay target. Same overlay pattern as tab
    /// rename, just for groups (the model lives in TabGroupStore).
    @Published var renameGroupID: UUID?

    func beginRenameGroup(_ groupID: UUID) {
        renameGroupID = groupID
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func commitRenameGroup(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let gid = renameGroupID, !trimmed.isEmpty {
            TabGroupStore.shared.rename(gid, to: trimmed)
        }
        withAnimation(Theme.Spring.snappy) { renameGroupID = nil }
        focusActiveSurface()
    }

    func cancelRenameGroup() {
        withAnimation(Theme.Spring.snappy) { renameGroupID = nil }
        focusActiveSurface()
    }

    struct SessionRename: Equatable, Identifiable {
        let id: String
        let label: String?
        /// What it is called without a label.
        let title: String
    }

    /// Session rename overlay target: this window's, or a detached one.
    @Published var renameSession: SessionRename?

    func beginRenameSession(_ target: SessionRename? = nil) {
        renameSession = target ?? SessionRename(id: sessionID.uuidString, label: sessionLabel,
                                                title: selectedTab?.title ?? "Session")
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func commitRenameSession(_ name: String) {
        if let target = renameSession {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            (NSApp.delegate as? AppDelegate)?.labelSession(target.id, trimmed.isEmpty ? nil : trimmed)
        }
        cancelRenameSession()
    }

    func cancelRenameSession() {
        withAnimation(Theme.Spring.snappy) { renameSession = nil }
        focusActiveSurface()
    }

    func beginRename(_ tab: Tab) {
        renameTarget = tab
        // Drop the terminal's first responder so the overlay's
        // TextField can take keyboard focus — same step ⌘K / ⌘F do.
        // tryClaimFocus is guarded against re-stealing it while the
        // rename overlay is open.
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func commitRename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let t = renameTarget, !trimmed.isEmpty {
            renameTab(t, to: trimmed)
        }
        withAnimation(Theme.Spring.snappy) { renameTarget = nil }
        focusActiveSurface()
    }

    func cancelRename() {
        withAnimation(Theme.Spring.snappy) { renameTarget = nil }
        focusActiveSurface()
    }

    /// Puts a tab where another one is, the rest making room.
    func moveTab(_ id: UUID, to target: UUID) {
        guard let from = tabs.firstIndex(where: { $0.id == id }),
              let to = tabs.firstIndex(where: { $0.id == target }), from != to else { return }
        tabs.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        Sounds.play(.toggle)
        CxServer.layoutChanged()
    }

    /// Split the active pane in the selected tab.
    func splitSelected(direction axis: SplitAxis) {
        guard let tab = selectedTab else { return }
        settleSplit(tab, tab.paneTree.split(axis: axis))
    }
    /// The same with a shell on another machine, or on this one for nil.
    func splitSelected(direction axis: SplitAxis, on machine: String?) {
        guard let tab = selectedTab, machine != nil || host == nil else { return Sounds.play(.error) }
        settleSplit(tab, tab.paneTree.split(axis: axis, on: machine == host ? nil : machine))
        CxServer.layoutChanged()
    }
    private func settleSplit(_ tab: Tab, _ done: Bool) {
        if done { Sounds.play(.paneAdd) }
        focusActiveSurface()
        refreshAfterRelayout(tab)
    }

    /// Lets a pane fill its tab, or puts it back; nil toggles. False when
    /// there is nothing to do: no such pane, alone in its tab, or already so.
    @discardableResult
    func setZoom(pane id: UUID, on: Bool? = nil) -> Bool {
        guard let tab = tabs.first(where: { $0.paneTree.root.findLeaf(of: id) != nil }),
              tab.paneTree.setZoom(id, on: on) else { return false }
        Sounds.play(.zoom)
        if tab.id == selectedID { focusActiveSurface() }
        return true
    }

    func focusPane(_ d: PaneTree.Direction) {
        guard let tree = selectedTab?.paneTree, let next = tree.neighbour(of: tree.activePaneID, d) else { return }
        jumpToPane(next)
    }
    func resizePane(_ d: PaneTree.Direction) {
        guard let tree = selectedTab?.paneTree, tree.resize(tree.activePaneID, d) else { return Sounds.play(.error) }
        CxServer.layoutChanged()
        Sounds.play(.move)
    }

    /// What `cx` asks of the panes on show, by name: `zoom`, `unzoom`,
    /// `resize left 10`, `swap <pane>`.
    func arrange(_ id: UUID, _ words: [String]) {
        guard let tree = tabs.first(where: { $0.paneTree.root.findLeaf(of: id) != nil })?.paneTree else { return }
        switch words.first {
        case "zoom": setZoom(pane: id, on: true)
        case "unzoom": setZoom(pane: id, on: false)
        case "resize":
            guard words.count > 2, let d = PaneTree.Direction(rawValue: words[1]), let n = Double(words[2]) else { return }
            tree.resize(id, d, by: n / 100)
        case "move": movePane(id, beside: words.count > 1 ? UUID(uuidString: words[1]) : nil, down: words.contains("down"))
        case "swap": if words.count > 1, let other = UUID(uuidString: words[1]) { tree.swap(id, other) }
        default: break
        }
        CxServer.layoutChanged()
    }

    /// Takes a pane out of its tab and puts it beside another, or in a tab of
    /// its own. The shell stays on the server; a new surface attaches to it.
    func movePane(_ id: UUID, beside other: UUID?, down: Bool = false) {
        guard id != other, let pane = pane(id: id),
              let tab = tabs.first(where: { $0.paneTree.root.findLeaf(of: id) != nil }) else { return }
        let alone = tab.paneTree.root.leaves().count == 1
        if let other { guard self.pane(id: other) != nil else { return } } else if alone { return }
        let to = Cx.Placement(pane: id.uuidString, beside: other?.uuidString, axis: down ? .vertical : .horizontal, cwd: pane.cwd,
                              type: pane.type, host: pane.host)
        // The other pane is in another tab then, so this isn't the last one.
        if alone { closeTab(tab, exited: true) } else { _ = tab.paneTree.closePane(id: id) }
        adopt(to)
    }

    @discardableResult
    func toggleZoom() -> Bool {
        guard let tree = selectedTab?.paneTree else { return false }
        return setZoom(pane: tree.activePaneID)
    }

    /// Shows a pane the server started for `cx`: a split beside its
    /// neighbour, or a tab. Neither selection nor focus moves, since the user
    /// may be typing.
    func adopt(_ p: Cx.Placement) {
        guard let id = UUID(uuidString: p.pane),
              !tabs.contains(where: { $0.paneTree.root.findLeaf(of: id) != nil }) else { return }
        let pane = Pane(id: id, type: p.type, host: p.host)
        pane.startingDir = p.cwd
        pane.cwd = p.cwd
        if let beside = p.beside.flatMap(UUID.init(uuidString:)),
           let tab = tabs.first(where: { $0.paneTree.root.findLeaf(of: beside) != nil }) {
            tab.paneTree.insert(pane, beside: beside, axis: p.axis == .vertical ? .vertical : .horizontal)
            Sounds.play(.paneAdd)
            refreshAfterRelayout(tab)
        } else {
            let inUse = Set(tabs.map(\.indexLabel))
            let n = (1...).first { !inUse.contains("Terminal \($0)") }!
            let tab = Tab(indexLabel: "Terminal \(n)", customTitle: nil)
            pane.surfaceContext = .tab
            let tree = PaneTree()
            tree.root = PaneNode(kind: .leaf(pane))
            tree.activePaneID = id
            tab.paneTree = tree
            withAnimation(Theme.Spring.crisp) { tabs.append(tab) }
            Sounds.play(.tabAdd)
        }
        if awaited == id { awaited = nil; goTo(id) }
        CxServer.layoutChanged()
    }

    private func refreshAfterRelayout(_ tab: Tab) {
        // After SwiftUI commits the tree restructure (one async hop)
        // and AppKit finishes the reparent layout pass (second hop),
        // refresh every surface in the tab. The old pane's
        // CAMetalLayer can read as blank post-reparent if libghostty's
        // renderer doesn't know to redraw — `refresh()` marks the
        // surface dirty so the renderer thread paints on next tick.
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                for p in tab.paneTree.root.leaves() {
                    p.controller?.refresh()
                }
            }
        }
    }

    /// ⌘W semantic: close just the active pane if the tab is split;
    /// otherwise close the whole tab.
    func closeActivePaneOrTab() {
        guard let tab = selectedTab else { return }
        closePane(tab: tab, paneID: tab.paneTree.activePaneID)
    }

    /// Close a specific pane (by id) in a specific tab. Used by ⌘W and
    /// by libghostty's close_surface_cb (shell exits via `exit`).
    /// Cascades to closing the tab if no panes remain; cascades to
    /// terminating the app if no tabs remain.
    func closePane(tab: Tab, paneID: UUID, exited: Bool = false) {
        let place = tab.paneTree.place(of: paneID)
        let pane = tab.paneTree.root.leaves().first { $0.id == paneID }
        let stillAlive = tab.paneTree.closePane(id: paneID)
        if stillAlive {
            Sounds.play(.paneRemove)
            if !exited, let pane, let place { undoClose.keep(.pane(pane, place)) }
            CxServer.layoutChanged()
            // The tab's dot and app-wide presence drop the closed pane's agent.
            tab.recomputeAgentPhase()
        } else {
            closeTab(tab, exited: exited)
        }
        focusActiveSurface()
    }

    /// Puts back the tab or pane closed last, its shell still running. False
    /// when there is none left to put back.
    @discardableResult
    func reopenClosed() -> Bool {
        guard let closed = undoClose.takeLast() else { return false }
        for pane in closed.panes {
            // Its old terminal is freed. A new one attaches to the same shell.
            pane.controller = nil
            if host(of: pane) != nil || !pane.cwdIsRemote { pane.startingDir = pane.cwd }
        }
        switch closed.what {
        case .tab(let old, let index):
            // A new tab around the same panes: the view of the old one may
            // still be on its way out.
            show(Tab(reopening: old), at: index)
        case .pane(let pane, let place):
            let tab = tabs.first { $0.paneTree.putBack(pane, at: place) }
                ?? tabs.first { tab in
                    place.sibling.leaves().contains { tab.paneTree.insert(pane, beside: $0.id, axis: place.axis) }
                }
            if let tab {
                tab.paneTree.activePaneID = pane.id
                tab.recomputeAgentPhase()
                select(tab.id)
                refreshAfterRelayout(tab)
            } else {
                let tab = Tab(indexLabel: "Terminal \(tabs.count + 1)", customTitle: nil)
                tab.paneTree = PaneTree(root: PaneNode(kind: .leaf(pane)), active: pane.id)
                show(tab, at: tabs.count)
            }
        }
        CxServer.layoutChanged()
        Sounds.play(.tabAdd)
        focusActiveSurface()
        AgentCenter.shared.noteAgentActivity()
        return true
    }

    private func show(_ tab: Tab, at index: Int) {
        withAnimation(Theme.Spring.crisp) {
            tabs.insert(tab, at: min(index, tabs.count))
            selectedID = tab.id
        }
    }

    /// Walks down to the active tab → active pane → SurfaceView and
    /// pulls AppKit's first-responder there. After a split, the new
    /// pane's SurfaceView may not be mounted in the window yet by the
    /// time we first run, so we retry frequently for the first 300ms,
    /// then sparser checks at
    /// 500ms / 800ms / 1200ms to re-claim focus if something steals
    /// it (e.g. a stray becomeFirstResponder during the rebuild).
    /// Without these guards, typing immediately after ⌘D sometimes
    /// produces the macOS no-first-responder "blip" sound.
    func focusActiveSurface() {
        // Capture the current activePaneID so we can verify it
        // hasn't changed by the time a delayed verification fires
        // (otherwise we'd fight focus changes from selectTab,
        // tap-on-pane, etc.).
        guard let tab = selectedTab else { return }
        let targetPaneID = tab.paneTree.activePaneID
        // Tight burst for the first ~300ms covering SwiftUI rebuild,
        // then sparser verifications to catch stolen focus.
        let checkpoints: [TimeInterval] = [
            0, 0.03, 0.06, 0.10, 0.15, 0.22, 0.30,
            0.50, 0.80, 1.20,
        ]
        for delay in checkpoints {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.tryClaimFocus(targetPaneID: targetPaneID)
            }
        }
    }

    private func tryClaimFocus(targetPaneID: UUID) {
        // Bail if any modal-ish overlay is currently open. Without this
        // check, a focus retry scheduled by the *previous* close (e.g.
        // closing search) can fire after the user has *re-opened* the
        // overlay, pulling focus back to the surface and making typing
        // land in the terminal instead of the overlay's TextField.
        // Bail while any focused overlay owns the keyboard, otherwise a
        // stray focus retry yanks first responder back to the terminal
        // and typing lands there instead of the overlay's TextField.
        if paletteOpen || searchOpen || setupWizardVisible
           || renameTarget != nil || renameGroupID != nil || renameSession != nil {
            return
        }
        guard let tab = selectedTab,
              // Bail if the active pane changed mid-retry — don't
              // fight against legitimate focus changes.
              tab.paneTree.activePaneID == targetPaneID,
              let pane = tab.paneTree.activePane else { return }
        if let block = pane.blockHost {
            if block.window?.isKeyWindow == true || AppDelegate.inBackground { block.takeFocus() }
            return
        }
        guard let view = pane.controller?.view,
              let window = view.window,
              window.isKeyWindow
        else { return }
        if window.firstResponder === view { return }
        window.makeFirstResponder(view)
    }
}
