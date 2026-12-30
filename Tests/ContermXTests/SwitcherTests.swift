import CxCore
import Foundation
import Testing
@testable import ContermX

struct SwitcherTests {
    private func pane(_ more: String) throws -> Cx.PaneInfo {
        try JSONDecoder().decode(Cx.PaneInfo.self, from: Data(#"{"id":"a","pid":1,"size":{"cols":80,"rows":24,"xpix":0,"ypix":0},"attached":false,"created":0\#(more)}"#.utf8))
    }

    private func session(_ id: String, open: Bool = false, updated: Int = 0, live: Int = 1, _ more: String = "") throws -> Cx.SessionInfo {
        try JSONDecoder().decode(Cx.SessionInfo.self, from: Data(#"{"id":"\#(id)","title":"Terminal 1","tabs":1,"panes":["a"],"live":\#(live),"open":\#(open),"updated":\#(updated)\#(more)}"#.utf8))
    }

    /// A restart ends the shells and keeps what was there.
    @Test func whatHasEndedComesLast() throws {
        let ended = try session("ended", open: true, updated: 9, live: 0), idle = try session("idle", updated: 1)
        #expect([ended, idle].sorted { SessionNews.order($0, $1) }.map(\.id) == ["idle", "ended"])
        #expect(SessionNews(ended, []).line == "Ended, starts again when opened")
    }

    @Test func theLineSaysWhatGoesOn() throws {
        let named = try session("s", #","label":"shop""#)
        let asked = try pane(#","title":"✳ Fix the login page","agent":{"tool":"claude","phase":"attention"}"#)
        let waiting = SessionNews(named, [try pane(#","running":true,"command":"npm run dev""#), asked])
        #expect(waiting.title == "shop" && waiting.line == "Needs you: Fix the login page" && waiting.tone == .waiting)
        // Nobody named it, so its name is the chat already.
        #expect(SessionNews(try session("s"), [asked]).line == "Needs you")
        #expect(SessionNews(named, [try pane(#","running":true,"command":"npm run dev""#)]).line == "npm is running")
        #expect(SessionNews(named, [try pane("")]).tone == .quiet)
    }

    @Test func whatWaitsComesFirst() throws {
        let rows = [try session("old"), try session("open", open: true), try session("new", updated: 9),
                    try session("asks", #","agent":{"tool":"claude","phase":"attention"}"#)]
        #expect(rows.sorted { SessionNews.order($0, $1) }.map(\.id) == ["asks", "open", "new", "old"])
    }

    /// Whatever goes on elsewhere, one sees first where one is.
    @Test func theOneThatIsShownIsAtTheTop() throws {
        let rows = [try session("old"), try session("here"), try session("asks", #","agent":{"tool":"claude","phase":"attention"}"#)]
        #expect(SessionNews.listed(rows, here: "here").map(\.id) == ["here", "asks", "old"])
        #expect(SessionNews.listed(rows, here: "elsewhere").first?.id == "asks")
    }

    /// Not looked at yet, it is what the row is about, and right after those that ask.
    @MainActor @Test func whatHasNewsSaysSoAndComesSoon() throws {
        func word(_ tone: News.Word.Tone) -> News.Word {
            .init(place: nil, tool: .claude, title: "Claude finished", about: "Write the notes", tone: tone)
        }
        let s = try session("s", #","label":"shop""#), quiet = try pane("")
        let done = SessionNews(s, [quiet], word: word(.done))
        #expect(done.line == "Claude finished: Write the notes" && done.tone == .news && done.agent == .claude)
        #expect(SessionNews(s, [quiet], word: word(.asks)).tone == .waiting)
        let told = word(.done), rows = [try session("open", open: true), try session("told"), try session("asks", #","agent":{"tool":"claude","phase":"attention"}"#)]
        #expect(rows.sorted { SessionNews.order($0, $1) { $0.id == "told" ? told : nil } }.map(\.id) == ["asks", "told", "open"])
    }

    @MainActor @Test func aNameIsGivenInPlace() throws {
        let naming = SessionNaming(), s = try session("s", #","label":"shop","number":2"#)
        naming.begin(s)
        #expect(naming.session == s && naming.draft == "shop")
        naming.end(keeping: false)
        #expect(!naming.isOn && naming.ends == 1)
        // A shell without a record has nothing that could keep one.
        naming.begin(try session("a"))
        #expect(!naming.isOn)
    }

    @MainActor @Test func aSessionIsFoundByItsNumber() throws {
        let s = try session("s", #","number":12"#)
        #expect(DetachedSessions.matches(s, "12") && DetachedSessions.matches(s, "term") && !DetachedSessions.matches(s, "2"))
    }

    @MainActor @Test func theFocusStaysOnWhatIsListed() {
        let model = SwitcherModel()
        model.order = ["a", "b", "c"]
        #expect(model.focus == "a")
        model.focus = "b"
        model.order = ["c", "b"]
        #expect(model.focus == "b")
        model.order = ["c"]
        #expect(model.focus == "c")
    }

    @MainActor @Test func theNextOneTakesThePlaceOfOneThatEnded() {
        let model = SwitcherModel()
        model.order = ["a", "b", "c"]
        model.focus = "b"
        model.order = ["a", "c"]
        #expect(model.focus == "c")
        model.order = ["a"]
        #expect(model.focus == "a")
        // By what is typed, the best one.
        model.order = ["a", "b", "c"]
        model.focus = "b"
        model.query = "x"
        model.order = ["a", "c"]
        #expect(model.focus == "a")
    }

    @MainActor @Test func aPointerAtRestLeavesTheFocusAlone() {
        let model = SwitcherModel()
        model.order = ["a", "b"]
        model.focus = "b"
        model.rests(at: CGPoint(x: 100, y: 100))
        model.hover("a", pointer: CGPoint(x: 100, y: 100))
        #expect(model.focus == "b")
        model.hover("a", pointer: CGPoint(x: 100, y: 112))
        #expect(model.focus == "a")
    }
}
