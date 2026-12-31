import AppKit
import CxCore
import SwiftUI

/// What the menus do, and the names they go by in `init.lua` and `cx act`.
extension AppDelegate {
    /// `CxActions.builtin`, as the menus do them.
    static let actionSelectors: [String: Selector] = [
        "new-window": #selector(newWindow), "new-tab": #selector(newTab), "close": #selector(closeActive),
        "close-window": #selector(closeWindow), "split-right": #selector(splitRight), "split-down": #selector(splitDown), "files": #selector(openFiles), "editor": #selector(openEditor),
        "review": #selector(reviewChanges), "todo": #selector(openToDo), "checks": #selector(openChecks), "browser": #selector(openBrowser),
        "next-tab": #selector(selectNextTab), "previous-tab": #selector(selectPreviousTab), "all-tabs": #selector(showAllTabs),
        "palette": #selector(togglePalette), "find": #selector(showSearch), "sessions": #selector(goToSession),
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

    func performAction(_ name: String) {
        // The others act on a window.
        guard state != nil || ["new-window", "settings", "quick-terminal"].contains(name), let s = Self.actionSelectors[name] else { return }
        _ = perform(s, with: nil)
    }

    /// Dock menu: the two ways to start work, then every agent waiting on
    /// the user — the one thing worth reaching from outside the app — each
    /// jumping to its pane. macOS appends the window list itself.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        if let away {
            // Nothing else in the Dock tells it from an app that was left without
            // windows by chance.
            menu.addItem(.sectionHeader(title: "Running in the Background"))
            if !away.windows.isEmpty {
                let show = NSMenuItem(title: away.windows.count == 1 ? "Show Window" : "Show \(away.windows.count) Windows",
                                      action: #selector(showWindows(_:)), keyEquivalent: "")
                show.target = self
                menu.addItem(show)
            }
            menu.addItem(.separator())
        }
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
            .map { (name: $0.tool.displayName + ($0.dirLabel == "—" ? "" : " — \($0.dirLabel)"), target: $0.id as Any) }
            + (away == nil ? [] : DetachedSessions.shared.agents.filter { $0.status.phase == .attention }
                .map { (name: [$0.status.tool.displayName, $0.about].compactMap { $0 }.joined(separator: " — "), target: $0.place as Any) })
        if !waiting.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: waiting.count == 1 ? "Needs You"
                                                              : "\(waiting.count) Need You",
                                    action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for agent in waiting.prefix(8) {
                let mi = NSMenuItem(title: agent.name, action: #selector(jumpToWaitingAgent(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = agent.target
                menu.addItem(mi)
            }
        }
        return menu
    }

    @objc func jumpToWaitingAgent(_ sender: NSMenuItem) {
        if let place = sender.representedObject as? PanePlace { return show(place) }
        guard let id = sender.representedObject as? UUID,
              let entry = AgentCenter.shared.entries.first(where: { $0.id == id }) else { return }
        NSApp.activate(ignoringOtherApps: true)
        AgentCenter.shared.jump(to: entry)
    }


    @objc func renameSession(_ sender: Any?) { state.beginRenameSession() }
    @objc func showSessionHistory(_ sender: Any?) { state.openSessionPanel(.timeline) }
    @objc func shareSession(_ sender: Any?) { state.openSessionPanel(.sharing) }
    @objc func copySession(_ sender: Any?) { state.openSessionPanel(.copies) }
    @objc func copySessionLink(_ sender: Any?) { copyLink(to: state) }
    @objc func copyTabLink(_ sender: Any?) { copyLink(to: state, tab: state.chosenTab) }

