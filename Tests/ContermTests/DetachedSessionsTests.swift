import CxCore
import Foundation
import Testing
@testable import Conterm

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
        guard case .leaf(_, _, _, let got)? = back.tabs.first?.tree else { Issue.record("no pane"); return }
        #expect(got == pane)
        s.layout = Data("{".utf8)
        #expect(SessionStore.window(from: s) == nil)
    }
}
