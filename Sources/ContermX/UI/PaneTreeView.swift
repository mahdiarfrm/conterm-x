import CxCore
import AppKit
import Combine
import SwiftUI

/// Build (or reuse) the libghostty surface for a pane and wire its callbacks.
/// The surface is welded to its SurfaceView for life; callers keep the returned
/// controller on `pane.controller` and frame its `hostView`.
extension Pane {
    /// Where what runs in it is, before that has said anything itself.
    func note(machine: String?) {
        guard let machine else { return }
        remoteHost = CxRemote.display(machine)
        windowHost = host == nil ? CxRemote.display(machine) : nil
        remoteDial = SSHDial(machine: machine)
        // Until it reports one, a new pane has this Mac's home folder.
        cwd = startingDir
        cwdIsRemote = cwd != nil
    }
}

@MainActor
func makePaneSurface(pane: Pane,
                     app: Ghostty.App,
                     state: AppState,
                     notifications: NotificationStore,
                     prefs: Preferences,
                     fontSize: Double = 0) -> Ghostty.SurfaceController {
    if let existing = pane.controller { return existing }

    let view = Ghostty.SurfaceView(frame: .zero)
    let host = Ghostty.SurfaceHostView(surfaceView: view)
    let controller = Ghostty.SurfaceController(app: app)
    controller.view = view
    controller.hostView = host
    view.controller = controller
    controller.startingDir = pane.startingDir
    controller.surfaceContext = pane.surfaceContext
    controller.paneID = pane.id
    controller.fontSize = fontSize
    pane.content = controller
    let machine = state.host(of: pane)
    if let host = machine { controller.host = host }
    pane.note(machine: machine)
    pane.joined = Date()
    CxServer.layoutChanged()

    let owningTab = state.tabs.first { tab in
        tab.paneTree.root.leaves().contains { $0.id == pane.id }
    }

    // Capture restore intent before starting, then clear it so a later
    // re-mount of this pane never replays it.
    // A shell the server still holds needs no restoring: attaching brings
    // back the screen and whatever is running in it. Another machine's server
    // sees to its own.
    let restoring = pane.pendingAgentResume != nil || pane.pendingScrollback != nil
    let live = machine != nil || restoring && CxServer.isLive(pane.id)
    let resumeSession = live ? nil : pane.pendingAgentResume
    let scrollback = live ? nil : pane.pendingScrollback
    pane.pendingAgentResume = nil
    pane.pendingScrollback = nil
    let handoff = RestoreHandoff.make(resumeSession: resumeSession,
                                      scrollback: scrollback, cwd: pane.cwd)
    controller.restoreEnvironment = handoff?.environment
    let pendingRestore = handoff.map { PendingRestore(handoff: $0, controller: controller) }

    let isLocal = machine == nil
    controller.onPwdChange = { [weak pane, weak owningTab] newPwd in
        DispatchQueue.main.async {
            let decoded = decodePwd(newPwd)
            if isPlausibleAbsolutePath(decoded.path) {
                pane?.cwd = decoded.path
                // A prompt means that the agent has ended, unless it is from what
                // its server shows a terminal that has just come.
                if let p = pane, p.agent.phase != .idle, p.drawn != nil || CxServer.toolPath == nil {
                    p.agent = .idle
                    owningTab?.recomputeAgentPhase()
                }
            }
            if let host = decoded.host?.lowercased() {
                if isLocal, localHostnames.contains(host) {
                    if pane?.remoteHost != nil { pane?.remoteHost = nil }
                    pane?.remoteDial = nil
                    pane?.cwdIsRemote = false
                } else {
                    // The first prompt after joining is the machine's own; one
                    // behind an `ssh` that ran there has set a title before.
                    if let pane, pane.windowHost != nil, pane.ownHostname == nil, pane.remoteHost == pane.windowHost {
                        pane.ownHostname = host
                    }
                    let name = host == pane?.ownHostname ? pane?.windowHost : host
                    if isLocal { pane?.hear(farName: host); pane?.far.reports = true }
                    if pane?.remoteHost != name { pane?.remoteHost = name }
                    if let machine, host == pane?.ownHostname { pane?.remoteDial = SSHDial(machine: machine) }
                    // This path *is* the far end reporting where it is.
                    pane?.cwdIsRemote = true
                }
            }
            if let tab = owningTab {
                tab.pwdLabel = decodePwdForTitle(newPwd)
                tab.refreshTitleFromMetadata()
            }
            // The integration reports the directory at every prompt, so the
            // first one is the shell saying it has finished its rc and is
            // reading. That is the moment a restore line can be typed.
            pendingRestore?.fire()
        }
    }
    controller.onTitleChange = { [weak pane, weak owningTab] newTitle in
        DispatchQueue.main.async {
            if newTitle.contains("\u{FFFD}") { return }
            if let link = Cx.Link(rawValue: newTitle) {
                // Of a `cx` that was typed, when the pane's shell is here.
                guard let machine else { return }
                if pane?.link != link { pane?.link = link }
                if link == .connected { RemoteHosts.shared.isThere(machine) }
                return
            }
            if newTitle.hasPrefix(Cx.because) {
                if machine != nil, let pane { CutOffPanes.shared.explain(pane.id, String(newTitle.dropFirst(Cx.because.count))) }
                return
            }
            if newTitle == Cx.drawn { pane?.drawn = Date(); return }
            if let dial = extractSshDial(from: newTitle) {
                pane?.dials(dial)
                if pane?.remoteHost != dial.host { pane?.remoteHost = dial.host }
                // Learned from the title, so `cwd` is still whatever the local
                // shell last reported.
                pane?.cwdIsRemote = false
            } else if isLocal, let far = farPrompt(newTitle) {
                pane?.hear(farPrompt: far.host, far.folder)
            } else if let candidate = extractCwdFromTitle(newTitle) {
                if isLocal, isLocalPromptTitle(newTitle), pane?.remoteHost != nil {
                    pane?.remoteHost = nil
                    pane?.remoteDial = nil
                }
                if isPlausibleAbsolutePath(candidate), pane?.cwd != candidate {
                    pane?.cwd = candidate
                }
            } else if let pane, pane.programTitle != newTitle {
                pane.programTitle = newTitle
            }
            if let pane, pane.agent.phase != .idle, case .some(let topic) = AgentTopic.inTitle(newTitle, of: pane.agent.tool),
               pane.agentTopic != topic {
                pane.agentTopic = topic
            }
            guard let tab = owningTab else { return }
            tab.shellTitle = newTitle
            tab.refreshTitleFromMetadata()
        }
    }
    controller.onActivate = { [weak pane, weak owningTab] in
        DispatchQueue.main.async {
            guard let pane, let tab = owningTab else { return }
            tab.paneTree.focus(pane)
        }
    }
    controller.onClose = { [weak pane, weak owningTab, weak state] in
        DispatchQueue.main.async {
            guard let pane, let tab = owningTab, let state else { return }
            state.closePane(tab: tab, paneID: pane.id, exited: true)
        }
    }
    controller.onPath = { [weak pane, weak owningTab, weak state] path, machine in
        guard let pane, let tab = owningTab, let state else { return }
        tab.paneTree.focus(pane)
        state.shower(of: tab).open(path: path, on: machine, from: pane)
    }
    controller.onPage = { [weak pane, weak owningTab, weak state] url in
        guard let pane, let tab = owningTab, let state else { return }
        tab.paneTree.focus(pane)
        state.shower(of: tab).open(page: url, from: pane)
    }
    controller.onSplit = { [weak pane, weak owningTab, weak state] axis in
        DispatchQueue.main.async {
            guard let pane, let tab = owningTab, let state else { return }
            tab.paneTree.focus(pane)
            let shower = state.shower(of: tab)
            shower.select(tab.id)
            shower.splitSelected(direction: axis)
        }
    }
    controller.onAgentProgress = { [weak pane] s, percent in
        DispatchQueue.main.async {
            guard let pane else { return }
            if pane.agent.phase == .idle, pane.work != nil {
                // Any of the others takes it back.
                let progress = s == 1 && percent >= 0 ? min(100, percent) : nil
                if pane.work?.progress != progress { pane.work?.progress = progress }
            }
            guard pane.agent.phase == .working else { return }
            if s == 1, percent >= 0 {
                let bucket = min(100, (percent / 5) * 5)
                guard pane.agent.progress != bucket else { return }
                var st = pane.agent; st.progress = bucket; pane.agent = st
            }
        }
    }
    // The server sees whether Esc stopped it or only closed a list.
    controller.onInterrupt = { [weak pane, weak state] in
        DispatchQueue.main.async {
            guard CxServer.toolPath == nil, let pane, pane.agent.phase == .working else { return }
            state?.agent(in: pane, pane.agent.tool, .ready, stopped: true)
        }
    }
    // The terminal passes on one report a second for the whole app, and what
    // hooks say isn't all there is to know. So the phase is the server's word, and
    // only an app without one goes by this. It tells of tools as well, but an
    // older one doesn't; hearing of a call twice does no harm.
    controller.onAgentNotify = { [weak pane, weak state] title, body in
        DispatchQueue.main.async {
            guard let pane else { return }
            let msg = body.isEmpty ? title : body
            guard let r = msg.range(of: "conterm-agent:") else { return }
            let parts = msg[r.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: ":", maxSplits: 2).map(String.init)
            guard let toolRaw = parts.first else { return }
            let tool = AgentTool(rawValue: toolRaw) ?? .generic
            let stateStr = parts.count > 1 ? parts[1] : ""
            // A tool call, not a phase: `tool:start:…` / `tool:end:…` (see
            // AgentToolEvent). Only a live session's calls count — a pill that
            // isn't showing has no bubbles to hang. A call starting is also
            // the agent working: after a permission prompt the pill reads
            // "needs you" until this says otherwise.
            if stateStr == "tool" {
                guard pane.agent.phase != .idle, parts.count > 2,
                      let event = AgentToolEvent.parse(parts[2]) else { return }
                if case .start = event, CxServer.toolPath == nil, pane.agent.phase != .working {
                    state?.agent(in: pane, tool, .working)
                }
                pane.applyToolEvent(event)
                AgentCenter.shared.scheduleToolEnrichment()
                return
            }
            if parts.count > 2 { pane.takeConversation(parts[2], of: toolRaw, isFar: !isLocal) }
            let phase: AgentStatus.Phase
            switch stateStr {
            case "start", "idle", "stop": phase = .ready
            case "prompt", "working", "waiting": phase = .working
            case "attention", "notify", "ask": phase = .attention
            case "end", "exit":           phase = .idle
            default:                      return
            }
            if CxServer.toolPath == nil { state?.agent(in: pane, tool, phase) }
        }
    }
    // Search callbacks run on the main actor already (SurfaceRegistry
    // hops before handle(decoded:)); no extra dispatch needed.
    controller.onSearchTotal = { [weak pane] total in
        if pane?.searchTotal != total { pane?.searchTotal = total }
    }
    controller.onSearchSelected = { [weak pane] selected in
        if pane?.searchSelected != selected { pane?.searchSelected = selected }
    }
    controller.onStartSearch = { [weak state, weak owningTab] needle in
        if let owningTab { state?.shower(of: owningTab).openSearch(prefill: needle) }
    }
    controller.onEndSearch = { [weak state, weak owningTab] in
        if let owningTab { state?.shower(of: owningTab).searchEndedByCore() }
    }
    controller.onScrollbar = { [weak pane] total, _, len in
        let flat = total == len
        if pane?.noScrollback != flat { pane?.noScrollback = flat }
    }
    controller.onClip = { [weak pane] pasted, text in
        pane?.clip = Pane.Clip(pasted: pasted, text: text)
    }
    controller.onFileDrop = { [weak pane, weak state] cargo in
        guard let pane, let state else { return false }
        return state.uploadDropped(cargo, to: pane)
    }
    controller.onCommandFinished = { [weak pane, weak owningTab, weak state] exitCode, durationNs in
        DispatchQueue.main.async {
            guard let pane else { return }
            if pane.agent.phase != .idle {
                pane.agent = .idle
                owningTab?.recomputeAgentPhase()
            }
            let result = Pane.CommandResult(exitCode: exitCode, durationNs: durationNs, at: Date())
            pane.lastCommand = result
            state?.commandEnded(in: pane, result)
        }
    }

    _ = controller.start(view: view)
    // A fresh surface starts from the app-level (global) config. If
    // this window carries its own theme, layer it on now — splits
    // and new tabs in a themed window open themed, not global.
    if owningTab != nil,
       let themeID = state.theme.shown,
       !state.prefs.themeFromConfig {
        app.applyTheme(themeID, to: [controller])
    }
    pane.startingDir = nil
    (owningTab.map(state.shower) ?? state).syncSurfaceOcclusion()

    // Session restore. The shell takes the handoff itself when Conterm X's zsh
    // integration runs (see `RestoreHandoff`); otherwise the line is typed
    // once the shell is up. The prompt report above is the real trigger for
    // that. This is the backstop for a shell that never sends one — no
    // integration, or a login shell that fails its rc — and it honours the
    // same preference the palette's run-in-a-new-tab path uses, so a slow
    // machine can be given longer.
    pendingRestore?.armFallback()
    return controller
}

