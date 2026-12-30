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
    let panes: [String]
    /// How they are arranged, if its record says so.
    let tree: SessionStore.PaneTreeSnapshot?
}

extension FarTab {
    /// All its card shows, for VoiceOver.
    @MainActor
    var spoken: String {
        var said = [name]
        if let label = session.label, label != name { said.append(label) }
        if panes.count > 1 { said.append("\(panes.count) panes") }
        if let agent = pane?.agent {
            let who = (AgentTool(rawValue: agent.tool) ?? .generic).displayName
            let doing = switch agent.phase {
            case .attention: "needs you"
            case .working: "is working"
            case .ready: "is ready"
            }
            said.append("\(who) \(doing)")
        }
        if let host = session.host { said.append("on " + MachineName.text(host)) }
        return said.joined(separator: ", ")
    }

    /// Where each pane is, as `PaneMap` has it for the tabs of a window.
    static func tiles(_ node: SessionStore.PaneTreeSnapshot, in rect: CGRect, gap: CGFloat) -> [(String, CGRect)] {
        switch node {
        case .leaf(_, _, _, let id, _, _): return id.map { [($0, rect)] } ?? []
        case .split(let axis, let fraction, let first, let second):
            let f = CGFloat(max(0.18, min(0.82, fraction))), isAcross = axis == "horizontal"
            let long = (isAcross ? rect.width : rect.height) - gap, at = (long * f).rounded()
            let (a, b) = rect.divided(atDistance: at, from: isAcross ? .minXEdge : .minYEdge)
            let rest = isAcross ? b.divided(atDistance: gap, from: .minXEdge).remainder : b.divided(atDistance: gap, from: .minYEdge).remainder
            return tiles(first, in: a, gap: gap) + tiles(second, in: rest, gap: gap)
        }
    }
}

/// What the servers have for the overview: the tabs of the sessions no window
/// here shows, and the text on their screens. Asked for when it opens.
@MainActor
final class Elsewhere: ObservableObject {
    static let shared = Elsewhere()
    /// By session: the panes of each of its tabs, with the name one was given.
    @Published private(set) var tabs: [String: [(name: String?, tree: SessionStore.PaneTreeSnapshot?)]] = [:]
    @Published private(set) var texts: [String: String] = [:]
    /// By session: the first pane of the tab that is worked in.
    private var used: [String: String] = [:]
    /// The state in which each session was last asked for.
    private var asked: [String: String] = [:]

    /// What the window that asks is coloured with.
    private(set) var theme: ThemeCatalog.Theme?

    func look(for state: AppState, shown: Bool = false) {
        theme = ThemeCatalog.theme(state.theme.shown ?? ThemeCatalog.themeInEffect())
        asked = [:]
        // Of what is still there; the rest would add up.
        let sessions = DetachedSessions.shared.machines.flatMap(\.sessions)
        let panes = Set(sessions.flatMap(\.panes)), known = Set(sessions.map(\.id))
        texts = texts.filter { panes.contains($0.key) }
        tabs = tabs.filter { known.contains($0.key) }
        used = used.filter { known.contains($0.key) }
        DetachedSessions.shared.refresh()
        fetch(shown: shown)
    }

    /// The sessions nothing is known of yet, for the first look at them to find
    /// something. On another machine asking takes a while.
    func fetchNew() {
        if DetachedSessions.shared.machines.contains(where: { m in m.error == nil && m.sessions.contains { asked[$0.id] == nil } }) { fetch(shown: true, onlyNew: true) }
    }

