import AppKit
import CxCore
import SwiftUI

/// The find bar.
extension AppState {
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
        if pane?.content?.find() == true { return }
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

    func dismissSearchBar() {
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
}