extension AppState {
    /// Tells of a command that took a while, when nobody looked on as it ended.
    /// Without a name the server is asked for it.
    func commandEnded(in pane: Pane, _ result: Pane.CommandResult, name: String? = nil) {
        guard prefs.commandAlerts, result.durationSeconds >= 10 else { return }
        let tab = tabs.first { $0.paneTree.root.findLeaf(of: pane.id) != nil }
        let watching = NSApp.isActive && tab.map { shower(of: $0).selectedID == $0.id } == true && tab?.paneTree.activePaneID == pane.id
        guard !watching else { return }
        func tell(_ name: String?) {
            notificationStore?.post(tool: .generic, briefing: .command, title: "\(name.map { "“\($0)”" } ?? "Command") \(result.failed ? "failed" : "finished")",
                                message: (result.failed ? "exit \(result.exitCode) · " : "") + "after \(formatCommandDuration(result.durationNs))",
                                place: place(of: pane), pane: panePlace(pane), sound: result.failed ? .error : .done)
        }
        if let name { return tell(name) }
        DetachedSessions.command(of: pane.id, on: host(of: pane)) { name in tell(name) }
    }
}

/// What a restored pane does once its shell is up: print the saved
/// scrollback, or resume the Claude session that was running. Handed to the
/// shell as a file named in its environment. Conterm X's zsh integration
/// prints the scrollback before the rc files draw anything and runs the
/// resume at the first prompt, so nothing is typed and nothing lands in the
/// shell's history. A shell without the integration leaves the file in
/// place, and `PendingRestore` types the line instead. Whichever side
/// renames the file first owns it, so the two never both act on it.
///
/// The surface `command` config isn't the mechanism: it replaces the shell
/// (`/bin/sh -c`, wait-after-command forced) rather than run inside it.
@MainActor
struct RestoreHandoff {
    enum Kind { case scrollback, command }
    let kind: Kind
    let path: String

