import CxCore
import AppKit

/// A tab that no window here shows, as far as its server tells: what the
/// overview has of it in place of a picture.
struct FarTab: Identifiable {
    /// Its first pane, which no other tab has.
    let id: UUID
    let session: Cx.SessionInfo
    let name: String
    /// The one that is looked at: an agent's, before the rest.
    let pane: Cx.PaneInfo?
    let panes: Int
}

/// What the servers have for the overview: the tabs of the sessions no window
/// here shows, and the text on their screens. Asked for when it opens.
@MainActor
final class Elsewhere: ObservableObject {
    static let shared = Elsewhere()
    /// By session: the panes of each of its tabs, with the name one was given.
    @Published private(set) var tabs: [String: [(name: String?, panes: [String])]] = [:]
    @Published private(set) var texts: [String: String] = [:]
    private var asked: Set<String> = []

    func look() {
        asked = []
        // Of what is still there; the rest would add up.
        let sessions = DetachedSessions.shared.machines.flatMap(\.sessions)
        let panes = Set(sessions.flatMap(\.panes)), known = Set(sessions.map(\.id))
        texts = texts.filter { panes.contains($0.key) }
        tabs = tabs.filter { known.contains($0.key) }
        DetachedSessions.shared.refresh()
        fetch()
    }

    /// The records of sessions with more than one tab, and every screen. Each
    /// only once while the overview is open.
    func fetch() {
        for m in DetachedSessions.shared.machines where m.error == nil {
            let sessions = m.sessions.filter { !Self.isShown($0) && asked.insert($0.id).inserted }
            guard !sessions.isEmpty else { continue }
            let several = sessions.filter { $0.tabs > 1 }.map(\.id)
            let panes = sessions.flatMap(\.panes)
            let work: @Sendable (Int32) throws -> (records: [Cx.SessionInfo], texts: [String: String]) = { fd in
                var records: [Cx.SessionInfo] = [], texts: [String: String] = [:]
                for id in several { records += try CxSocket.call(fd, .init(op: .session, id: id)).sessions ?? [] }
                for id in panes { texts[id] = try CxSocket.call(fd, Self.screen(of: id)).text.map(Self.end) }
                return (records, texts)
            }
            let take: @MainActor ((records: [Cx.SessionInfo], texts: [String: String])?) -> Void = { [self] r in
                guard let r else { return }
                for s in r.records { tabs[s.id] = Self.tabs(of: s) }
                texts.merge(r.texts) { $1 }
            }
            if let host = m.host { RemoteHosts.shared.ask(host, work) { take(try? $0.get()) } }
            else { CxServer.ask(work, then: take) }
        }
    }

    private nonisolated static func screen(of pane: String) -> Cx.Request {
        var r = Cx.Request(op: .read, id: pane)
        r.lines = 60
        return r
    }

    static func isShown(_ s: Cx.SessionInfo) -> Bool {
        (NSApp.delegate as? AppDelegate)?.windows.contains { $0.state.sessionID.uuidString == s.id && $0.state.host == s.host } == true
    }

    /// What fits on a card: the last lines with something on them.
    nonisolated static func end(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.prefix(160) }
        while lines.last?.allSatisfy(\.isWhitespace) == true { lines.removeLast() }
        return lines.suffix(40).joined(separator: "\n")
    }

    private static func tabs(of s: Cx.SessionInfo) -> [(name: String?, panes: [String])]? {
        SessionStore.window(from: s)?.tabs.map { t in
            (t.customTitle && !t.title.isEmpty ? t.title : nil, t.tree?.orderedPanes ?? [])
        }
    }

    func tabs(of s: Cx.SessionInfo) -> [FarTab] {
        let split = tabs[s.id].flatMap { $0.contains { !$0.panes.isEmpty } ? $0 : nil } ?? [(nil, s.panes)]
        return split.compactMap { name, ids in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return nil }
            let known = ids.compactMap { DetachedSessions.shared.pane($0, on: s.host) }
            let first = Self.foremost(known)
            return FarTab(id: id, session: s, name: name ?? first.map(Self.about) ?? s.name, pane: first, panes: ids.count)
        }
    }

    /// An agent that waits, then any agent, then what runs, then the first.
    nonisolated static func foremost(_ panes: [Cx.PaneInfo]) -> Cx.PaneInfo? {
        panes.first { $0.agent?.phase == .attention } ?? panes.first { $0.agent != nil }
            ?? panes.first { $0.running == true } ?? panes.first
    }

    /// What the agent in it was asked for.
    nonisolated static func topic(of p: Cx.PaneInfo) -> String? {
        guard p.agent != nil, let title = p.title else { return nil }
        let topic: String? = if case .some(let t) = AgentTopic.inTitle(title) { t } else { title }
        return topic.flatMap { ["claude", "claude code"].contains($0.lowercased()) ? nil : $0 }
    }

    /// What a shell is about: its agent's chat, the program in it or its folder.
    nonisolated static func about(_ p: Cx.PaneInfo) -> String {
        if let label = p.label, !label.isEmpty { return label }
        let folder = p.cwd.map(folder)
        if p.agent != nil, p.title != nil {
            if let topic = topic(of: p) { return topic }
        } else if p.agent == nil, p.running == true, let command = p.command, let name = Running.name(of: command) {
            return name
        }
        return folder ?? p.title ?? "Shell"
    }

    /// Its home folder goes by the user's name on any machine, which says little.
    nonisolated static func folder(_ path: String) -> String {
        let parts = path.split(separator: "/")
        if parts == ["root"] || parts.count == 2 && ["Users", "home"].contains(parts[0]) { return "~" }
        return parts.last.map(String.init) ?? "/"
    }

    /// What to call a session nobody named.
    nonisolated static func title(of s: Cx.SessionInfo, _ panes: [Cx.PaneInfo]) -> String {
        guard let first = foremost(panes) else { return s.title }
        return about(first) + (s.tabs > 1 ? " and \(s.tabs - 1) more" : "")
    }
}

extension SessionStore.PaneTreeSnapshot {
    /// As they stand, the first at the top left.
    var orderedPanes: [String] {
        switch self {
        case .leaf(_, _, _, let id, _, _): [id].compactMap { $0 }
        case .split(_, _, let a, let b): a.orderedPanes + b.orderedPanes
        }
    }
}