    /// Checks the View menu's mode items against the state they mirror, and
    /// greys out what needs a window when none is open.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(quitOrCloseWindow(_:)) { item.title = closesOnlyFront ? "Close This Window" : "Quit Conterm X" }
        let windowless: Set<Selector> = [
            #selector(newWindow(_:)), #selector(showAboutPanel(_:)),
            #selector(checkForUpdates(_:)), #selector(quitOrCloseWindow(_:)),
            #selector(quitAndEndAll(_:)), #selector(quitCompletely(_:)),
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
            let last = state.undoClose.closed.last, session = ClosedSessions.shared.closed.last
            if let session, session.at > last?.at ?? .distantPast {
                item.title = "Undo Close Session"
                return true
            }
            item.title = last.map { $0.isTab ? "Undo Close Tab" : "Undo Close Pane" } ?? "Undo Close"
            return last != nil
        }
        if item.action == #selector(zoomPane(_:)) {
            let tree = state.selectedTab?.paneTree
            item.state = check(tree?.zoomed != nil)
            return tree?.root.isLeaf == false
        }
        let onAFolder: Set<Selector> = [
            #selector(openInFinder(_:)), #selector(openInCursor(_:)), #selector(openInVSCode(_:)),
        ]
        if let action = item.action, onAFolder.contains(action) {
            item.toolTip = state.folderProblem
            return item.toolTip == nil
        }
        if item.action == #selector(moveTabToWindow(_:)) {
            item.title = state.isOut ? "Bring Tab Back" : "Move Tab to New Window"
            return state.isOut || state.chosenTab.map(state.canMoveOut) == true
        }
        switch MenuTag(rawValue: item.tag) {
        case .layoutHorizontal: item.state = check(prefs.tabOrientation == .horizontal)
        case .layoutVertical:   item.state = check(prefs.tabOrientation == .vertical)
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
    @objc func showWindows(_ sender: Any?)       { comeBack() }
    @objc func newTab(_ sender: Any?)            { comeBack(); state.newTab() }
    @objc func closeActive(_ sender: Any?) {
        if let utility = NSApp.keyWindow as? UtilityWindow { return utility.performClose(sender) }
        state.closeActivePaneOrTab()
    }
    /// Close only the focused window (⌘⇧W). Routes through performClose so
    /// `windowShouldClose` has its say; never quits the app.
    @objc func closeWindow(_ sender: Any?)       { NSApp.keyWindow?.performClose(nil) }

    /// ⌘Q closes the window in front, a panel like Settings too. The window of
    /// a tab gives the tab back. With the last window the app goes to the
    /// background, or quits where it doesn't stay there.
    @objc func quitOrCloseWindow(_ sender: Any?) {
        // Pressed twice, the second one comes before the next app is in front.
        // There is no third state to go to.
        if away != nil { return }
        if closesOnlyFront { NSApp.keyWindow?.performClose(nil) } else { NSApp.terminate(sender) }
    }
    private var closesOnlyFront: Bool {
        let key = NSApp.keyWindow
        let front: Quitting.Front = if key is UtilityWindow || key is QuickPanel { .panel } else if tabWindow(key) != nil { .tab }
            else if windows.contains(where: { $0.window === key }) { .session } else { .none }
        return Quitting.closesOnly(front, sessions: windows.count)
    }
    @objc func quitCompletely(_ sender: Any?) {
        quitsCompletely = true
        NSApp.terminate(sender)
    }
    @objc func splitRight(_ sender: Any?)        { state.splitSelected(direction: .horizontal) }
    @objc func openFiles(_ sender: Any?)         { state.toggleBlock("files") }
    @objc func openEditor(_ sender: Any?)        { state.toggleBlock("nvim") }
    @objc func reviewChanges(_ sender: Any?)     { state.toggleBlock("review") }
    @objc func openToDo(_ sender: Any?)          { state.toggleBlock("todo") }
    @objc func openChecks(_ sender: Any?)        { state.toggleBlock("checks") }
    @objc func openBrowser(_ sender: Any?)       { state.toggleBlock("browser") }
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
        guard let tab = state.chosenTab else { return }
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
        Sounds.play(.move, at: delta < 0 ? 0 : 4)
    }
    @objc func selectNextTab(_ sender: Any?)     { stepTab(1) }
    @objc func selectPreviousTab(_ sender: Any?) { stepTab(-1) }
    private func stepTab(_ delta: Int) { state.step(delta) }
    @objc func showBriefing(_ sender: Any?)       { state.openBriefing() }
    @objc func showAgentHistory(_ sender: Any?)   { state.openAgentToolsForActivePane() }
    @objc func biggerText(_ sender: Any?)     { enlarge(by: 1) }
    @objc func smallerText(_ sender: Any?)    { enlarge(by: -1) }
    @objc func actualSizeText(_ sender: Any?) { enlarge(by: nil) }
    private func enlarge(by points: Double?) {
        _ = state.selectedTab?.paneTree.activePane?.content?.enlarge(by: points)
        Sounds.play(.move, at: points.map { $0 > 0 ? 0 : 4 } ?? 2)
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
    @objc func goToSession(_ sender: Any?)      { state.switcher.toggle(state) }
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
}