    /// The variable conterm-integration.zsh reads.
    var environment: (String, String) {
        (kind == .scrollback ? "CONTERM_RESTORE_SCROLLBACK" : "CONTERM_RESTORE_COMMAND", path)
    }

    /// Resume the agent if one was running, else replay the saved
    /// scrollback. nil for a plain pane (cwd alone covers it) or when the
    /// file can't be written.
    static func make(resumeSession: String?, scrollback: String?,
                     cwd: String?) -> RestoreHandoff? {
        // The layout may be another machine's, and one that starts with a dash
        // would be an option.
        if let id = resumeSession, UUID(uuidString: id)?.uuidString == id.uppercased() {
            // The session's own directory, from its transcript — not the
            // pane's. Claude runs full-screen and the shell emits no OSC 7
            // while it does, so `cwd` here is wherever you were before it
            // started, and resuming there stops on the trust prompt for a
            // folder you did not mean.
            let dir = ClaudeProjects.directory(forSession: id) ?? cwd ?? InstanceState.userHome
            let line = "cd \(shellQuote(dir)) && claude --resume \(shellQuote(id))"
            return write(line, ext: "cmd").map { RestoreHandoff(kind: .command, path: $0) }
        }
        if let sb = scrollback, !sb.isEmpty {
            // Ends on a newline so the shell's first prompt starts its own line.
            return write(sb + "\n", ext: "txt").map { RestoreHandoff(kind: .scrollback, path: $0) }
        }
        return nil
    }

    /// Take the file for the typed fallback. nil when the shell already
    /// took it.
    func claimLine() -> String? {
        let claimed = path + ".typed"
        guard rename(path, claimed) == 0 else { return nil }
        switch kind {
        case .scrollback:
            return "cat \(shellQuote(claimed)) && rm -f \(shellQuote(claimed))"
        case .command:
            defer { try? FileManager.default.removeItem(atPath: claimed) }
            return (try? String(contentsOfFile: claimed, encoding: .utf8))
                .flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    private static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("conterm/restore", isDirectory: true)
    }

    private static func write(_ text: String, ext: String) -> String? {
        let dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url.path
        } catch {
            return nil
        }
    }

    /// Drop handoffs no shell took: a pane closed before its shell
    /// started leaves its file behind.
    static func removeStale(olderThan age: TimeInterval = 24 * 3600) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names {
            let path = directory.appendingPathComponent(name).path
            if let modified = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
               modified < cutoff {
                try? fm.removeItem(atPath: path)
            }
        }
    }
}

/// A restore handoff waiting for the shell, for the case the shell doesn't
/// take it itself (see `RestoreHandoff`): its line is typed instead.
///
/// A fixed delay would be a guess about how long an rc file takes, and
/// after a restart it is the wrong guess — cold caches, a prompt framework
/// to load — so the line lands before zsh is reading and the terminal
/// echoes it instead of running it. The shell's first prompt report is the
/// signal to type on; a delay survives only as the backstop for shells
/// that never send one.
///
/// Fires once, whichever trigger gets there first.
@MainActor
final class PendingRestore {
    private var handoff: RestoreHandoff?
    private weak var controller: Ghostty.SurfaceController?
    /// A prompt report can arrive before the shell can act on input — an
    /// instant-prompt framework draws one while its rc is still running.
    private static let floor: TimeInterval = 0.4
    private let armedAt = Date()

    init(handoff: RestoreHandoff, controller: Ghostty.SurfaceController) {
        self.handoff = handoff
        self.controller = controller
    }

    func fire() {
        guard handoff != nil else { return }
        let waited = Date().timeIntervalSince(armedAt)
        guard waited >= Self.floor else {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Self.floor - waited)) {
                [weak self] in self?.fire()
            }
            return
        }
        guard let handoff else { return }
        self.handoff = nil
        guard let line = handoff.claimLine() else { return }
        // Send the whole line in one paste (atomic) then a real Return —
        // char-by-char typeText raced libghostty's input and dropped
        // characters (corrupted the path).
        controller?.sendText(line)
        controller?.sendReturn()
    }

    /// Generous: a shell with the integration takes the handoff itself, and
    /// one without integration usually still reports its prompt, so this
    /// only decides for a shell that does neither. Typed too early, it
    /// would race a shell slowed by many panes starting at once.
    func armFallback() {
        let delay = max(Preferences.resolvedLaunchDelay, 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.fire()
        }
    }
}

/// AppKit owner of a tab's pane tree. Lays out each pane's SurfaceHostView by
/// explicit frame and draws the gaps' grabber itself (no sibling NSViews near the
/// surfaces — see the divider dead-end note). A surviving pane is only
/// reframed across splits/closes, never reparented, so libghostty's IOSurface
/// stays attached: no blank panes, and the frame always tracks the real slot.
///
/// A tab that gets a window of its own takes this view along, whole, from one
/// `PaneTreeSlot` to another. `state` stays the one that keeps the session.
@MainActor
final class PaneTreeView: NSView {
    private let app: Ghostty.App
    /// Its tab can outlive it, waiting to be reopened.
    private weak var state: AppState?
    private let notifications: NotificationStore
    private let prefs: Preferences
    private weak var tree: PaneTree?
    private var cancellable: AnyCancellable?
    private var prefsCancellable: AnyCancellable?
    private var cornerCancellable: AnyCancellable?
    private var editorCancellable: AnyCancellable?

    /// Live pane container per leaf pane id. Reused across relayouts.
    private var boxes: [UUID: PaneBox] = [:]
    /// Recomputed each layout: divider hit/draw rects + their split node.
    private var dividers: [(rect: CGRect, node: PaneNode, axis: SplitAxis, span: CGRect)] = []
    private var activeID: UUID?

    private struct DragState {
        let node: PaneNode
        let axis: SplitAxis
        let total: CGFloat
        let anchorMouse: CGPoint
        let anchorFraction: Double
    }
    private var drag: DragState?

    /// The boundary under the pointer, which shows a grabber.
    private var hoveredDivider: PaneNode?
    private var dividerAreas: [NSTrackingArea] = []

    private let dividerThickness = Glass.gap
    /// The panes as last laid out, in order.
    private var laidOut: [UUID] = []
    private var laidZoomed: UUID?
    private var shownCancellable: AnyCancellable?

    /// Reach on each side of the gap where the resize cursor shows
    /// and a drag grabs the boundary. It overhangs the neighboring panes, so
    /// `hitTest` must claim those points for self — otherwise the surface
    /// underneath takes the click as a selection and the boundary never moves.
    private let dividerGrab: CGFloat = 5

