import AppKit
import SwiftUI

/// A tab in a window of its own. The tab stays in the window it belongs to,
/// `home`, which goes on keeping the layout; the free window has a state that
/// shows the same `Tab` and leaves everything about the session to `home`.
extension AppState {
    /// A window a tab is out in. Without a state while it is still to open.
    struct Away { weak var state: AppState? }

    func isAway(_ tab: Tab) -> Bool { away[tab.id] != nil }

    var hasTabsOut: Bool { away.values.contains { $0.state != nil } }

    /// The tab in front is one that is out, seen from either window.
    var isOut: Bool { home != nil || chosenTab.map(isAway) == true }

    /// The state of the window that has the tab's terminals on screen.
    func shower(of tab: Tab) -> AppState { away[tab.id]?.state ?? self }

    /// The one that keeps the layout.
    var keeper: AppState { home ?? self }

    /// A session with one tab is a window by itself already.
    func canMoveOut(_ tab: Tab) -> Bool {
        home == nil && !isQuick && tabs.count > 1 && !isAway(tab) && tabs.contains { $0 === tab }
    }

    func comeForward() {
        guard let window = ownWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Shows a tab's terminals wherever they are, and not the page that stands
    /// in for them.
    func reveal(_ tab: Tab, _ pane: Pane? = nil) {
        if let home { return home.reveal(tab, pane) }
        let shower = shower(of: tab)
        if shower === self { select(tab.id) }
        if let pane { tab.paneTree.focus(pane) }
        shower.comeForward()
        // The pane mounts first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { shower.focusActiveSurface() }
    }

    /// To the next tab in the order of the bar, also from a window that shows
    /// one of them.
    func step(_ delta: Int) {
        let tabs = keeper.tabs
        guard tabs.count > 1, let at = tabs.firstIndex(where: { $0.id == selectedID }) else { return }
        select(tabs[((at + delta) % tabs.count + tabs.count) % tabs.count].id)
    }

    func isFrontWindow() -> Bool {
        (NSApp.delegate as? AppDelegate)?.frontTerminal?.state === self
    }

    /// Where the note about undoing it belongs: with the tab a pane was in.
    func wasClosedHere(_ closed: UndoClose.Closed) -> Bool {
        guard case .pane(_, let place) = closed.what, let near = place.sibling.leaves().first,
              let tab = keeper.tabs.first(where: { $0.paneTree.root.findLeaf(of: near.id) != nil }) else { return home == nil }
        return keeper.shower(of: tab) === self
    }

    // MARK: Out and back

    /// It has moved out: the window goes back to the tab it showed before, or
    /// to one beside it. When all are out, the page stays.
    func leaveBehind(_ tab: Tab) {
        guard selectedID == tab.id, let at = tabs.firstIndex(where: { $0 === tab }) else { return }
        let here = tabs.filter { !isAway($0) }
        guard let next = here.first(where: { $0.id == selectedBefore })
                ?? tabs[at...].first(where: { !isAway($0) }) ?? here.last else { return }
        selectedID = next.id
        focusActiveSurface()
    }

    /// Its terminals are to be shown here again.
    func takeBack(_ tab: Tab) {
        guard isAway(tab) else { return }
        away[tab.id] = nil
        selectedID = tab.id
    }

    /// Marks the tab for a moment as the one that has just come back.
    func land(_ tab: Tab) {
        landed = tab.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if self?.landed == tab.id { self?.landed = nil }
        }
    }

    /// Closes the windows of tabs that are no longer here. Later, as a tab that
    /// changes places is gone for a moment.
    func followTabs() {
        guard !away.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for (id, out) in away where !tabs.contains(where: { $0.id == id }) {
                away[id] = nil
                out.state?.ownWindow?.close()
            }
            // Out of sight it was only open for them.
            guard !hasTabsOut, !isClosed, let wc = (NSApp.delegate as? AppDelegate)?.controller(of: self), wc.isResting else { return }
            rememberTabWindows()
            wc.window.close()
        }
    }

    /// Where the tabs are listed, on the screen.
    var tabStrip: CGRect {
        guard let window = ownWindow, window.isVisible else { return .null }
        let f = window.frame
        guard prefs.tabOrientation == .horizontal else {
            return CGRect(x: f.minX, y: f.minY, width: prefs.sidebarWidth + 8, height: f.height)
        }
        let bar = GlassTabBar.topInset + Glass.bar
        return CGRect(x: f.minX, y: f.maxY - bar, width: f.width, height: bar)
    }

    /// A drag of the tab came to its end. `accepted`: on another tab or a group,
    /// which has given it its place. Dropped away from the bar it gets a window
    /// there; one that has a window takes it along, or goes back into the bar.
    func endedDrag(of tab: Tab, at point: CGPoint, accepted: Bool) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        let bar = keeper.tabStrip, inBar = accepted || !TabWindows.isPulledOut(point, of: bar)
        if let home {
            // Not while AppKit is still in the drag that began in this window.
            if inBar, bar.insetBy(dx: -40, dy: -40).contains(point) { DispatchQueue.main.async { app.bringBack(tab, to: home) } }
            else if !accepted { move(to: point) }
        } else if !inBar {
            if let out = away[tab.id]?.state { out.move(to: point); out.comeForward() }
            else { DispatchQueue.main.async { app.moveOut(tab, of: self, droppedAt: point) } }
        }
    }

    private func move(to point: CGPoint) {
        guard let window = ownWindow, !window.styleMask.contains(.fullScreen) else { return }
        window.setFrame(TabWindows.frame(window.frame.size, droppedAt: point, from: window.frame, screens: NSScreen.screens.map(\.visibleFrame)), display: true)
    }
}
