import AppKit
import CxCore

/// What is asked before something ends for good. Closing a window or quitting
/// leaves the shells with the server, so neither asks anything; ending them
/// does, as does closing without a server to leave them with.
extension AppDelegate {
    /// Returning false cancels; true closes only this window.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let wc = windows.first(where: { $0.window === sender }) else { return true }
        let outcome = wc.state.closeOutcome
        let keeps = CxServer.toolPath != nil
        let question: DropAlert
        if keeps, outcome != .end {
            // With its session ended the app may quit or stay: that isn't known yet.
            guard windows.count == 1, !(staysInBackground && outcome == .exited),
                  let note = staysInBackground ? Self.noteOnStaying() : Self.noteOnQuitting(remembers: remembersWindows) else { return true }
            question = note
        } else {
            let panes = wc.state.tabs.flatMap { $0.paneTree.root.leaves() }
            guard let running = Running(in: panes) else { return true }
            question = DropAlert(topic: "Close window", title: "End what is running?",
                                 message: "\(running.sentence) Closing ends \(running.count == 1 ? "it" : "them").",
                                 tone: .bad, buttons: ["End", "Cancel"])
        }
        // Kept on a no: the next close may be one that ends nothing.
        wc.state.closeOutcome = .detach
        ask(question, in: wc) { [weak wc, weak sender] yes in
            guard yes, let wc, let sender else { return }
            wc.state.closeOutcome = outcome
            // `close()` does not come back through `windowShouldClose`. The
            // question's drop collapses before the window goes.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.dropCollapses) { sender.close() }
        }
        return false
    }

    /// The window on screen that holds an in-window question: the key one,
    /// else the first visible and not minimised.
    func frontWindow() -> WindowController? {
        let host = windows.first { $0.window === NSApp.keyWindow }
            ?? frontTerminal
        guard let host, host.window.isVisible, !host.window.isMiniaturized else { return nil }
        return host
    }

    /// Where a `DropAlert` is asked; nil when no window is on screen, the
    /// front one is already asking something, or the question comes from
    /// Settings, which would cover it.
    func alertHost() -> WindowController? {
        guard !(NSApp.keyWindow is UtilityWindow), let host = frontWindow(), host.state.dropAlert == nil
        else { return nil }
        return host
    }

    /// Closing outranks whatever else the window was asking. A window that
    /// can't show the question asks with the system alert.
    private func ask(_ question: DropAlert, in wc: WindowController?, then: @escaping (Bool) -> Void) {
        guard let wc, wc.window.isVisible, !wc.window.isMiniaturized else {
            return then(question.runSystemAlert() == 0)
        }
        wc.state.answerDropAlert()
        wc.window.makeKeyAndOrderFront(nil)
        wc.state.ask(question) { [weak wc] in
            if $0 != 0 { wc?.state.focusActiveSurface() }
            then($0 == 0)
        }
    }

    /// A question's drop is gone before its window is.
    private static let dropCollapses = 0.22

    private var remembersWindows: Bool { prefs?.rememberWindowState == true && InstanceState.ownsSession }

    /// Said once, before the first quit: nothing on screen shows that shells
    /// run on without the app.
    private static func noteOnQuitting(remembers: Bool) -> DropAlert? {
        let key = "conterm.saidSessionsRunOn"
        guard !InstanceState.defaults.bool(forKey: key) else { return nil }
        InstanceState.defaults.set(true, forKey: key)
        return DropAlert(topic: "Quit", title: "Your sessions keep running",
                         message: (remembers ? "Open Conterm X again, and they are back as you left them."
                                             : "Open Conterm X again, and find them in the list of sessions.")
                             + " To end them, choose Quit and End All Sessions in the Conterm X menu. This is said only once.",
                         buttons: ["Quit", "Cancel"])
    }

    /// Said once, before the windows go for the first time.
    private static func noteOnStaying() -> DropAlert? {
        let key = "conterm.saidItStays"
        guard !InstanceState.defaults.bool(forKey: key) else { return nil }
        InstanceState.defaults.set(true, forKey: key)
        return DropAlert(topic: "Quit", title: "Conterm X stays in the background",
                         message: "Your windows close, your sessions keep running, and you still hear from your agents. "
                             + "Click Conterm X in the Dock to get the windows back. "
                             + "To quit, choose Quit Completely in the Conterm X menu. This is said only once.",
                         buttons: ["Close Windows", "Cancel"])
    }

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
        return ours == 0 && !staysWithoutWindows()
    }

    /// The sessions are recorded here and not in `applicationWillTerminate`: by
    /// then AppKit has begun to order the windows out, and there would be
    /// nothing left to record.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitConfirmed { return .terminateNow }
        let completely = quitsCompletely
        quitsCompletely = false
        let keeps = CxServer.toolPath != nil
        let asker = Quitting.asker(of: NSAppleEventManager.shared().currentAppleEvent)
        switch Quitting.answer(to: asker, hasWindows: !windows.isEmpty, serverKeepsShells: keeps,
                               staysInBackground: staysInBackground, completely: completely,
                               relaunches: UpdateChecker.shared.isRelaunching) {
        case .quit: break
        case .stay:
            if let note = Self.noteOnStaying() {
                ask(note, in: frontWindow()) { [weak self] in
                    guard $0 else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.dropCollapses) { self?.goToBackground() }
                }
            } else { goToBackground() }
            return .terminateCancel
        case .askWhatEnds:
            // Log out, restart and shut down end the server's shells too, and
            // wait for the answer: a quit that is cancelled to be asked for
            // again would abort them.
            let shown = windows.flatMap { $0.state.tabs }.flatMap { $0.paneTree.root.leaves() }
            if let running = keeps ? Running(onThisMac: CxServer.panes()) : Running(in: shown) {
                let question = DropAlert(
                    topic: "Quit", title: "End what is running?",
                    message: running.sentence + (keeps
                        ? " Your tabs, folders, history and Claude conversations come back when you open Conterm X again. Other programs end."
                        : " Quitting ends \(running.count == 1 ? "it" : "them")."),
                    tone: .bad, buttons: ["Quit", "Cancel"])
                if asker == .system {
                    guard question.runSystemAlert() == 0 else { return .terminateCancel }
                } else {
                    ask(question, in: frontWindow()) { [weak self] in if $0 { self?.quitNow() } }
                    return .terminateCancel
                }
            }
        case .sayAndQuit:
            if let note = Self.noteOnQuitting(remembers: remembersWindows) {
                ask(note, in: frontWindow()) { [weak self] in if $0 { self?.quitNow() } }
                return .terminateCancel
            }
        }
        sessions.quit()
        return .terminateNow
    }

    private func quitNow() {
        sessions.quit()
        terminateConfirmed()
    }

    private func terminateConfirmed() {
        quitConfirmed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dropCollapses) { NSApp.terminate(nil) }
    }

    /// Ends every session of this Mac, also those no window shows. Sessions of
    /// other machines aren't this app's to end.
    @objc func quitAndEndAll(_ sender: Any?) {
        let count = Set((CxServer.sessions() ?? []).map(\.id)
            + windows.filter { $0.state.host == nil }.map(\.state.sessionID.uuidString)).count
        guard count > 0 else { return NSApp.terminate(sender) }
        let running = Running(onThisMac: CxServer.panes())
        let question = DropAlert(
            topic: "Quit", title: count == 1 ? "End the session on this Mac?" : "End all \(count) sessions on this Mac?",
            message: (running.map { $0.sentence + " " } ?? "")
                + "\(count == 1 ? "Its" : "Their") tabs and history are deleted. Sessions on other machines keep running.",
            tone: .bad, buttons: ["End and Quit", "Cancel"], returnAnswers: false)
        ask(question, in: frontWindow()) { [weak self] in
            guard $0, let self else { return }
            sessions.quitAndEndAll()
            terminateConfirmed()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        defer { RemoteHosts.shared.handOver(); FarFiles.stop() }
        // Nothing can bring these back any more.
        windows.forEach { $0.state.undoClose.flush() }
        QuickTerminal.shared.state?.undoClose.flush()
        ClosedSessions.shared.flush()
        sessions.saveAtTheEnd()
    }
}