    init(app: Ghostty.App, state: AppState, notifications: NotificationStore, prefs: Preferences) {
        self.app = app
        self.state = state
        self.notifications = notifications
        self.prefs = prefs
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .clear   // the window shows through the gaps
        // Re-apply the opaque/clear pane backing to live panes whenever
        // `opaquePanes` flips, so the setting reaches existing panes.
        prefsCancellable = prefs.$opaquePanes
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.applyPaneBacking() }
            }
        editorCancellable = prefs.$nativeEditor.dropFirst().removeDuplicates().sink { [weak self] _ in
            // The value is set only after this.
            DispatchQueue.main.async {
                guard let self, let state = self.state else { return }
                for pane in self.tree?.root.leaves() ?? [] where pane.content != nil && pane.isEditor(self.prefs) != (pane.content is EditorHost) { state.reshow(pane) }
            }
        }
        // A corner-radius change relayouts live tiles so the new radius lands
        // without a relaunch.
        cornerCancellable = prefs.$paneCornerRadius
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.applyPaneBacking() }
            }
    }

    required init?(coder: NSCoder) { nil }

    /// Re-run each live box's layout so it re-reads `prefs.opaquePanes`
    /// and repaints its backing. Frames are unchanged, so this only
    /// refreshes the card's colour and corner.
    private func applyPaneBacking() {
        for box in boxes.values { box.needsLayout = true }
    }

    // Top-left origin so the tree math matches the model (first = top/left).
    override var isFlipped: Bool { true }

    /// Surfaces tolerate no sibling NSViews: an AppKit divider view next to
    /// the panes crashed the renderer on pane close. Dividers are drawn in
    /// `draw(_:)` and hit-tested from `dividers`; chrome lives inside each
    /// PaneBox. Debug-only (assert compiles out of release).
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        assert(subview is PaneBox,
               "PaneTreeView hosts PaneBoxes only — draw extra chrome, never add sibling views")
    }

    // The window is movable-by-background; a clear view counts as background,
    // so a divider drag would move the window. Opt this view out — the window
    // stays draggable by its top chrome. (The old SwiftUI divider couldn't do
    // this and had to toggle isMovableByWindowBackground on hover instead.)
    override var mouseDownCanMoveWindow: Bool { false }

    /// Bind to a tab's tree and re-apply whenever it changes. PaneTree bumps
    /// `revision` on every structural change, so objectWillChange always fires.
    func bind(to tree: PaneTree) {
        self.tree = tree
        cancellable = tree.objectWillChange.sink { [weak self] _ in
            // Later, so that several changes at once make one layout.
            DispatchQueue.main.async { self?.apply() }
        }
        var last = state?.selectedID
        shownCancellable = state?.$selectedID.removeDuplicates().dropFirst().sink { [weak self] id in
            let before = last
            last = id
            guard let self, let state = self.state, let id, let tab = state.tabs.first(where: { $0.id == id }), tab.paneTree === self.tree, !state.isAway(tab) else { return }
            let tabs = state.tabs.map(\.id)
            let old = before.flatMap { tabs.firstIndex(of: $0) }, new = tabs.firstIndex(of: id)
            let forward = old.flatMap { o in new.map { $0 > o } }
            PaneMotion.surface(self, forward: forward, down: self.prefs.tabOrientation != .horizontal)
        }
        apply()
    }

    /// Reconcile the live boxes against the current leaf set, then relayout.
    func apply() {
        guard let tree, let state else { return }
        let tab = state.tabs.first { $0.paneTree === tree }
        activeID = tree.activePaneID
        let leaves = tree.root.leaves()
        let wanted = Set(leaves.map { $0.id })

        // Remove panes that are gone. The model already scheduled their
        // surface free (forceFreeSurface); detaching the box here completes
        // it deterministically (freeWhenDetached polls window == nil).
        for (id, box) in boxes where !wanted.contains(id) {
            box.removeFromSuperview()
            boxes[id] = nil
        }
        // Add a box per new pane (reusing the pane's controller if present).
        for (i, pane) in leaves.enumerated() {
            let box: PaneBox
            // A pane that was closed and put back has a new surface.
            if let stale = boxes[pane.id], pane.content == nil {
                stale.removeFromSuperview()
                boxes[pane.id] = nil
            }
            if let existing = boxes[pane.id] {
                box = existing
            } else {
                box = PaneBox(pane: pane, host: content(of: pane, in: tree, state).paneView, prefs: prefs, tab: tab, quick: state.isQuick)
                box.onPaneDrop = { [weak self] dragged in
                    self?.swapPanes(dragged, with: pane.id) ?? false
                }
                boxes[pane.id] = box
                addSubview(box)
            }
            box.index = i + 1
            box.isActivePane = (pane.id == activeID)
            box.isAlone = leaves.count == 1
            box.isZoomed = pane.id == tree.zoomed
        }
        needsLayout = true

        // Pull keyboard focus to the active pane's surface — but only for the
        // selected tab, so a background tab's apply() (e.g. a pane exiting)
        // never yanks focus to a hidden tab. Tab-switch focus is handled by
        // AppState.select → focusActiveSurface.
        if let tab, state.shower(of: tab).selectedTab === tab, let id = activeID, let box = boxes[id] {
            DispatchQueue.main.async { [weak box] in
                guard let box, let w = box.window, w.isKeyWindow else { return }
                box.pane.content?.takeFocus()
            }
        }
    }

    /// The one place where it matters what a pane shows.
    private func content(of pane: Pane, in tree: PaneTree, _ state: AppState) -> any PaneContent {
        guard let model = pane.blockModel(on: state.host(of: pane)) else {
            if let editor = pane.content as? EditorHost { return editor }
            if pane.isEditor(prefs) { return makePaneEditor(pane: pane, state: state) }
            return makePaneSurface(pane: pane, app: app, state: state, notifications: notifications, prefs: prefs)
        }
        model.onFolder = { [weak pane] in if pane?.cwd != $0 { pane?.cwd = $0 } }
        model.onView = { [weak pane] v in
            guard let pane else { return }
            if pane.blockTitle != v.title { pane.blockTitle = v.title }
            let symbol = BlockView.symbol(v.icon)
            if pane.blockSymbol != symbol { pane.blockSymbol = symbol }
        }
        model.onPane = { [weak pane, weak state] id in if let pane { state?.follow(id, from: pane) } }
        let host = BlockHost(model: model, prefs: prefs) { [weak pane, weak tree] in
            if let pane, tree?.activePaneID != pane.id { tree?.focus(pane) }
        }
        pane.content = host
        return host
    }

    override func layout() {
        super.layout()
        dividers.removeAll(keepingCapacity: true)
        guard let root = tree?.root else { return }
        var frames: [UUID: CGRect] = [:]
        computeFrames(root, in: bounds, into: &frames)
        let zoomed = tree?.zoomed
        // The panes under it keep their frames, so no shell is resized.
        if let zoomed {
            frames[zoomed] = bounds
            dividers.removeAll()
        }
        let zooms = zoomed != laidZoomed && window != nil
        // Only panes coming, going or trading places move; a divider being
        // dragged or a window being resized is followed exactly.
        let order = root.leaves().map(\.id)
        let moves = order != laidOut && !laidOut.isEmpty && window != nil
        for (id, box) in boxes {
            guard let f = frames[id] else { continue }
            let old = box.frame
            box.frame = f
            let wasHidden = box.isHidden
            box.isHidden = zoomed != nil && id != zoomed
            if zooms, laidOut.contains(id) {
                if id == zoomed || id == laidZoomed { PaneMotion.zoom(box, from: old); continue }
                if wasHidden, !box.isHidden { PaneMotion.arrive(box); continue }
            }
            guard moves else { continue }
            if !laidOut.contains(id) { PaneMotion.arrive(box) } else if old != f { PaneMotion.move(box, from: old) }
        }
        laidOut = order
        if zoomed != laidZoomed {
            laidZoomed = zoomed
            if let state { (state.tabs.first { $0.paneTree === tree }.map(state.shower) ?? state).syncSurfaceOcclusion() }
        }
        needsDisplay = true
        // The divider rects moved; refresh the resize-cursor regions to match.
        window?.invalidateCursorRects(for: self)
        updateTrackingAreas()
    }

    /// Pure layout: fills `out` with each leaf's frame and records the divider
    /// rects.
    private func computeFrames(_ node: PaneNode, in frame: CGRect,
                               into out: inout [UUID: CGRect]) {
        switch node.kind {
        case .leaf(let pane):
            out[pane.id] = frame
        case .split(let axis, let a, let b):
            let frac = min(0.88, max(0.12, node.firstFraction))
            let t = dividerThickness
            if axis == .horizontal {
                let firstW = max(40, (frame.width - t) * frac)
                computeFrames(a, in: CGRect(x: frame.minX, y: frame.minY,
                                            width: firstW, height: frame.height), into: &out)
                let dx = frame.minX + firstW
                dividers.append((CGRect(x: dx, y: frame.minY, width: t, height: frame.height),
                                 node, axis, frame))
                computeFrames(b, in: CGRect(x: dx + t, y: frame.minY,
                                            width: max(0, frame.width - firstW - t),
                                            height: frame.height), into: &out)
            } else {
                let firstH = max(40, (frame.height - t) * frac)
                computeFrames(a, in: CGRect(x: frame.minX, y: frame.minY,
                                            width: frame.width, height: firstH), into: &out)
                let dy = frame.minY + firstH
                dividers.append((CGRect(x: frame.minX, y: dy, width: frame.width, height: t),
                                 node, axis, frame))
                computeFrames(b, in: CGRect(x: frame.minX, y: dy + t,
                                            width: frame.width,
                                            height: max(0, frame.height - firstH - t)), into: &out)
            }
        }
    }

    /// The gap itself is the divider; only the one in use shows a grabber.
    override func draw(_ dirtyRect: NSRect) {
        guard let node = drag?.node ?? hoveredDivider,
              let d = dividers.first(where: { $0.node === node }) else { return }
        let size = d.axis == .horizontal ? CGSize(width: 4, height: 36) : CGSize(width: 36, height: 4)
        let rect = CGRect(x: d.rect.midX - size.width / 2, y: d.rect.midY - size.height / 2,
                          width: size.width, height: size.height)
        NSColor.labelColor.withAlphaComponent(0.4).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        dividerAreas.forEach(removeTrackingArea)
        dividerAreas = dividers.map {
            NSTrackingArea(rect: $0.rect.insetBy(dx: -dividerGrab, dy: -dividerGrab),
                           options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        }
        dividerAreas.forEach(addTrackingArea)
    }

    override func mouseEntered(with event: NSEvent) { trackDivider(event) }
    override func mouseExited(with event: NSEvent) { trackDivider(event) }

    private func trackDivider(_ event: NSEvent) {
        let node = divider(at: convert(event.locationInWindow, from: nil))?.node
        guard node !== hoveredDivider else { return }
        hoveredDivider = node
        needsDisplay = true
    }

    /// Exchange two leaves' panes in the model. The boxes themselves are
    /// untouched — the next layout pass reframes each at the other's
    /// slot, the only mutation a live surface tolerates.
    private func swapPanes(_ draggedID: UUID, with targetID: UUID) -> Bool {
        guard let tree, draggedID != targetID,
              let na = tree.root.findLeaf(of: draggedID),
              let nb = tree.root.findLeaf(of: targetID),
              case .leaf(let pa) = na.kind,
              case .leaf(let pb) = nb.kind else { return false }
        na.kind = .leaf(pb)
        nb.kind = .leaf(pa)
        tree.revision &+= 1
        CxServer.layoutChanged()
        return true
    }

    // MARK: - Divider resize (drawn dividers; drag handled here, no NSView)

    private func divider(at point: CGPoint) -> (node: PaneNode, axis: SplitAxis, span: CGRect)? {
        for d in dividers where d.rect.insetBy(dx: -dividerGrab, dy: -dividerGrab).contains(point) {
            return (d.node, d.axis, d.span)
        }
        return nil
    }

    // A divider's grab zone overhangs the panes on either side; those points
    // land on a PaneBox, whose surface would otherwise swallow the click as a
    // selection. Claim them for the resize drag before the surface sees them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if divider(at: convert(point, from: superview)) != nil { return self }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        for d in dividers {
            addCursorRect(d.rect.insetBy(dx: -dividerGrab, dy: -dividerGrab),
                          cursor: d.axis == .horizontal ? .resizeLeftRight : .resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard var hit = divider(at: p) else { super.mouseDown(with: event); return }
        // In an aligned grid the divider visually crosses a perpendicular
        // boundary; scope the drag to the segment under the cursor.
        // Option-drag keeps the whole boundary moving as one.
        if !event.modifierFlags.contains(.option),
           let scoped = scopeDividerDrag(hit, cursor: p) {
            hit = scoped
        }
        drag = DragState(
            node: hit.node,
            axis: hit.axis,
            total: hit.axis == .horizontal ? hit.span.width : hit.span.height,
            anchorMouse: NSEvent.mouseLocation,
            anchorFraction: hit.node.firstFraction)
    }

    /// A split whose children are both splits along the perpendicular
    /// axis with matching fractions renders as an aligned grid — its
    /// divider spans two independent segments, and dragging it would
    /// move both at once. Regroup the four subtrees around the
    /// perpendicular boundary so each segment gets its own split node,
    /// then return the segment under the cursor as the drag target.
    /// Fractions carry over, so the regroup itself changes no frames.
    private func scopeDividerDrag(
        _ hit: (node: PaneNode, axis: SplitAxis, span: CGRect),
        cursor: CGPoint
    ) -> (node: PaneNode, axis: SplitAxis, span: CGRect)? {
        let node = hit.node
        guard case .split(let axis, let a, let b) = node.kind,
              case .split(let aAxis, let a1, let a2) = a.kind,
              case .split(let bAxis, let b1, let b2) = b.kind,
              aAxis != axis, bAxis == aAxis,
              abs(a.firstFraction - b.firstFraction) < 0.02 else { return nil }

        let cross = (a.firstFraction + b.firstFraction) / 2
        let first = PaneNode(kind: .split(axis: axis, first: a1, second: b1))
        let second = PaneNode(kind: .split(axis: axis, first: a2, second: b2))
        first.firstFraction = node.firstFraction
        second.firstFraction = node.firstFraction
        node.kind = .split(axis: aAxis, first: first, second: second)
        node.firstFraction = cross

        tree?.revision &+= 1
        needsLayout = true

        let t = dividerThickness
        let span = hit.span
        if aAxis == .horizontal {   // segments are side-by-side columns
            let firstW = (span.width - t) * cross
            let inFirst = cursor.x < span.minX + firstW + t / 2
            let sub = inFirst
                ? CGRect(x: span.minX, y: span.minY,
                         width: firstW, height: span.height)
                : CGRect(x: span.minX + firstW + t, y: span.minY,
                         width: span.width - firstW - t, height: span.height)
            return (inFirst ? first : second, hit.axis, sub)
        } else {                    // segments are stacked rows
            let firstH = (span.height - t) * cross
            let inFirst = cursor.y < span.minY + firstH + t / 2
            let sub = inFirst
                ? CGRect(x: span.minX, y: span.minY,
                         width: span.width, height: firstH)
                : CGRect(x: span.minX, y: span.minY + firstH + t,
                         width: span.width, height: span.height - firstH - t)
            return (inFirst ? first : second, hit.axis, sub)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { super.mouseDragged(with: event); return }
        let m = NSEvent.mouseLocation   // screen coords (y up), sidesteps flip
        let deltaPx = drag.axis == .horizontal ? (m.x - drag.anchorMouse.x)
                                               : (drag.anchorMouse.y - m.y)
        let raw = drag.anchorFraction + Double(deltaPx / max(drag.total, 1))
        let snapped = abs(raw - 0.5) < 0.025 ? 0.5 : raw
        drag.node.firstFraction = min(0.88, max(0.12, snapped))
        needsLayout = true   // relayout directly; no SwiftUI round-trip
    }

    override func mouseUp(with event: NSEvent) {
        if drag != nil { CxServer.layoutChanged() }
        drag = nil
        trackDivider(event)
        needsDisplay = true
    }
}

/// One pane's AppKit container: the libghostty surface (clipped to the pane
/// corner) plus a click-through SwiftUI chrome overlay. The surface is never
/// reparented out of here, so its IOSurface stays attached across splits.
@MainActor
final class PaneBox: NSView {
    let pane: Pane
    /// A `Ghostty.SurfaceHostView`, or a `BlockHost`.
    let host: NSView
    private let prefs: Preferences
    private weak var tab: Tab?
    private let quick: Bool
    private let chrome: PaneChromeHost
    private let reach = PaneChrome.Reach()
    private let cast = PaneShadow()
    private var clipCancellable: AnyCancellable?

    var index: Int = 0 { didSet { if index != oldValue { refreshChrome() } } }
    var isActivePane: Bool = false { didSet { if isActivePane != oldValue { refreshChrome() } } }
    /// The tab's only pane: there is no focus to show.
    var isAlone: Bool = true { didSet { if isAlone != oldValue { refreshChrome() } } }
    var isZoomed: Bool = false { didSet { if isZoomed != oldValue { refreshChrome() } } }
    private var isHovered: Bool = false { didSet { if isHovered != oldValue { refreshChrome() } } }
    /// Another pane's tile is hovering this one in a reposition drag —
    /// chrome shows the drop ring.
    private var isDropTarget: Bool = false {
        didSet { if isDropTarget != oldValue { refreshChrome() } }
    }
    /// Model-side swap when a pane tile is dropped here (set by
    /// PaneTreeView). Returns false when the dragged id isn't in this
    /// box's tree — e.g. a drag from another window.
    var onPaneDrop: ((UUID) -> Bool)?

    init(pane: Pane, host: NSView, prefs: Preferences, tab: Tab?, quick: Bool = false) {
        self.pane = pane
        self.host = host
        self.prefs = prefs
        self.tab = tab
        self.quick = quick
        self.chrome = PaneChromeHost(rootView: PaneChrome(
            pane: pane, prefs: prefs, isActive: false, isAlone: true, isZoomed: false, isHovered: false, index: 0,
            dropTargeted: false, quick: quick, reach: reach,
            recomputeAgentPhase: { [weak tab] in tab?.recomputeAgentPhase() }))
        // The tile can reach into the window's title-bar band; with safe
        // areas on, the hosting view shifts its SwiftUI content down by the
        // band height wherever the two overlap — border and dim drawn
        // mid-pane. Chrome must track the tile exactly, so opt out.
        chrome.safeAreaRegions = []
        super.init(frame: .zero)
        wantsLayer = true
        // The card behind the surface, which clips itself below. Every rounded
        // layer here carries the continuous curve: the SwiftUI chrome traces
        // `.continuous` shapes, and CA's default circular arc parts from that
        // squircle at the corners.
        layer?.cornerRadius = Theme.paneCorner
        layer?.cornerCurve = .continuous

        host.wantsLayer = true
        // Sits 1 pt inside the tile (see `layout`), so it sheds 1 pt of
        // radius to stay concentric with it.
        host.layer?.cornerRadius = Theme.paneCorner - 1
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        // A corner radius makes AppKit clip the view, and the shadow with it.
        clipsToBounds = false
        addSubview(cast)
        addSubview(host)
        addSubview(chrome)
        // Reposition-drag destination. The surface view only registers
        // file types, so pane drags fall through to the box; file drags
        // keep landing on the surface (scp upload path).
        registerForDraggedTypes([PaneDrag.pasteboardType])
        clipCancellable = pane.$clip.sink { [weak self] clip in
            if let self, clip?.pasted == true { PaneMotion.dip(self) }
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    /// Mount-once guard: a PaneBox enters its PaneTreeView a single time and
    /// is only reframed afterwards; removal (pane close) is final. Moving it
    /// ripples through AppKit's layer hierarchy and detaches the surface's
    /// IOSurface — the blank-pane failure the AppKit pane tree exists to
    /// prevent. Debug-only (assert compiles out of release).
    private var hasMounted = false

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        super.viewWillMove(toSuperview: newSuperview)
        guard let newSuperview else { return }   // final detach on pane close
        assert(!hasMounted,
               "PaneBox reparented — surviving panes are reframed, never reparented or re-mounted")
        assert(newSuperview is PaneTreeView, "PaneBox mounted outside a PaneTreeView")
        hasMounted = true
    }

    override func layout() {
        super.layout()
        // Re-read here so a changed setting reaches live panes too.
        layer?.backgroundColor = prefs.opaquePanes ? NSColor(Theme.paneTile).cgColor : nil
        layer?.cornerRadius = Theme.paneCorner
        host.layer?.cornerRadius = max(0, Theme.paneCorner - 1)
        // Lent out to a preview: leave it alone rather than fight for its frame.
        if host.superview === self { host.frame = bounds.insetBy(dx: 1, dy: 1) }
        chrome.frame = bounds
        cast.fit(bounds, corner: Theme.paneCorner)
    }

    private func refreshChrome() {
        chrome.rootView = PaneChrome(
            pane: pane, prefs: prefs, isActive: isActivePane, isAlone: isAlone, isZoomed: isZoomed,
            isHovered: isHovered, index: index,
            dropTargeted: isDropTarget, quick: quick, reach: reach,
            recomputeAgentPhase: { [weak tab] in tab?.recomputeAgentPhase() })
    }

    // MARK: - Pane reposition drop (NSDraggingDestination)

    private func draggedPaneID(_ sender: NSDraggingInfo) -> UUID? {
        guard let s = sender.draggingPasteboard
            .string(forType: PaneDrag.pasteboardType) else { return nil }
        return UUID(uuidString: s)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let id = draggedPaneID(sender), id != pane.id else { return [] }
        isDropTarget = true
        return .generic
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropTarget = false
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDropTarget = false
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        guard let id = draggedPaneID(sender), id != pane.id else { return false }
        return onPaneDrop?(id) ?? false
    }
}

/// Lets the pointer through to the pane wherever there is no chip. A hosting
/// view answers for all of its bounds otherwise. It passes a click on to a
/// terminal or a table below it, but not to the SwiftUI buttons of a block.
final class PaneChromeHost: NSHostingView<PaneChrome> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        rootView.reach.takes(convert(point, from: superview)) ? super.hitTest(point) : nil
    }
}

