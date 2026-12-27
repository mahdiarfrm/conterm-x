import AppKit

/// What is asked before a window closes or the app quits, and where.
extension AppDelegate {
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
            sessions.quit()
            return .terminateNow
        }
        if quitConfirmed { return .terminateNow }

        // No confirmation → preserve the prior behaviour (save iff the
        // remember-state preference is on) and quit immediately.
        // To an update the user has agreed already.
        guard prefs?.confirmBeforeQuit == true, !UpdateChecker.shared.isRelaunching else {
            sessions.quit()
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
            sessions.quit(restore: restore)
            return .terminateNow
        }

        if host.state.closePrompt == nil {
            host.window.makeKeyAndOrderFront(nil)
            host.state.askBeforeClosing(.quit, message: message, restore: restoreDefault) {
                [weak self] confirmed, restore in
                guard confirmed, let self else { return }
                self.sessions.quit(restore: restore)
                self.quitConfirmed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { NSApp.terminate(nil) }
            }
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        defer { RemoteHosts.shared.handOver(); FarFiles.stop() }
        // Nothing can bring these back any more.
        windows.forEach { $0.state.undoClose.flush() }
        QuickTerminal.shared.state?.undoClose.flush()
        sessions.saveAtTheEnd()
    }
}
