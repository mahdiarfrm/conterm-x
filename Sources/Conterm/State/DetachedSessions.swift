import AppKit
import CxCore

/// The sessions the server holds that no window of this app shows: windows
/// closed with their shells left running, and shells whose session was lost.
/// Read when the palette lists them, not watched.
@MainActor
final class DetachedSessions: ObservableObject {
    static let shared = DetachedSessions()
    @Published private(set) var rows: [Cx.SessionInfo] = []

    /// Sessions this app let go of a moment ago. A closed window's surfaces
    /// are freed a couple of seconds later, and until then the server still
    /// counts them as someone looking.
    private var released: [String: Date] = [:]
    func noteReleased(_ id: String) { released[id] = Date() }

    func refresh() {
        let states = (NSApp.delegate as? AppDelegate)?.windows.map(\.state) ?? []
        rows = Self.rows(sessions: CxServer.sessions() ?? [], panes: CxServer.panes() ?? [],
                         shownSessions: Set(states.map(\.sessionID.uuidString)),
                         shownPanes: Set(states.flatMap(\.tabs)
                            .flatMap { $0.paneTree.root.leaves() }.map(\.id.uuidString)))
        released = released.filter { $0.value.timeIntervalSinceNow > -5 }
        for i in rows.indices where released[rows[i].id] != nil { rows[i].attached = 0 }
    }

    static func rows(sessions: [Cx.SessionInfo], panes: [Cx.PaneInfo],
                     shownSessions: Set<String>, shownPanes: Set<String>) -> [Cx.SessionInfo] {
        let recorded = Set(sessions.flatMap(\.panes))
        // A shell with no record would otherwise run on unseen. Attached ones
        // are in use somewhere, and only a UUID can become a pane here.
        let loose = panes.filter {
            !$0.attached && !recorded.contains($0.id) && !shownPanes.contains($0.id)
                && UUID(uuidString: $0.id) != nil
        }.map { p in
            var s = Cx.SessionInfo(id: p.id, label: nil, title: p.title ?? "Shell", cwd: p.cwd, tabs: 1,
                                   panes: [p.id], open: false, updated: p.created)
            s.live = 1
            s.attached = 0
            return s
        }
        return sessions.filter { !shownSessions.contains($0.id) } + loose
    }

    static func matches(_ s: Cx.SessionInfo, _ query: String) -> Bool {
        query.isEmpty || [s.name, s.title, s.cwd ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// "3 tabs · 5 shells", or what is left of it.
    static func size(_ s: Cx.SessionInfo) -> String {
        let live = s.live ?? 0
        let shells = live == 0 ? "not running"
            : live < s.panes.count ? "\(live) of \(s.panes.count) shells running"
            : live == 1 ? "1 shell" : "\(live) shells"
        return [s.tabs > 1 ? "\(s.tabs) tabs" : nil, shells].compactMap { $0 }.joined(separator: " · ")
    }

    /// Its size, led by the agent in it.
    static func summary(_ s: Cx.SessionInfo) -> String {
        let agent = s.agent.map { a in
            let name = AgentTool(rawValue: a.tool)?.displayName ?? AgentTool.generic.displayName
            switch a.phase {
            case .attention: return "\(name) needs you"
            case .working: return "\(name) is working"
            case .ready: return "\(name) is ready"
            }
        }
        return [agent, size(s)].compactMap { $0 }.joined(separator: " · ")
    }
}
