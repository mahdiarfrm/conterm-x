import CxCore
import Foundation
import Testing
@testable import ContermX

@MainActor
@Suite struct DetachedSessionsTests {
    private func pane(_ id: String, attached: Bool = false) -> Cx.PaneInfo {
        .init(id: id, pid: 1, size: .init(cols: 80, rows: 24), attached: attached, cwd: "/tmp", title: nil, created: Date())
    }
    private func session(_ id: String, _ panes: [String], tabs: Int = 1, live: Int? = nil) -> Cx.SessionInfo {
        var s = Cx.SessionInfo(id: id, label: nil, title: "work", cwd: "/srv/app", tabs: tabs, panes: panes, open: false)
        s.live = live
        return s
    }

    @Test func listsWhatNoWindowShows() {
        let ids = (0..<6).map { _ in UUID().uuidString }
        let rows = DetachedSessions.rows(
            sessions: [session("shown", [ids[0]]), session("away", [ids[1]])],
            panes: [pane(ids[0], attached: true), pane(ids[1]), pane(ids[2]), pane(ids[3], attached: true),
                    pane(ids[4]), pane("by-hand")],
            shownSessions: ["shown"], shownPanes: [ids[4]])
        // The recorded session, then the one shell nothing accounts for.
        #expect(rows.map(\.id) == ["away", ids[2]])
        #expect(rows.last?.panes == [ids[2]] && rows.last?.live == 1)
    }

    /// The window's own stays: it may only just have begun.
    @Test func aWindowListsWhatRuns() {
        let all = [session("works", ["a"], live: 1), session("ended", ["b"], live: 0), session("unknown", ["c"]), session("mine", ["d"], live: 0)]
        #expect(DetachedSessions.listed(all, showing: "mine").map(\.id) == ["mine", "works"])
    }

    @Test func sessionsAreListedByMachine() {
        var far = session("b", ["p"]); far.label = "web"
        let all = DetachedSessions.byMachine([session("a", ["q"])], [("box", [far]), ("mini", [])])
        #expect(all.map(\.host) == [nil, "box", "mini"])
        #expect(all.map { $0.sessions.map(\.id) } == [["a"], ["b"], []])
        #expect(all[1].sessions.first?.host == "box")
    }

    /// Names change with what goes on; those without a number come last.
    @Test func theyAreListedByNumber() {
        var all = ["c", "b", "a", "old"].map { session($0, [$0]) }
        for (i, n) in [2, 10, 1].enumerated() { all[i].number = n }
        #expect(DetachedSessions.byMachine(all, [])[0].sessions.map(\.id) == ["a", "c", "b", "old"])
    }

    /// Connecting to a Mac leads to the window it has, not to a new session.
    @Test func whatIsAWindowThereComesFirst() {
        var window = session("window", ["a"]), newer = session("newer", ["b"]), note = session("note", ["c"])
        window.open = true; window.updated = .distantPast
        newer.open = false; newer.updated = Date()
        note.open = true; note.host = "third"
        #expect(DetachedSessions.first(of: [newer, note, window])?.id == "window")
        #expect(DetachedSessions.first(of: [newer])?.id == "newer")
        #expect(DetachedSessions.first(of: [note]) == nil)
        var there = window
        there.host = "box"
        #expect(DetachedSessions.first(of: [newer, there], on: "box")?.id == "window")
        #expect(DetachedSessions.first(of: [newer, window], last: "window", gone: ["window"])?.id == "newer")
        // Shells that run come before a record of some that ended.
        var alive = newer, dead = window
        alive.live = 1; dead.live = 0
        #expect(DetachedSessions.first(of: [alive, dead], last: "window")?.id == "newer")
        #expect(DetachedSessions.first(of: [dead])?.id == "window")
        // The one gone away from before all, and one opened for a moment last.
        #expect(DetachedSessions.first(of: [newer, note, window], last: "newer")?.id == "newer")
        #expect(DetachedSessions.first(of: [newer, window], last: "gone")?.id == "window")
        var large = session("large", ["d", "e"])
        large.open = false; large.updated = .distantPast
        #expect(DetachedSessions.first(of: [newer, large])?.id == "large")
    }

