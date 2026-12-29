import AppKit
import CxCore
import SwiftUI

/// The agents of every session on every machine, whether a window shows them or
/// not: who waits for an answer and what it asks, and who is at work.
@MainActor
final class NeedsYou: ObservableObject {
    static let shared = NeedsYou()

    struct Agent: Identifiable, Equatable {
        let place: PanePlace
        let tool: AgentTool
        /// What it was asked for, or else its name.
        let about: String
        /// Its session, and its machine when that is another.
        let whereabouts: String
        /// When it was found waiting.
        var since = Date.distantPast
        var id: UUID { place.pane }
    }

    enum Answer: Equatable { case sending, sent, changed, failed }

    /// Who began to wait last comes first, as in the list of all that happened.
    @Published private(set) var waiting: [Agent] = []
    @Published private(set) var working: [Agent] = []
    @Published private(set) var questions: [UUID: AgentQuestion] = [:]
    @Published private(set) var answers: [UUID: Answer] = [:]
    private var order: [UUID] = [], since: [UUID: (date: Date, host: String?)] = [:]
    private var reader: Task<Void, Never>?

    /// Called as agents start, stop and ask, and as sessions come and go.
    func refresh() {
        let app = NSApp?.delegate as? AppDelegate
        var waits: [Agent] = [], works: [Agent] = [], known = Set(UndoClose.waiting.keys)
        // A window knows its own panes sooner than the servers' lists, which have them too.
        for wc in app?.windows ?? [] {
            for tab in wc.state.tabs {
                for pane in tab.paneTree.root.leaves() {
                    known.insert(pane.id)
                    let phase = pane.agent.phase
                    guard phase == .attention || phase == .working else { continue }
                    let session = wc.state.sessionLabel ?? TabName(tab, pane: pane).place ?? ""
                    let agent = Agent(place: .init(pane: pane.id, session: wc.state.sessionID.uuidString, host: wc.state.host),
                                      tool: pane.agent.tool, about: pane.agentTopic ?? pane.agent.tool.displayName,
                                      whereabouts: Self.whereabouts(session, wc.state.host))
                    if phase == .attention { waits.append(agent) } else { works.append(agent) }
                }
            }
        }
        for a in DetachedSessions.shared.agents where !known.contains(a.place.pane) {
            let agent = Agent(place: a.place, tool: a.status.tool, about: a.topic ?? a.status.tool.displayName, whereabouts: Self.whereabouts(a.session, a.place.host))
            switch a.status.phase {
            case .attention: waits.append(agent)
            case .working: works.append(agent)
            default: break
            }
        }
        // A machine known by two names has its panes twice.
        var once = Set<UUID>()
        waits.removeAll { !once.insert($0.id).inserted }
        works.removeAll { !once.insert($0.id).inserted }
        let silent = Set(RemoteHosts.shared.hosts.filter { $0.value.error != nil }.keys)
        let now = Date(), new = waits.filter { since[$0.id] == nil }
        // One on a machine that can't be reached for a while doesn't begin anew.
        since = since.filter { id, s in waits.contains { $0.id == id } || s.host.map(silent.contains) == true }
        for a in waits { since[a.id] = since[a.id] ?? (now, a.place.host) }
        for i in waits.indices { waits[i].since = since[waits[i].id]?.date ?? now }
        order = Self.ordered(waits.map(\.id), before: order)
        waits.sort { a, b in a.since != b.since ? a.since > b.since : order.firstIndex(of: a.id)! < order.firstIndex(of: b.id)! }
        if waits != waiting || works != working {
            withMotion { waiting = waits; working = works }
        }
        let ids = Set(waits.map(\.id))
        News.shared.found(waiting: new)
        News.shared.settle(known: known.subtracting(UndoClose.waiting.keys).union(DetachedSessions.shared.allPanes.compactMap { UUID(uuidString: $0.id) }),
                           waits: ids, works: Set(works.map(\.id)), silent: silent)
        if questions.keys.contains(where: { !ids.contains($0) }) { questions = questions.filter { ids.contains($0.key) } }
        if answers.keys.contains(where: { !ids.contains($0) }) { answers = answers.filter { ids.contains($0.key) } }
        read()
    }

    /// Who was there keeps its place after those that are new.
    nonisolated static func ordered(_ now: [UUID], before: [UUID]) -> [UUID] {
        now.filter { !before.contains($0) } + before.filter(now.contains)
    }