    /// The records of sessions with more than one pane, and every screen, of
    /// those where something changed since they were asked for.
    /// `shown`: also of the sessions in windows here.
    func fetch(shown: Bool = false, onlyNew: Bool = false) {
        for m in DetachedSessions.shared.machines where m.error == nil {
            let sessions = m.sessions.filter { (shown || !Self.isShown($0)) && !(onlyNew && asked[$0.id] != nil) && asked.updateValue(state(of: $0), forKey: $0.id) != state(of: $0) }
            guard !sessions.isEmpty else { continue }
            let several = sessions.filter { $0.panes.count > 1 }.map(\.id)
            let own = Dictionary(sessions.flatMap(\.panes).compactMap { id in UUID(uuidString: id).flatMap(EditorHost.text).map { (id, Self.end($0)) } }) { a, _ in a }
            let panes = sessions.flatMap(\.panes).filter { own[$0] == nil }
            // A terminal answers at once, so its answers come in order. Another block
            // may take its time, and is asked by itself.
            let slow = Set(panes.filter { DetachedSessions.shared.pane($0, on: m.host)?.type != nil })
            let quick = panes.filter { !slow.contains($0) }
            let work: @Sendable (Int32) throws -> (records: [Cx.SessionInfo], texts: [String: String]) = { fd in
                let r = try CxSocket.calls(fd, several.map { .init(op: .session, id: $0) } + quick.map(Self.screen))
                var texts: [String: String] = [:]
                for (id, reply) in zip(quick, r.dropFirst(several.count)) { texts[id] = reply.text.map(Self.end) }
                for id in slow {
                    // That one block doesn't answer says nothing of the machine. Its
                    // answer may still come and would be taken for the next one's, so
                    // nothing more is asked on this connection.
                    guard let r = try? CxSocket.call(fd, Self.screen(of: id)) else { shutdown(fd, SHUT_RDWR); break }
                    texts[id] = r.text.map(Self.end)
                }
                return (r.prefix(several.count).flatMap { $0.sessions ?? [] }, texts)
            }
            let take: @MainActor ((records: [Cx.SessionInfo], texts: [String: String])?) -> Void = { [self] r in
                guard let r else { return sessions.forEach { asked[$0.id] = nil } }
                for s in r.records { take(s) }
                // Most are as they were, and every picture hangs on this.
                let new = r.texts.merging(own) { $1 }.filter { texts[$0.key] != $0.value }
                if !new.isEmpty { texts.merge(new) { $1 } }
            }
            if let host = m.host { RemoteHosts.shared.ask(host, work) { take(try? $0.get()) } }
            else { CxServer.ask(work, then: take) }
        }
    }

    private func state(of s: Cx.SessionInfo) -> String {
        s.panes.map { id in id + String(DetachedSessions.shared.pane(id, on: s.host)?.changed ?? 0) }.joined() + "\(s.revision ?? 0)"
    }

    private nonisolated static func screen(of pane: String) -> Cx.Request {
        var r = Cx.Request(op: .read, id: pane)
        r.lines = 60
        r.on = true
        r.asIs = true
        return r
    }

    static func isShown(_ s: Cx.SessionInfo) -> Bool {
        (NSApp.delegate as? AppDelegate)?.windows.contains { $0.state.sessionID.uuidString == s.id && $0.state.host == s.host } == true
    }

    /// What fits on a card: the last lines with something on them.
    nonisolated static func end(_ text: String) -> String {
        // More than any screen has: it would only keep the app from drawing.
        guard text.utf8.count < 1 << 19 else { return "" }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        while lines.last?.allSatisfy(\.isWhitespace) == true { lines.removeLast() }
        return lines.suffix(60).joined(separator: "\n")
    }

    private func take(_ s: Cx.SessionInfo) {
        guard let window = SessionStore.window(from: s) else { return tabs[s.id] = nil }
        tabs[s.id] = window.tabs.map { t in (t.customTitle && !t.title.isEmpty ? t.title : nil, t.tree) }
        used[s.id] = window.tabs.indices.contains(window.selectedIndex) ? window.tabs[window.selectedIndex].tree?.orderedPanes.first : nil
    }

    /// The tab a session opens with: the one with `pane`, or that was worked in last.
    func opening(_ s: Cx.SessionInfo, at pane: UUID? = nil) -> FarTab? {
        let all = tabs(of: s)
        return pane.flatMap { p in all.first { $0.panes.contains(p.uuidString) } } ?? all.first { $0.id.uuidString == used[s.id] } ?? all.first
    }

    func tabs(of s: Cx.SessionInfo) -> [FarTab] {
        let split = tabs[s.id].flatMap { $0.contains { $0.tree?.orderedPanes.isEmpty == false } ? $0 : nil } ?? [(nil, nil)]
        return split.compactMap { name, tree in
            let ids = tree?.orderedPanes ?? s.panes
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return nil }
            let known = ids.compactMap { DetachedSessions.shared.pane($0, on: s.host) }
            let first = Self.foremost(known)
            return FarTab(id: id, session: s, name: name ?? first.map(Self.about) ?? s.name, pane: first, panes: ids, tree: tree)
        }
    }

    /// An agent that waits, then any agent, then what runs, then the first.
    nonisolated static func foremost(_ panes: [Cx.PaneInfo]) -> Cx.PaneInfo? {
        panes.first { $0.agent?.phase == .attention } ?? panes.first { $0.agent != nil }
            ?? panes.first { $0.running == true } ?? panes.first
    }

    /// What the agent in it was asked for.
    nonisolated static func topic(of p: Cx.PaneInfo) -> String? {
        guard let agent = p.agent, let title = p.title else { return nil }
        let tool = AgentTool(rawValue: agent.tool) ?? .generic
        if case .some(let topic) = AgentTopic.inTitle(title, of: tool, startedWith: p.command) { return topic }
        return tool == .claude ? nil : title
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