/// What is drawn over a pane: its edge and dimming, and the row of chips at the
/// top: the pill with what goes on in it, the tools of its agent, and a word on
/// what was copied.
/// Keyboard focus is driven by PaneTreeView, not here.
///
/// It covers the whole pane and takes the pointer only in that row, which it
/// tells its `PaneChromeHost` of.
struct PaneChrome: View {
    /// Where the row is, in the pane.
    final class Reach {
        var row = CGRect.zero
        /// And the chip of a pane that fills the tab.
        fileprivate(set) var corner = CGRect.zero
        fileprivate let buttons = HeldRow.Rest()
        func takes(_ p: CGPoint) -> Bool { row.contains(p) || corner.contains(p) }
    }
    private static let space = "chrome"

    @ObservedObject var pane: Pane
    @ObservedObject var prefs: Preferences
    var isActive: Bool
    var isAlone: Bool
    /// It fills the tab, over the other panes.
    var isZoomed: Bool
    var isHovered: Bool
    var index: Int
    /// A pane-reposition drag is hovering this tile (drop = swap).
    var dropTargeted: Bool
    /// In the quick terminal the pill only says where the shell is.
    var quick = false
    let reach: Reach
    var recomputeAgentPhase: () -> Void
    /// How the last command ended, for a few seconds.
    @State private var ended: Pane.CommandResult?
    /// The copy, paste or note on show, and the flash of the edge with it.
    @State private var clip: Pane.Clip?
    @State private var flash = 0.0
    @State private var ring = 0.0
    @State private var born = Date()
    @State private var pillHovered = false
    /// The first connection to its machine takes long enough to say so.
    @State private var isComing = false
    /// The width of the chip in the corner.
    @State private var corner: CGFloat = 0
    /// Where the first of the pill's buttons stays while the pointer is on them.
    @State private var held: CGFloat?
    /// Counts the pointer coming and going, so a late close can tell it is stale.
    @State private var left = 0
    /// The bubbles beside the agent's chip, one per kind in flight.
    @StateObject private var liveBubbles = LiveToolBubbles()

