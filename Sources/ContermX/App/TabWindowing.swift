import AppKit
import CxCore

/// The windows that show one tab of another window; see `AppState.home`. They
/// are not among `windows`, whose every member stands for a session.
extension AppDelegate {
    var allWindows: [WindowController] { windows + tabWindows }
    /// Without those of sessions that run on out of sight.
    var shownWindows: [WindowController] { windows.filter { !$0.isResting } }
    func shows(_ s: Cx.SessionInfo) -> Bool {
        shownWindows.contains { $0.state.sessionID.uuidString == s.id && $0.state.host == s.host }
    }

    func tabWindow(_ window: NSWindow?) -> WindowController? { window.flatMap { w in tabWindows.first { $0.window === w } } }

    /// Nothing about the tab changes but the window its views are in.
    @discardableResult
    func moveOut(_ tab: Tab, of home: AppState, droppedAt point: CGPoint? = nil) -> WindowController? {
        guard home.canMoveOut(tab), let window = home.ownWindow else { return nil }
        TabFlight.cancel()
        // The terminals keep their size, and the shells don't notice.
        let area = home.tabOverview.paneArea.size, isFull = window.styleMask.contains(.fullScreen)
        let size = isFull || area.width < 100 || area.height < 100 ? CGSize(width: 1100, height: 700) : TabWindowBar.windowSize(panes: area)
        let frame = TabWindows.frame(size, droppedAt: point, from: window.frame, others: tabWindows.map(\.window.frame), screens: NSScreen.screens.map(\.visibleFrame))
        let wc = open(tab, of: home, in: frame)
        home.leaveBehind(tab)
        wc.window.makeKeyAndOrderFront(nil)
        fadeIn(wc.window)
        wc.state.focusActiveSurface()
        home.rememberTabWindows()
        Sounds.play(.open)
        return wc
    }

    private func open(_ tab: Tab, of home: AppState, in frame: NSRect) -> WindowController {
        let wc = newController(showing: tab, of: home, frame: frame)
        tabWindows.append(wc)
        wc.window.delegate = self
        // The terminals move over now, so that the window has them as it is
        // first seen.
        wc.window.contentView?.layoutSubtreeIfNeeded()
        return wc
    }

    /// The windows a session had its tabs in, as it is opened again. The
    /// keyboard stays with the session's own.
    func reopenTabWindows(of home: AppState) {
        let out = TabWindows.match(TabWindows.remembered(home.sessionID), home.tabs)
        guard !out.isEmpty, let window = home.ownWindow else { return }
        for (tab, frame) in out {
            open(tab, of: home, in: TabWindows.frame(restoring: frame, from: window.frame, screens: NSScreen.screens.map(\.visibleFrame))).window.orderFront(nil)
        }
    }

    func bringBack(_ tab: Tab, to home: AppState) {
        // Asked for, unlike a window that is closed: it is to be seen there.
        if let wc = controller(of: home), wc.isResting { bring(wc) }
        // The rest is done in `settleTabWindow`, as for every way of closing it.
        home.away[tab.id]?.state?.ownWindow?.close()
    }

    /// A free window closes: its tab goes back to its place, unless the tab
    /// itself is gone or the whole session leaves the screen.
    func settleTabWindow(_ wc: WindowController) {
        tabWindows.removeAll { $0 === wc }
        guard let home = wc.state.home, let tab = wc.state.tabs.first, home.isAway(tab), !home.isClosed else { return }
        if let wc = controller(of: home), wc.isResting {
            home.takeBack(tab)
            home.rememberTabWindows()
            // Nothing keeps it here any more. It runs on, and is in the list of sessions.
            if !home.hasTabsOut { wc.window.close() }
            return
        }
        // Before its terminals move over.
        let departure = TabFlight.Departure(wc, tab)
        home.takeBack(tab)
        home.ownWindow?.contentView?.layoutSubtreeIfNeeded()
        home.comeForward()
        let land = { [weak home] in home?.land(tab) }
        if let departure, let place = home.placeInList(of: tab) { TabFlight.start(departure, to: place) { _ = land() } } else { _ = land() }
        home.focusActiveSurface()
        home.rememberTabWindows()
    }

    /// The session goes off the screen, with every tab of it. Where they were
    /// has been written down.
    func closeTabWindows(of home: AppState) {
        home.isClosed = true
        for wc in tabWindows.filter({ $0.state.home === home }) {
            wc.state.answerDropAlert()
            wc.window.close()
        }
    }

    private func fadeIn(_ window: NSWindow) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        window.alphaValue = 0
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.14
            window.animator().alphaValue = 1
        }
    }

    // MARK: Commands

    @objc func moveTabToWindow(_ sender: Any?) {
        guard let state else { return }
        if let home = state.home, let tab = state.selectedTab { return bringBack(tab, to: home) }
        guard let tab = state.chosenTab else { return Sounds.play(.error) }
        if state.isAway(tab) { bringBack(tab, to: state) } else if moveOut(tab, of: state) == nil { Sounds.play(.error) }
    }
}

extension AppState {
    /// Not while some are still to open: they would be forgotten.
    func rememberTabWindows() {
        guard home == nil, !isQuick, away.values.allSatisfy({ $0.state != nil }) else { return }
        let out = tabs.compactMap { tab -> TabWindows.Out? in
            guard let state = away[tab.id]?.state else { return nil }
            return .init(panes: tab.paneTree.root.leaves().map(\.id.uuidString), frame: NSStringFromRect(state.restingFrame))
        }
        TabWindows.remember(out, of: sessionID)
    }
}
