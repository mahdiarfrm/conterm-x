import AppKit
import CxCore
import Combine
import Foundation
import SwiftUI

/// App-level observable state. Holds the libghostty `App`, the tab list,
/// the focused tab, and command-palette visibility. Pinned to main.
@MainActor
final class AppState: ObservableObject {
    @Published var tabs: [Tab] = [] { didSet { followTabs() } }
    @Published var selectedID: UUID? {
        didSet {
            if let oldValue, oldValue != selectedID {
                selectedBefore = oldValue
                // The session opens there next time, wherever that is.
                CxServer.layoutChanged()
            }
            News.shared.look()
            syncSurfaceOcclusion()
            // The page of a tab that is out takes no typing, and the terminal
            // it covers must not get it either.
            if let tab = chosenTab, isAway(tab) { releaseTerminal() }
        }
    }
    private(set) var selectedBefore: UUID?
    /// Its window has closed or gone over to another session.
    var isClosed = false

    /// The window this one shows a tab of; it keeps the session's layout. Nil
    /// in a window with a session of its own.
    let home: AppState?
    /// The tabs of this window that are out in windows of their own.
    @Published var away: [UUID: Away] = [:] { didSet { syncSurfaceOcclusion() } }
    /// The tab that has just come back from a window of its own.
    @Published var landed: UUID?

    @Published var paletteOpen: Bool = false {
        didSet {
            palette.isOpen = paletteOpen
            hear(.palette, oldValue, paletteOpen)
        }
    }
    @Published var launchOverlayVisible: Bool = false

    let palette = PaletteList()
    /// Began with this window, rather than being gone back to.
    var isFresh = false
    /// Counts the times this window was sent to another machine.
    var trip = 0

    /// Notification-center glass panel (bell button next to search).
    @Published var tailnetOpen = false { didSet { hear(.tailnet, oldValue, tailnetOpen) } }
    @Published var notificationsOpen: Bool = false { didSet { hear(.notifications, oldValue, notificationsOpen) } }
    /// The layout button is showing all three.
    let tabOverview = TabOverviewModel()
    let switcher = SwitcherModel()
    let crossing = CrossingModel()
    let signals = SignalModel()
    let searchStops = PanelStops()
    /// Those of the session panel's timeline.
    let moments = PanelStops()

    /// Agent command center (this window): a roster of every running agent
    /// across all windows, with jump + inline control. Toggled by ⌘⇧A or
    /// the toolbar button; presented as a docked right rail.
    @Published var settingsOpen = false
    @Published var agentCenterOpen: Bool = false { didSet { hear(.agentCenter, oldValue, agentCenterOpen) } }

    /// Find bar (per-window). Terminal scope drives libghostty's search
    /// engine — the renderer highlights matches and scrolls to the
    /// selection, and the active pane mirrors count/selected. The
    /// conversation scope searches the pane's agent transcript instead:
    /// a Claude Code fullscreen session lives on the alternate screen,
    /// so its conversation never enters scrollback and the transcript
    /// is the only searchable record of it.
    enum SearchScope: String { case terminal, conversation }
    @Published var searchOpen: Bool = false { didSet { hear(.search, oldValue, searchOpen) } }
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
    /// What the palette opens on, each under ⌘ and its place here: a list of its
    /// own, or without a mode the switcher.
    static let paletteCategories: [(mode: PaletteMode?, title: String, symbol: String)] = [
        (nil, "Sessions", "macwindow"), (.panes, "Panes", "rectangle.split.2x1"),
        (.agents, "Agents", NamedSymbol.agents), (.shellHistory, "Shell History", "clock.arrow.circlepath"), (.sshHosts, "Machines", "desktopcomputer"),
        (.clipboard, "Clipboard", "doc.on.doc"),
    ]

    func pickPaletteCategory(_ i: Int) {
        guard let mode = Self.paletteCategories[i].mode else { return openSessions() }
        withAnimation(Theme.Spring.snappy) { paletteMode = mode }
    }

    enum PaletteMode: Equatable {
        case commands              // default: every command, or what a search finds
        case panes                 // browse all open panes across windows
        case agents                // panes with a live agent, needs-you first
        case shellHistory          // fuzzy-search the user's zsh/bash history
        case sshHosts              // go to another machine, or ssh to one
        case clipboard             // recent copies from panes (session-only)
        case groups                // manage tab groups: rename / recolor / reorder
        case favorites             // saved commands: run one here, or save the query
        case runAll                // type one command into every terminal at a prompt

    }
    @Published var paletteMode: PaletteMode = .commands