/// Programs that would end with their shells. nil when all of them wait at a
/// prompt.
struct Running: Equatable {
    let count: Int
    /// What the only one is, if that is known.
    let name: String?
    /// Files in editors that would lose changes.
    var unsaved = 0

    var sentence: String {
        [count == 0 ? nil : count == 1 ? "\(name ?? "A program") is still running." : "\(count) programs are still running.",
         Self.sentence(unsaved: unsaved)].compactMap { $0 }.joined(separator: " ")
    }
    static func sentence(unsaved n: Int) -> String? {
        n == 0 ? nil : n == 1 ? "A file has changes that aren’t saved." : "\(n) files have changes that aren’t saved."
    }

    /// `panes` is nil when the server can't be asked. What isn't known counts
    /// as running: a question too many loses nothing.
    init?(onThisMac panes: [Cx.PaneInfo]?) {
        self.init((panes ?? []).filter(Self.isBusy).map(Self.name), unknown: panes == nil ? 1 : 0, unsaved: (panes ?? []).reduce(0) { $0 + ($1.unsaved ?? 0) })
    }

    @MainActor
    init?(in shown: [Pane]) {
        let known = CxServer.toolPath == nil ? nil : CxServer.panes()
        var names: [String?] = []
        for pane in shown where pane.type == nil && pane.content != nil {
            if pane.agent.phase != .idle { names.append(pane.agent.tool.displayName) }
            else if pane.host != nil || known == nil { names.append(nil) }
            else if let info = known?.first(where: { $0.id == pane.id.uuidString }), Self.isBusy(info) {
                names.append(Self.name(info))
            }
        }
        self.init(names, unknown: 0)
    }

    private init?(_ names: [String?], unknown: Int, unsaved: Int = 0) {
        count = names.count + unknown
        self.unsaved = unsaved
        guard count + unsaved > 0 else { return nil }
        name = count == 1 ? names.first ?? nil : nil
    }

    /// A block of another type keeps its data and draws itself again, but for
    /// what isn't saved.
    private static func isBusy(_ p: Cx.PaneInfo) -> Bool { p.type == nil && p.running != false }

    private static func name(_ p: Cx.PaneInfo) -> String? {
        if let agent = p.agent { return (AgentTool(rawValue: agent.tool) ?? .generic).displayName }
        return p.command.flatMap(name(of:))
    }

    /// The program alone: the rest of the line, and variables set before it, may
    /// hold what shouldn't be on screen. No name if a value is quoted, as it can
    /// have spaces, or for a line kept out of the history by a space before it.
    static func name(of command: String) -> String? {
        guard !command.hasPrefix(" "),
              !command.split(separator: " ").prefix(while: { $0.contains("=") }).contains(where: { $0.contains { "\"'\\$`(".contains($0) } }) else { return nil }
        return command.split(separator: " ").first { !$0.contains("=") }.map { ($0 as NSString).lastPathComponent }
    }
}