    @Test func summarySaysWhatIsLeft() {
        #expect(DetachedSessions.summary(session("s", ["a"], live: 1)) == "1 shell")
        #expect(DetachedSessions.summary(session("s", ["a", "b", "c"], tabs: 2, live: 3)) == "2 tabs · 3 shells")
        #expect(DetachedSessions.summary(session("s", ["a", "b"], live: 1)) == "1 of 2 shells running")
        #expect(DetachedSessions.summary(session("s", ["a", "b"], tabs: 2, live: 0)) == "2 tabs · not running")
    }

    @Test func searchCoversNameTitleAndFolder() {
        var s = session("s", ["a"])
        s.label = "Deploy"
        for q in ["", "depl", "WORK", "srv"] { #expect(DetachedSessions.matches(s, q)) }
        #expect(!DetachedSessions.matches(s, "nope"))
    }

    @Test func storedSessionBecomesAWindow() throws {
        let id = UUID().uuidString, pane = UUID().uuidString
        let w = SessionStore.window(forLooseShell: session(id, [pane]))
        var s = session(id, [pane])
        s.label = "Deploy"
        s.layout = try JSONEncoder().encode(w)
        let back = try #require(SessionStore.window(from: s))
        #expect(back.sessionID == id && back.label == "Deploy")
        guard case .leaf(_, _, _, let got, _, _)? = back.tabs.first?.tree else { Issue.record("no pane"); return }
        #expect(got == pane)
        s.layout = Data("{".utf8)
        #expect(SessionStore.window(from: s) == nil)
    }

    @Test func summaryPutsTheAgentFirst() {
        var s = session("s", ["a"], live: 1)
        s.agent = .init(tool: "claude", phase: .attention)
        #expect(DetachedSessions.summary(s) == "\(AgentTool.claude.displayName) needs you · 1 shell")
    }

    @Test func placementsLandInTheStoredLayout() throws {
        let ids = (0..<4).map { _ in UUID().uuidString }
        var s = session(UUID().uuidString, ids)
        s.added = [.init(pane: ids[0], cwd: "/a"), .init(pane: ids[1], beside: ids[0], axis: .vertical, cwd: "/b"),
                   .init(pane: ids[2], beside: ids[1], axis: .horizontal), .init(pane: ids[3], beside: "gone")]
        let w = try #require(SessionStore.window(from: s))
        // The last one's neighbour is no more, so it gets a tab.
        #expect(w.tabs.count == 2)
        let tree = PaneNode.from(snapshot: try #require(w.tabs[0].tree))
        #expect(tree.leaves().map(\.id.uuidString) == Array(ids[0...2]))
        guard case .split(let outer, _, let second) = tree.kind, case .split(let inner, _, _) = second.kind else {
            Issue.record("not nested"); return
        }
        #expect(outer == .vertical && inner == .horizontal)
        s.added = nil
        #expect(SessionStore.window(from: s) == nil)
    }

    @Test func insertingAPaneKeepsFocus() {
        let tree = PaneTree()
        let first = tree.activePaneID, new = Pane()
        #expect(tree.insert(new, beside: first, axis: .horizontal))
        #expect(tree.activePaneID == first && tree.root.leaves().map(\.id) == [first, new.id])
        #expect(!tree.insert(Pane(), beside: UUID(), axis: .horizontal))
    }

    /// Nothing else may change for long after a machine is first heard of.
    @Test func anAgentThatWaitsAlreadyIsNoticedWithItsSession() {
        let hosts = RemoteHosts.shared, before = hosts.automatic, id = UUID()
        hosts.setAutomatic(before.union(["waits.invalid"]))
        defer { hosts.setAutomatic(before) }
        var asks = pane(id.uuidString)
        asks.agent = .init(tool: "claude", phase: .attention)
        hosts.heard(from: "waits.invalid", [session(UUID().uuidString, [id.uuidString], live: 1)], [asks])
        #expect(NeedsYou.shared.waiting.map(\.id).contains(id))
    }
}
