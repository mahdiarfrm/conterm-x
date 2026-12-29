import AppKit
import CxCore
import SwiftUI

/// Splitting, arranging and closing the panes of the tab in front.
extension AppState {
    /// "site · Tab 2 · studio", as a notification says it.
    func place(of pane: Pane) -> String {
        let i = tabs.firstIndex { $0.paneTree.root.findLeaf(of: pane.id) != nil }
        let folder = pane.cwd.map(Elsewhere.folder)
        return [i.flatMap { tabs[$0].customTitle ? tabs[$0].title : nil } ?? folder, i.map { "Tab \($0 + 1)" }, MachineName.text(host(of: pane))]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// The session is kept by the window's machine, wherever the pane runs. The
    /// quick terminal has none to go to.
    func panePlace(_ pane: Pane) -> PanePlace? { isQuick ? nil : .init(pane: pane.id, session: sessionID.uuidString, host: host) }

    /// Bring an arbitrary pane forward from anywhere in the app: locate the owning window /
    /// tab, select + focus it, key the window, then claim the surface's first
    /// responder on the next turn.
    func jumpToPane(_ paneID: UUID) {
        guard let wc = (NSApp.delegate as? AppDelegate)?.windows.first(where: { wc in
            wc.state.tabs.contains { $0.paneTree.root.leaves().contains { $0.id == paneID } }
        }) else { return }
        guard let tab = wc.state.tabs.first(where: {
            $0.paneTree.root.leaves().contains { $0.id == paneID } }),
              let pane = tab.paneTree.root.leaves().first(where: { $0.id == paneID })
        else { return }
        wc.state.reveal(tab, pane)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The pane with this id in this window, if it still exists.
    func pane(id: UUID) -> Pane? {
        for tab in tabs {
            if let p = tab.paneTree.root.leaves().first(where: { $0.id == id }) { return p }
        }
        return nil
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

    func settleSplit(_ tab: Tab, _ done: Bool) {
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
                              type: pane.type, host: pane.host, streams: pane.streams.isEmpty ? nil : pane.streams)
        // The other pane is in another tab then, so this isn't the last one.
        if alone { closeTab(tab, exited: true) } else { _ = tab.paneTree.closePane(id: id) }
        adopt(to)
    }

    @discardableResult
    func toggleZoom() -> Bool {
        guard let tree = selectedTab?.paneTree else { return false }
        return setZoom(pane: tree.activePaneID)
    }

    /// ⌘W semantic: close just the active pane if the tab is split;
    /// otherwise close the whole tab.
    func closeActivePaneOrTab() {
        guard let tab = selectedTab else { return Sounds.play(.error) }
        closePane(tab: tab, paneID: tab.paneTree.activePaneID)
    }

    /// Close a specific pane (by id) in a specific tab. Used by ⌘W and
    /// by libghostty's close_surface_cb (shell exits via `exit`).
    /// Cascades to closing the tab if no panes remain; cascades to
    /// terminating the app if no tabs remain.
    func closePane(tab: Tab, paneID: UUID, exited: Bool = false) {
        // The window of a tab closes when there is nothing left to close in it,
        // and that ends no shell.
        if home != nil, !exited, tab.paneTree.root.isLeaf { ownWindow?.performClose(nil); return }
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
}