    nonisolated static func whereabouts(_ session: String, _ host: String?) -> String {
        [session, host.map(CxRemote.display)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func withMotion(_ change: () -> Void) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { change() } else { withAnimation(Theme.Spring.snappy, change) }
    }

    // MARK: Questions

    /// An agent says that it waits before its question is drawn, and may ask the
    /// next one without a word in between. So the screens of those that wait are
    /// read soon, and then now and then while the app is in front.
    private func read() {
        guard !waiting.isEmpty else { reader?.cancel(); reader = nil; return }
        guard reader == nil else { return }
        reader = Task { [weak self] in
            var turn = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: turn < 3 ? .milliseconds(400) : .seconds(4))
                guard let self, !Task.isCancelled else { return }
                // One that began to wait since then is looked at soon as well.
                if self.waiting.contains(where: { self.questions[$0.id] == nil }) { turn = min(turn, 12) }
                if turn < 12 || NSApp.isActive { self.readScreens() }
                turn += 1
            }
        }
    }

    private func readScreens() {
        for (host, agents) in Dictionary(grouping: waiting, by: \.place.host) {
            // An agent inside an editor is asked for its question there.
            let own = agents.compactMap { a in EditorHost.text(of: a.id).map { (a.id, AgentQuestion(screen: $0)) } }
            let ids = agents.map(\.id).filter { id in !own.contains { $0.0 == id } }
            ask(host, { fd in
                try CxSocket.calls(fd, ids.map { Self.screen($0, asIs: true) }).map { $0.text.flatMap(AgentQuestion.init(screen:)) }
            }) { [weak self] found in
                guard let self, let found else { return }
                var now = self.questions
                for (id, q) in own + zip(ids, found) where self.waiting.contains(where: { $0.id == id }) && self.answers[id] != .sending { now[id] = q }
                if now != self.questions { self.withMotion { self.questions = now } }
            }
        }
    }

    /// Chooses an answer in the agent's own list. Nothing is confirmed unless the
    /// question is still the one that was shown and its cursor is on the answer.
    func answer(_ agent: Agent, _ option: Int) {
        guard let asked = questions[agent.id], asked.options.indices.contains(option), answers[agent.id] != .sending else { return }
        let id = agent.id
        answers[id] = .sending
        ask(agent.place.host, { fd in
            try Self.choose(option, of: asked, look: { try CxSocket.call(fd, Self.screen(id)).text.flatMap(AgentQuestion.init(screen:)) }) { keys in
                var r = Cx.Request(op: .send, id: id.uuidString)
                r.text = keys
                _ = try CxSocket.call(fd, r)
            }
        }) { [weak self] done in
            guard let self else { return }
            answers[id] = done == nil ? .failed : done == true ? .sent : .changed
            if done != true { readScreens() }
            // Still waiting by then, it asks something else.
            Task {
                try? await Task.sleep(for: .seconds(3))
                self.answers[id] = nil
            }
        }
    }

    /// Moves the cursor in the list and looks where it is before Return.
    nonisolated static func choose(_ option: Int, of asked: AgentQuestion, pause: TimeInterval = 0.08,
                                   look: () throws -> AgentQuestion?, type: (String) throws -> Void) throws -> Bool {
        guard let first = try look(), first.isSame(as: asked) else { return false }
        for key in first.keys(to: option).dropLast() {
            try type(key)
            Thread.sleep(forTimeInterval: pause)
        }
        for _ in 0..<8 {
            guard let q = try look(), q.isSame(as: asked) else { return false }
            if q.marked == option { try type("\r"); return true }
            Thread.sleep(forTimeInterval: pause)
        }
        return false
    }

    /// `asIs`: at once, so that several come back in the order they were asked for.
    private nonisolated static func screen(_ pane: UUID, asIs: Bool = false) -> Cx.Request {
        var r = Cx.Request(op: .read, id: pane.uuidString)
        r.lines = 60
        if asIs { r.asIs = true }
        return r
    }

    private func ask<T: Sendable>(_ host: String?, _ work: @escaping @Sendable (Int32) throws -> T, then: @escaping @MainActor (T?) -> Void) {
        if let host { RemoteHosts.shared.ask(host, now: true, work) { then(try? $0.get()) } } else { CxServer.ask(work, then: then) }
    }
}