    let ghostty: Ghostty.App?
    let prefs: Preferences

    /// Kept with the session by `SessionStore`.
    @Published private(set) var theme: WindowTheme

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
    /// Where the window of a tab stands when it isn't in full screen.
    var restingFrame = NSRect.zero

    /// The quick terminal's: a pane, and none of a window's bars and panels.
    var isQuick = false

    /// What was closed here in the last seconds.
    private(set) lazy var undoClose: UndoClose = home?.undoClose ?? UndoClose(host: host)

    /// Designated init takes injected shared deps so multiple AppState
    /// instances (one per window) all use the same libghostty App,
    /// and Preferences. The first AppState in the process
    /// creates the libghostty App via `Ghostty.App()`; everything else
    /// passes that same reference in.
    init(prefs: Preferences,
         ghostty: Ghostty.App?,
         showLaunchOverlay: Bool,
         restore: SessionStore.Window? = nil,
         showing: (tab: Tab, home: AppState)? = nil) {
        self.home = showing?.home
        self.sessionID = showing?.home.sessionID ?? restore?.sessionID.flatMap(UUID.init(uuidString:)) ?? UUID()
        self.sessionLabel = restore?.label
        self.settledRegroups = restore?.settled ?? []
        self.layoutRevision = restore?.revision ?? 0
        self.host = showing?.home.host ?? restore?.host
        self.prefs = prefs
        self.ghostty = ghostty
        self.theme = WindowTheme(fixed: restore?.themeID, light: restore?.lightThemeID, dark: restore?.darkThemeID,
                                 followsSystem: restore?.themeFollowsSystem == true).withoutMissing(ThemeCatalog.validatedThemeID)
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
        // The theme, the layout and the rest of the session are its home's.
        if let showing {
            tabs = [showing.tab]
            selectedID = showing.tab.id
            // From here on the terminals are this window's to take.
            showing.home.away[showing.tab.id] = Away(state: self)
            return
        }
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
                    for pane in leaves { pane.streams = r.streams?[pane.id.uuidString] ?? [] }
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

    // MARK: - The window's theme

    func change(theme change: (inout WindowTheme) -> Void) {
        change(&theme)
        // None of its own is the shared one, which surfaces are given too.
        ghostty?.applyTheme(prefs.themeFromConfig ? nil : theme.shown, to: liveControllers)
    }

    /// macOS went light or dark.
    func systemAppearanceChanged() {
        if theme.followsSystem { applyWindowTheme() }
    }

    /// Over the shared theme, which a reload has just given every surface. In a
    /// window without one there is nothing to do.
    func applyWindowTheme() {
        guard let id = theme.shown, !prefs.themeFromConfig else { return }
        ghostty?.applyTheme(id, to: liveControllers)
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

    func openAgentCenter() {
        guard !agentCenterOpen else { return }
        withAnimation(Theme.Spring.bouncy) { agentCenterOpen = true }
    }

    weak var notificationStore: NotificationStore?

    /// Files dropped on a pane whose shell is on another machine than they are go
    /// there, and their paths are typed as a drop here types them. False when
    /// both are here.
    func uploadDropped(_ cargo: Cargo, to pane: Pane) -> Bool {
        guard !cargo.paths.isEmpty else { return false }
        let upload = Upload(cargo, pane: pane, notifications: notificationStore)
        if let from = cargo.host {
            // The shell went on from there to a machine that only `scp` knows,
            // and that takes files of this Mac.
            guard pane.remoteHost == nil || pane.remoteHost == host(of: pane).map(CxRemote.display) else { Sounds.play(.error); return true }
            if from == host(of: pane) { _ = pane.content?.take(files: cargo.paths) } else { upload.overConnection(to: host(of: pane)) }
            return true
        }
        // Its own connection does for the machine the pane runs on, but not for
        // one that someone went on to from there.
        if let host = host(of: pane), pane.remoteHost == nil || pane.remoteHost == CxRemote.display(host) { upload.overConnection(to: host) }
        else if let host = pane.remoteHost { upload.overSCP(to: host) }
        else { return false }
        return true
    }

    /// Working-tree review overlay, keyed by repository root. Holds the
    /// root rather than a pane: two agents in one repo share a tree, and
    /// the review outlives the pane that opened it.
    @Published var worktreeReview: String?

    /// The panel about this window's session.
    @Published var sessionPanel: SessionPage?

    func openSessionPanel(_ page: SessionPage) {
        if let home { home.comeForward(); return home.openSessionPanel(page) }
        guard !isQuick, CxServer.toolPath != nil else { return Sounds.play(.error) }
        makeWay(for: .sessionPanel)
        withAnimation(Theme.Spring.snappy) { sessionPanel = page }
        // Or what is typed goes on into the terminal under it.
        ownWindow?.makeFirstResponder(nil)
    }

    func closeSessionPanel() {
        guard sessionPanel != nil else { return }
        withAnimation(Theme.Spring.snappy) { sessionPanel = nil }
        focusActiveSurface()
    }

    func openWorktreeReview(root: String) {
        WorktreeWatch.shared.pin(root: root)
        makeWay(for: .review)
        withAnimation(Theme.Spring.bouncy) { worktreeReview = root }
    }

    /// Open the review for the focused pane's repo. Resolving the root can
    /// need a subprocess, so whether there is one is known only afterwards.
    func openWorktreeReviewForActivePane() {
        guard folderProblem == nil, let cwd = selectedTab?.paneTree.activePane?.cwd else { return Sounds.play(.error) }
        WorktreeWatch.shared.resolveRoot(forCwd: cwd) { [weak self] root in
            guard let self else { return }
            if let root { return openWorktreeReview(root: root) }
            DropAlert(topic: "Review Changes", title: "Nothing to review here",
                      message: "“\(friendlyDirLabel(for: cwd))” isn't in a git repository. Go to a folder that is, and choose Review Changes again.").ask()
        }
    }

    /// Why the active pane's folder can't be opened or read on this Mac. Nil
    /// when it can. A path from another machine may exist here too, and would
    /// then be the wrong folder.
    var folderProblem: String? {
        guard let pane = selectedTab?.paneTree.activePane else { return "No pane is open" }
        return Self.folderProblem(cwd: pane.cwd, isElsewhere: host(of: pane) != nil || pane.remoteHost != nil)
    }
    nonisolated static func folderProblem(cwd: String?, isElsewhere: Bool) -> String? {
        if isElsewhere { return "This pane is on another machine" }
        return cwd?.isEmpty == false ? nil : "This pane has no folder"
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
    let toolBrowser = AgentToolBrowser()

    func openAgentTools(paneID: UUID, runID: String? = nil) {
        makeWay(for: .tools)
        toolBrowser.begin(at: runID)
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

    // MARK: The session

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
    var settledRegroups: [String] = []

    /// The last of the server's changes to the layout that is in this window.
    var layoutRevision: UInt64 = 0
    /// What the server knows this window by, to tell its changes from those of
    /// others that show the same session.
    let windowID = UUID().uuidString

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

    // MARK: In-window alerts

    /// The alert this window is asking; see `DropAlert.ask`.
    @Published var dropAlert: DropAlert? { didSet { hear(nil, oldValue != nil, dropAlert != nil) } }
    private var dropAlertAnswer: ((Int) -> Void)?
    /// Panes that are asked what isn't saved in them, or are saving it.
    var leaving: Set<UUID> = []
    /// The button Space presses, once Tab was used.
    @Published var dropAlertFocus: Int?

    func ask(_ alert: DropAlert, answer: @escaping (Int) -> Void) {
        dropAlertAnswer = answer
        dropAlertFocus = nil
        dropAlert = alert
    }

    /// Its window has gone over to another session, and this fades from sight.
    @Published var isLeaving = false

    /// The picture of a session on another machine still lies over this.
    @Published var isArriving = false

    /// The shells of the tab in front that are on another machine answer, or
    /// one of them can't.
    var hasJoined: Bool {
        (selectedTab?.paneTree.root.leaves() ?? []).allSatisfy {
            host(of: $0) == nil || [.lost, .connected, .quiet].contains($0.link)
        }
    }

    /// Every terminal of the tab in front shows what is on its shell's screen.
    var hasDrawn: Bool {
        guard let tree = selectedTab?.paneTree else { return true }
        return tree.root.leaves().allSatisfy { pane in
            // A block draws itself, and has no surface to look at.
            guard pane.type == nil else { return true }
            // Its cursor is there before anything else. Two frames, and what it was
            // given is there too.
            if CxServer.toolPath != nil { return pane.link == .lost || pane.drawn.map { $0.timeIntervalSinceNow < -0.035 } ?? false }
            return TerminalPicture.surface(of: pane.controller?.view?.layer).map { !TabOverviewModel.isBlank($0) } ?? false
        }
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
    @Published var briefingOpen = false { didSet { hear(.briefing, oldValue, briefingOpen) } }

    /// The panels that take a window for themselves. Two at once would share the
    /// keyboard, and Esc would close whichever comes first.
    enum Panel { case palette, search, notifications, tailnet, transfers, agentCenter, briefing, switcher, overview, sessionPanel, review, tools }

    /// Closes what is open before `panel` opens. The review and an agent's tools
    /// are opened from the agent center and the briefing, and lead back to them.
    func makeWay(for panel: Panel) {
        let isDetail = panel == .review || panel == .tools
        if panel != .palette, paletteOpen { paletteOpen = false }
        if panel != .search, searchOpen { dismissSearchBar() }
        if panel != .notifications, notificationsOpen { notificationsOpen = false }
        if panel != .tailnet, tailnetOpen { tailnetOpen = false }
        if panel != .transfers, Transfers.shared.isOpen(in: self) { Transfers.shared.close() }
        if panel != .switcher, switcher.isOpen { switcher.close() }
        if panel != .overview, tabOverview.isOpen { tabOverview.dismiss(self) }
        if panel != .sessionPanel, sessionPanel != nil { sessionPanel = nil }
        if panel != .review, worktreeReview != nil, panel != .tools { worktreeReview = nil }
        if panel != .tools, agentTools != nil, panel != .review { agentTools = nil }
        if panel != .agentCenter, !isDetail, agentCenterOpen { agentCenterOpen = false }
        if panel != .briefing, !isDetail, briefingOpen { briefingOpen = false }
    }

    /// A panel that opens or goes away.
    private func hear(_ panel: Panel?, _ was: Bool, _ now: Bool) {
        guard was != now else { return }
        Sounds.play(now ? .open : .close)
        if now, let panel { makeWay(for: panel) }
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

    /// The tab in front, with its terminals. None while a tab is chosen that is
    /// out in a window of its own: what acts on a terminal acts on one in sight.
    var selectedTab: Tab? { chosenTab.flatMap { isAway($0) ? nil : $0 } }

    /// The tab chosen in the bar, wherever its terminals are.
    var chosenTab: Tab? { tabs.first { $0.id == selectedID } }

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
    var occlusionGeneration = 0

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
        palette.focused = 0
        // Disarm hover so a stationary cursor over a palette row can't
        // steal focus from keyboard navigation. The hover flag re-arms on
        // the first real mouse movement (see PointerRouter).
        NSCursor.setHiddenUntilMouseMoves(true)
        palette.hoverArmed = false
        NSApp.keyWindow?.acceptsMouseMovedEvents = true
        withAnimation(Theme.Spring.bouncy) { paletteOpen = true }
    }

    /// Open the palette straight into one of its lists, as the matching
    /// palette command does from the root.
    func openPalette(mode: PaletteMode) {
        if paletteOpen {
            withAnimation(Theme.Spring.soft) { paletteMode = mode }
            palette.focused = 0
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
        guard folderProblem == nil, let cwd = selectedTab?.paneTree.activePane?.cwd else {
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

    /// Tab being renamed via the focused glass overlay (nil = closed).
    /// Rename moved out of an inline tab-bar TextField — that couldn't
    /// hold first responder against the terminal NSView + context-menu
    /// focus restoration. The overlay reuses the proven search/palette
    /// focus path instead.
    @Published var renameTarget: Tab?

    /// Tab-group rename overlay target. Same overlay pattern as tab
    /// rename, just for groups (the model lives in TabGroupStore).
    @Published var renameGroupID: UUID?

    struct SessionRename: Equatable, Identifiable {
        let id: String
        let label: String?
        /// What it is called without a label.
        let title: String
    }

    /// Session rename overlay target: this window's, or a detached one.
    @Published var renameSession: SessionRename?

}
