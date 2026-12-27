import AppKit
import Combine
import CxCore

/// How many agents wait for you, on the Dock icon and beside the X in the menu
/// bar: those in windows, and those in sessions that no window shows.
@MainActor
final class WaitingAgents {
    static let shared = WaitingAgents()
    private(set) var count = 0
    private var showsBadge = false
    private var watch: AnyCancellable?

    func follow(_ prefs: Preferences) {
        watch = prefs.$dockBadge.removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated {
                self?.showsBadge = on
                self?.show()
            }
        }
    }

    /// Called as agents start, stop and ask, and as sessions come and go.
    func refresh() {
        NeedsYou.shared.refresh()
        let shown = ((NSApp?.delegate as? AppDelegate)?.windows ?? [])
            .flatMap(\.state.tabs).flatMap { $0.paneTree.root.leaves() }
        let n = Self.count(shown: shown.map { ($0.id.uuidString, $0.agent.phase == .attention) },
                           others: DetachedSessions.shared.allPanes,
                           closed: Set(UndoClose.waiting.keys.map(\.uuidString)))
        guard n != count else { return }
        count = n
        show()
    }

    private func show() {
        NSApp?.dockTile.badgeLabel = showsBadge && count > 0 ? "\(count)" : nil
        MenuBarItem.shared.refresh()
    }

    /// A window knows its own panes sooner than the servers' lists, which have
    /// them too. A tab that was just closed, and can be brought back, asks for nothing.
    nonisolated static func count(shown: [(id: String, waits: Bool)], others: [Cx.PaneInfo], closed: Set<String>) -> Int {
        let known = closed.union(shown.map(\.id))
        let hidden = Set(others.filter { $0.agent?.phase == .attention }.map(\.id)).subtracting(known)
        return shown.filter(\.waits).count + hidden.count
    }
}