    /// `.key` only when this view's window is key and the app is frontmost.
    /// The attention pulse is gated on it: an off-screen animation still
    /// drives continuous compositor recomposites.
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Mirrors `SystemPressure.wantsLowAnimation` (Low Power Mode or thermal
    /// pressure) so a hot machine sheds the pulse.
    @State private var systemLite = false

    private var finishedTools: Int {
        prefs.agentToolBubbles ? pane.toolRuns.filter { !$0.isRunning }.count : 0
    }

    private var attention: Bool { pane.agent.phase == .attention }

    /// The window state and tab that own this pane; nil during teardown.
    private var owner: (state: AppState, tab: Tab)? {
        for wc in (NSApp.delegate as? AppDelegate)?.windows ?? [] {
            if let tab = wc.state.tabs.first(where: { $0.paneTree.root.findLeaf(of: pane.id) != nil }) {
                return (wc.state.shower(of: tab), tab)
            }
        }
        return nil
    }

    private var farName: String { MachineName.text(machine) }
    /// The machine its shell is on, when that is another.
    private var machine: String? { owner.flatMap { $0.state.host(of: pane) } }

    private func openTools(_ run: AgentToolRun?) {
        owner?.state.openAgentTools(paneID: pane.id, runID: run?.id)
    }

    private func split(_ axis: SplitAxis) {
        guard let (state, tab) = owner else { return }
        tab.paneTree.focus(pane)
        state.splitSelected(direction: axis)
    }

    private func act(_ action: ActionPill.Action) {
        guard let (state, tab) = owner else { return }
        switch action {
        case .split(let axis): split(axis)
        case .files:
            tab.paneTree.focus(pane)
            state.toggleBlock("files")
        case .review:
            tab.paneTree.focus(pane)
            state.showBlock("review")
        case .zoom: state.setZoom(pane: pane.id, on: nil)
        case .stopCopy: pane.cancelUpload()
        case .close: close()
        case .find:
            tab.paneTree.focus(pane)
            state.openSearch(prefill: nil)
        case .copyPath:
            guard let path = pane.cwd else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
            pane.clip = Pane.Clip(pasted: false, text: path)
        }
    }

    private func close() {
        guard let (state, tab) = owner else { return }
        state.leave(tab: tab, paneID: pane.id)
    }

    /// One stroke along the card's edge, inside it.
    private func edge(_ color: Color, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Theme.paneCorner, style: .continuous)
            .strokeBorder(color, lineWidth: width)
    }

