import AppKit
import CxCore
import SwiftUI

/// Opening, closing, choosing and naming tabs.
extension AppState {
    @discardableResult
    func addTab(title: String? = nil, beside: Tab? = nil) -> Tab {
        // A window for one tab stays one: the new tab is the session's.
        if let home { home.comeForward(); return home.addTab(title: title, beside: chosenTab) }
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
        let before = (beside ?? chosenTab)?.paneTree.activePane, inheritedCwd = inherits ? before?.cwd : nil
        clog("conterm: addTab inheritedCwd=\(inheritedCwd ?? "<nil>")")
        let tab = Tab(indexLabel: "Terminal \(n)", customTitle: title)
        if let firstPane = tab.paneTree.root.leaves().first {
            firstPane.surfaceContext = .tab
            firstPane.startingDir = inheritedCwd
            // Not a folder of a machine that somebody went on to from there.
            if let inheritedCwd, before?.awayHost == nil { firstPane.cwd = inheritedCwd }
        }
        withAnimation(Theme.Spring.crisp) {
            tabs.append(tab)
            selectedID = tab.id
        }
        Sounds.play(.tabAdd, at: tabs.count - 1)
        focusActiveSurface()
        return tab
    }

    /// Open a new tab and run `command` in its first pane. The command
    /// is sent once the pane's surface mounts (retry-poll, same as the
    /// palette's run-in-new-tab).
    @discardableResult
    func openTabRunning(command: String, title: String? = nil,
                        in dir: String? = nil) -> Tab {
        if let home { home.comeForward(); return home.openTabRunning(command: command, title: title, in: dir) }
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
        Sounds.play(.tabAdd, at: tabs.count - 1)
        focusActiveSurface()
        if let pane = tab.paneTree.activePane {
            Self.sendWhenMounted(pane, command: command)
        }
        return tab
    }

    /// Where its panes are and what was done in them, as far as the lists of their servers say.
    func learnDeeds() {
        for pane in tabs.flatMap({ $0.paneTree.root.leaves() }) where pane.type == nil {
            let host = host(of: pane), lists = DetachedSessions.shared
            guard let info = lists.pane(pane.id.uuidString, on: host), let listed = lists.listed(on: host) else { continue }
            let isElsewhere = pane.hear(info.site, on: host, listed: listed)
            if pane.hear(deedIn: info, listed: listed) || isElsewhere { renamed(pane) }
        }
    }

    /// Its tab doesn't hear of that by itself, and is as wide as its name.
    func renamed(_ pane: Pane) {
        tabs.first { $0.paneTree.root.findLeaf(of: pane.id) != nil }?.objectWillChange.send()
    }

    /// Type a command into a pane as soon as its surface mounts
    /// (retry-poll — surfaces attach a few runloop ticks after the
    /// pane exists).
    static func sendWhenMounted(_ pane: Pane, command: String,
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
    static func clearTrustFlagWhenAnswered(_ pane: Pane, dir: String,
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
        if let home { return home.closeTab(tab, exited: exited) }
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        // With its last tab the session ends, and the window goes back to the
        // one before. Whatever asks does so before any teardown: a no must not
        // leave a half-emptied window.
        if tabs.count == 1 {
            let app = NSApp.delegate as? AppDelegate, wc = app?.controller(of: self)
            if exited {
                closeOutcome = .exited
                if let app, let wc, app.goBack(from: wc) { return }
                ownWindow?.close()
            } else if CxServer.toolPath != nil, wc != nil {
                askToEndSession()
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
        for pane in tab.paneTree.root.leaves() { pane.content?.close() }
        if !exited { undoClose.keep(.tab(tab, index: idx)) }
        CxServer.layoutChanged()
        Sounds.play(.tabRemove, at: idx)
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

    func select(_ id: UUID) {
        if let home {
            guard id != selectedID else { return focusActiveSurface() }
            if let tab = home.tabs.first(where: { $0.id == id }) { home.reveal(tab) }
            return
        }
        let changed = id != selectedID
        withAnimation(Theme.Spring.snappy) {
            selectedID = id
        }
        focusActiveSurface()
        if changed { Sounds.play(.tabSwitch, at: tabs.firstIndex { $0.id == id } ?? 0) }
    }

    /// Jump to a tab by its 1-based index. No-op when out of range. Hooked
    /// up to ⌘1..⌘9 in the AppDelegate event monitor.
    func selectTab(index: Int) {
        let tabs = keeper.tabs
        guard index >= 1, index <= tabs.count else { return }
        select(tabs[index - 1].id)
    }

    func renameTab(_ tab: Tab, to name: String) {
        tab.title = name.isEmpty ? tab.indexLabel : name
        tab.customTitle = !name.isEmpty
        CxServer.layoutChanged()
    }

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

    func beginRenameSession(_ target: SessionRename? = nil) {
        renameSession = target ?? SessionRename(id: sessionID.uuidString, label: keeper.sessionLabel,
                                                title: chosenTab.map { TabName($0).main } ?? "Session")
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func commitRenameSession(_ name: String) {
        if let target = renameSession {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            (NSApp.delegate as? AppDelegate)?.sessions.label(target.id, trimmed.isEmpty ? nil : trimmed)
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
        if let t = renameTarget {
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

    /// Puts back the tab or pane closed last, its shell still running. False
    /// when there is none left to put back.
    @discardableResult
    func reopenClosed() -> Bool {
        if let home { return home.reopenClosed() }
        if let session = ClosedSessions.shared.closed.last, session.at > undoClose.closed.last?.at ?? .distantPast {
            return (NSApp.delegate as? AppDelegate)?.reopenClosedSession(instead: tookPlaceOf == session.id ? self : nil) ?? false
        }
        guard let closed = undoClose.takeLast() else { return false }
        for pane in closed.panes {
            // Its old terminal is freed. A new one attaches to the same shell.
            pane.content = nil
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
                if isAway(tab) { reveal(tab) } else { select(tab.id) }
                refreshAfterRelayout(tab)
            } else {
                let tab = Tab(indexLabel: "Terminal \(tabs.count + 1)", customTitle: nil)
                tab.paneTree = PaneTree(root: PaneNode(kind: .leaf(pane)), active: pane.id)
                show(tab, at: tabs.count)
            }
        }
        CxServer.layoutChanged()
        Sounds.play(.tabAdd, at: tabs.count - 1)
        focusActiveSurface()
        AgentCenter.shared.noteAgentActivity()
        return true
    }

    func show(_ tab: Tab, at index: Int) {
        withAnimation(Theme.Spring.crisp) {
            tabs.insert(tab, at: min(index, tabs.count))
            selectedID = tab.id
        }
    }
}