    /// "Needs you", readable from across the room: a line that
    /// breathes only while it can be seen, the keys go elsewhere and
    /// the Mac isn't asking for less motion; otherwise it stays lit.
    private var attentionEdge: some View {
        let breathes = activeState == .key && !isActive && !reduceMotion && !systemLite
        return AttentionPulse(layers: [
            .init(shape: .roundedRect(cornerRadius: Theme.paneCorner), color: NSColor(Glass.attention),
                  lineWidth: 2, opacity: breathes ? 0.45...1 : 1...1),
        ], period: 2.4)
    }

    /// The chips in one row at the pane's top, its own last, in the strip the
    /// terminal leaves free. A pane too narrow for the words keeps the marks.
    private var chips: some View {
        HeldRow(at: held, rest: reach.buttons) {
            ViewThatFits(in: .horizontal) {
                ForEach(ActionPill.Room.allCases, id: \.self, content: chipRow)
            }
            .onHover(perform: hover)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { reach.row = $0 }
        }
        // In the middle, and clear of what is in the corner.
        .padding(.top, 6).padding(.horizontal, 8 + (isZoomed ? corner + 8 : 0))
        // One that is wider still doesn't make the pane's edge so too.
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func zoomChip(_ tree: PaneTree) -> some View {
        ZoomChip(tree: tree, hasRoom: prefs.showPaneTitleBar) { act(.zoom) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { reach.corner = $0; corner = $0.width }
            .onDisappear { reach.corner = .zero }
            .padding(.top, 6).padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .transition(chipTransition)
    }

    private func hover(_ over: Bool) {
        left += 1
        guard !over else { pillHovered = true; return }
        // The pill changes width under the pointer; let it settle.
        let mine = left
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            if mine == left { pillHovered = false; held = nil }
        }
    }

    private var pillState: PillState { .of(pane, ended: ended, machine: farName, isComing: isComing) }

    private func chipRow(_ room: ActionPill.Room) -> some View {
        let compact = room.isCompact
        // Less than the gap between them: apart at rest, one body on the way.
        return GlassGroup(spacing: Theme.ui(6)) {
            HStack(spacing: Theme.ui(8)) {
                if pane.agent.phase != .idle, !pane.isCutOff, !isComing {
                    if finishedTools > 0, !compact {
                        GlassButton(symbol: "list.bullet.rectangle", help: "What the agent did in this pane",
                                    count: finishedTools, size: Glass.chip) { openTools(nil) }
                            .paneChip()
                            .transition(chipTransition)
                    }
                    ForEach(compact ? [] : liveBubbles.items) { item in
                        AgentToolBubble(run: item.run, count: item.count) { openTools(item.run) }
                            .transition(chipTransition)
                    }
                }
                let state = pillState
                if prefs.showPaneTitleBar || state != .place {
                    ActionPill(state: state, block: (pane.type.map(BlockModel.name) ?? pane.blockTitle).map { (pane.blockTitle ?? $0, pane.blockSymbol ?? pane.type.map(BlockModel.symbol) ?? "square.dashed") },
                               cwd: pane.cwd, program: pane.programTitle, remoteHost: pane.awayHost, wentUp: pane.wentUp, index: index,
                               alone: isAlone, zoomed: isZoomed, isActive: isActive, open: !quick && (pillHovered || pane.pillPinned),
                               room: room, dragPayload: PaneDrag.payload(for: pane.id),
                               onToggle: { pane.pillPinned.toggle(); if !pane.pillPinned { pillHovered = false } },
                               act: act, reached: { if held == nil { held = reach.buttons.first } }, offersFiles: pane.type != "files", offersReview: pane.agent.phase != .idle)
                        .transition(chipTransition)
                }
                Group {
                    if let clip { ClipNote(clip: clip, compact: compact).transition(clipTransition(clip)) }
                }
                .allowsHitTesting(false)
            }
        }
    }

    private var chipTransition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity)
    }

    /// A copy comes up out of the text, a paste goes down into it.
    private func clipTransition(_ clip: Pane.Clip) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .offset(y: clip.pasted ? -18 : 26).combined(with: .scale(scale: 0.6)).combined(with: .opacity),
                           removal: .offset(y: clip.pasted ? 16 : 0).combined(with: .scale(scale: 0.7)).combined(with: .opacity))
    }

    private func motion(_ spring: Animation) -> Animation? { reduceMotion ? nil : spring }

    var body: some View {
        let card = RoundedRectangle(cornerRadius: Theme.paneCorner, style: .continuous)
        ZStack {
            Group {
                // A pane that needs you is never dimmed.
                if !isActive, !attention { card.fill(Color.black.opacity(prefs.lightGlass ? 0.05 : 0.12)) }
                let marked = isActive && !isAlone && !isZoomed
                edge(Theme.ink(marked ? 0.32 : 0.08, strong: marked ? 0.9 : 0.4), width: marked ? 1 : 0.5)
                if dropTargeted {
                    card.fill(Color.white.opacity(0.10))
                    edge(.white.opacity(0.7), width: 2)
                }
                if attention, prefs.blinkOnAttention { attentionEdge }
                edge(.white.opacity(flash), width: 1.5)
                if let tone = pane.ring?.tone { edge(tone.color(prefs.lightGlass ? .light : .dark).opacity(ring), width: 2) }
            }
            .allowsHitTesting(false)

            PaneVeil(pane: pane)
            chips
            if isZoomed, !quick, let tree = owner?.tab.paneTree { zoomChip(tree) }
        }
        .coordinateSpace(name: Self.space)
        .environment(\.overStreamingPane, pane.agent.phase == .working || pane.work?.name != nil)
        .animation(motion(Theme.Spring.snappy), value: pane.agent.phase)
        .animation(motion(Theme.Spring.snappy), value: pane.link)
        .animation(motion(Theme.Spring.snappy), value: pane.work)
        .animation(motion(Theme.Spring.bouncy), value: pane.cwd)
        .animation(motion(Theme.Spring.bouncy), value: pane.remoteHost)
        .animation(motion(Theme.Spring.bouncy), value: pane.upload)
        .animation(motion(Theme.Spring.bouncy), value: pane.reaching)
        .animation(motion(Theme.Spring.snappy), value: liveBubbles.items.map(\.id))
        .animation(motion(Theme.Spring.snappy), value: finishedTools)
        .animation(motion(Theme.Spring.snappy), value: isActive)
        .animation(motion(Theme.Spring.snappy), value: isZoomed)
        .animation(motion(Theme.Spring.snappy), value: isHovered)
        .animation(motion(Theme.Spring.snappy), value: pillHovered || pane.pillPinned)
        .onAppear { liveBubbles.sync(prefs.agentToolBubbles ? pane.toolRuns : []) }
        .onChange(of: pane.ring) { _, new in
            guard new != nil else { return }
            withAnimation(.easeOut(duration: 0.12)) { ring = 0.9 }
            withAnimation(.easeInOut(duration: 0.9).delay(0.5)) { ring = 0 }
        }
        .onChange(of: pane.toolRuns) { _, runs in
            liveBubbles.sync(prefs.agentToolBubbles ? runs : [])
        }
        .onChange(of: prefs.agentToolBubbles) { _, on in
            liveBubbles.sync(on ? pane.toolRuns : [])
        }
        .onReceive(SystemPressure.shared.$wantsLowAnimation) { systemLite = $0 }
        .onChange(of: pane.cwd) {
            // A new shell says where it is, which is no move.
            if Date().timeIntervalSince(born) > 3, isActive, activeState == .key { Sounds.play(.folder) }
        }
        .onChange(of: pane.awayHost) { _, host in
            if isActive, activeState == .key { Sounds.play(host == nil ? .disconnect : .connect) }
        }
        .onChange(of: pane.clip) { _, new in
            guard let new else { withAnimation(Theme.Spring.snappy) { clip = nil }; return }
            withAnimation(reduceMotion ? .default : Theme.Spring.bouncy) { clip = new }
            guard new.symbol == nil else { return }
            flash = 0.55
            withAnimation(.easeOut(duration: 0.55)) { flash = 0 }
        }
        .task(id: pane.link) {
            let comes = pane.link == .connecting && !pane.isCutOff
            if comes, (try? await Task.sleep(for: ConnectionBanner.patience)) == nil { return }
            if isComing != comes { withAnimation(motion(Theme.Spring.snappy)) { isComing = comes } }
        }
        .task(id: clip?.at) {
            guard let clip, !clip.stays,
                  (try? await Task.sleep(for: .seconds(clip.failed ? 6 : 1.4))) != nil else { return }
            withAnimation(Theme.Spring.snappy) { self.clip = nil }
        }
        .onChange(of: pane.lastCommand) { _, result in
            guard prefs.commandAlerts, let result,
                  result.failed || result.durationSeconds >= 2 else { return }
            // A quick one that fails, like a search without a match, is no news.
            // One out of sight is heard only when it is also told of.
            if result.durationSeconds >= 2, News.shared.isOnShow(pane.id) { Sounds.play(result.failed ? .error : .done) }
            guard result.failed || !pane.satAtLast else { return }
            withAnimation(motion(Theme.Spring.snappy)) { ended = result }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                if ended?.at == result.at { withAnimation(motion(Theme.Spring.snappy)) { ended = nil } }
            }
        }
    }
}

/// The place for a tab's panes in a window. It makes their view, or takes it
/// over from the window that had it, live: the surfaces go on drawing, and as
/// one view shows them at any time, only one ever sizes the shells.
final class PaneTreeSlot: NSView {
    private let tab: Tab
    private let state: AppState

    init(_ tab: Tab, in state: AppState, make: () -> PaneTreeView) {
        self.tab = tab
        self.state = state
        super.init(frame: .zero)
        guard tab.view == nil else { return }
        let view = make()
        tab.view = view
        addSubview(view)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Only once it is in the window: the panes go from one to the other
    /// without a moment in none. A slot that is on its way out is put into the
    /// window once more by SwiftUI, and must not take them back.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, state.keeper.shower(of: tab) === state, let view = tab.view, view.superview !== self else { return }
        Ghostty.SurfaceView.movesWithTab = true
        addSubview(view)
        Ghostty.SurfaceView.movesWithTab = false
        fit()
        for pane in tab.paneTree.root.leaves() { pane.controller?.view?.windowChanged() }
    }

    override func layout() {
        super.layout()
        fit()
    }

    /// Not to nothing, which is what it is before its first layout.
    private func fit() {
        guard let view = tab.view, view.superview === self, bounds.width > 0, bounds.height > 0, view.frame != bounds else { return }
        view.frame = bounds
    }
}

/// SwiftUI seam: one representable per tab hosting the AppKit pane tree.
struct PaneTreeHost: NSViewRepresentable {
    let tab: Tab
    let app: Ghostty.App
    let state: AppState
    let notifications: NotificationStore
    let prefs: Preferences

    func makeNSView(context: Context) -> PaneTreeSlot {
        PaneTreeSlot(tab, in: state) {
            let v = PaneTreeView(app: app, state: state.keeper, notifications: notifications, prefs: prefs)
            v.bind(to: tab.paneTree)
            return v
        }
    }

    // Layout self-drives off the PaneTree's objectWillChange; re-applying it here
    // ran every tab's PaneTreeView on every AppView re-render (the fast-tab-switch
    // lag).
    func updateNSView(_ v: PaneTreeSlot, context: Context) {}
}
