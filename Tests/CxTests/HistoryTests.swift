import CxCore
import Foundation
import Testing

/// Undo, the timeline and going back to an earlier layout.
@Suite struct HistoryTests {
    typealias Harness = ServerTests.Harness

    private func panes(_ h: Harness, _ id: String) throws -> [String] { try SharedLayoutTests.stored(h, id).panes }
    private func layout(_ h: Harness, _ id: String) throws -> Arrangement { try #require(try SharedLayoutTests.stored(h, id).layout.flatMap(Arrangement.init)) }
    private func session(_ h: Harness) throws -> (id: String, a: String, b: String) {
        let a = try h.cx(["new", "box"]).out, b = try h.cx(["split"], pane: a).out
        return (try #require(try h.call(.init(op: .sessions)).sessions?.first?.id), a, b)
    }

    @Test func eachEditIsTakenBackAndMadeAgain() throws {
        let h = try Harness(), s = try session(h)
        var was = [try layout(h, s.id)]
        #expect(try h.cx(["resize", s.a, "right", "20"]).code == 0); was.append(try layout(h, s.id))
        #expect(try h.cx(["swap", s.a, s.b]).code == 0); was.append(try layout(h, s.id))
        #expect(try h.cx(["rename", "box", "crate"]).code == 0)
        #expect(try h.cx(["undo", "crate"]).code == 0)
        #expect(try SharedLayoutTests.stored(h, s.id).label == "box")
        // From inside, a session needs no name.
        #expect(try h.cx(["undo"], pane: s.a).code == 0)
        #expect(try layout(h, s.id).isLike(was[1]))
        #expect(try h.cx(["undo"], pane: s.a).code == 0)
        #expect(try layout(h, s.id).isLike(was[0]))
        #expect(try h.cx(["redo"], pane: s.a).code == 0)
        #expect(try layout(h, s.id).isLike(was[1]))
        #expect(try h.cx(["redo"], pane: s.a).code == 0)
        #expect(try layout(h, s.id).isLike(was[2]))
        #expect(try h.cx(["redo"], pane: s.a).code == 0)
        #expect(try SharedLayoutTests.stored(h, s.id).label == "crate")
        #expect(try h.cx(["redo"], pane: s.a).code != 0)
        // Something new ends what could be made again.
        #expect(try h.cx(["undo"], pane: s.a).code == 0)
        #expect(try h.cx(["resize", s.a, "left", "10"]).code == 0)
        #expect(try h.cx(["redo"], pane: s.a).code != 0)
    }

    /// What a window did at once is one thing to take back, and it is told.
    @Test func whatAWindowDidIsTakenBackWhole() throws {
        let h = try Harness(), s = try session(h), w = try SharedLayoutTests.Window(h, s.id), before = w.layout
        w.make(.init(.move, s.b))
        w.make(.init(.title, s.a, title: "one"))
        w.make(.init(.title, s.b, title: "two"))
        try w.send()
        #expect(try h.cx(["undo", "box"]).code == 0)
        #expect(try layout(h, s.id).isLike(before))
        try w.send()
        #expect(w.layout.isLike(before))
    }

    @Test func aClosedPaneComesBackWithItsHistory() throws {
        let h = try Harness(), s = try session(h)
        try h.send(s.b, "echo remember''ed\r")
        try h.waitText(s.b, "remembered")
        #expect(try h.cx(["kill", s.b]).code == 0)
        try h.wait("its place to go") { try panes(h, s.id) == [s.a] }
        #expect(try h.cx(["undo", "box"]).code == 0)
        #expect(try panes(h, s.id) == [s.a, s.b])
        try h.waitText(s.b, "remembered")
        try h.send(s.b, "echo a''live\r")
        try h.waitText(s.b, "alive")
        // The wait after its first end is over by now, and it is there.
        usleep(400_000)
        #expect(try panes(h, s.id) == [s.a, s.b])
        try h.replaceServer()
        try h.waitText(s.b, "alive")
        // With the session goes what was kept of it.
        #expect(try h.cx(["kill", s.b]).code == 0)
        let kept = h.socket + "-ended/" + s.b + ".json"
        try h.wait("it to be put aside") { FileManager.default.fileExists(atPath: kept) }
        #expect(try h.call(.init(op: .end, id: s.id)).ok)
        try h.wait("it to be deleted") { !FileManager.default.fileExists(atPath: kept) }
    }

    @Test func undoingClosesOnlyWhatIsIdle() throws {
        let h = try Harness(), s = try session(h)
        try h.send(s.b, "echo u''p; sleep 60\r")
        try h.waitText(s.b, "up")
        let r = try h.cx(["undo", "box"])
        #expect(r.code != 0)
        #expect(try panes(h, s.id) == [s.a, s.b])
        try h.send(s.b, "\u{3}")
        try h.wait("the prompt") { try h.cx(["undo", "box"]).code == 0 }
        #expect(try panes(h, s.id) == [s.a])
        try h.wait("its shell to end") { try h.call(.init(op: .list)).panes?.map(\.id) == [s.a] }
        // Not the first one: a session has a pane.
        #expect(try h.cx(["undo", "box"]).code != 0)
    }

    @Test func theTimelineSaysWhatHappened() throws {
        let h = try Harness(), a = try h.cx(["new", "box"]).out
        let b = try h.cx(["split"], pane: a).out
        #expect(try h.cx(["swap", a, b]).code == 0)
        let text = try h.cx(["timeline", "box"]).out
        #expect(text.contains("opened \(b.prefix(8)) beside \(a.prefix(8))") && text.contains("swapped"))
        let all = try #require(try h.call({ var r = Cx.Request(op: .timeline); r.id = try #require(try h.call(.init(op: .sessions)).sessions?.first?.id); return r }()).timeline)
        #expect(all.filter { $0.change != nil }.map(\.number) == [1, 2, 3])
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.at <= $1.at })
        #expect(try h.cx(["timeline", "box", "--lines", "1"]).out.contains("swapped"))
        #expect(try h.cx(["timeline", "nobody"]).code != 0)
    }

    @Test func commandsAreInTheTimeline() throws {
        let h = try Harness(), s = try h.start()
        #expect(try h.cx(["run", s.pane, "sleep 0.3; (exit 3)"]).code == 3)
        #expect(try h.cx(["run", s.pane, "true"]).code == 0)
        let ran = try h.call({ var r = Cx.Request(op: .timeline); r.id = s.session; return r }()).timeline?.filter { $0.event == "command" } ?? []
        #expect(ran.map(\.status) == [3, 0] && ran.allSatisfy { $0.pane == s.pane })
        // Timed by when the server reads of it, so a little less can come out.
        #expect((ran.first?.seconds ?? 0) >= 0.25 && ran.first?.text?.contains("exit 3") == true)
        #expect(try h.cx(["timeline", "--lines", "9"], pane: s.pane).out.contains("status 3"))
    }

    @Test func anEarlierLayoutBeginsAnotherSession() throws {
        let h = try Harness(), s = try session(h)
        try h.send(s.b, "echo both''here\r")
        try h.waitText(s.b, "bothhere")
        let then = try layout(h, s.id)
        #expect(try h.cx(["kill", s.b]).code == 0)
        try h.wait("its place to go") { try panes(h, s.id) == [s.a] }
        usleep(300_000)
        let new = try h.cx(["branch", "box", "--at", "2"])
        #expect(new.code == 0)
        let made = try layout(h, new.out)
        #expect(made.tabs.count == then.tabs.count && made.panes.count == 2)
        #expect(Set(made.panes).isDisjoint(with: [s.a, s.b]))
        #expect(try SharedLayoutTests.stored(h, new.out).label == "box, branch")
        // The one it came from is as it was.
        #expect(try panes(h, s.id) == [s.a])
        let b = try h.attach(made.panes[1])
        _ = b
        try h.waitText(made.panes[1], "bothhere")
        #expect(try h.cx(["branch", "box", "--at", "77"]).code != 0)
        #expect(try h.cx(["branch", "box", "--at", "soon"]).code == 64)
        #expect(try h.cx(["branch", "box", "--at", "3d"]).code != 0)
        #expect(try h.cx(["branch", "box", "--at", "0s"]).code == 0)
    }

    /// Only the newer part of a long history is kept, and it still leads to the
    /// layout there is.
    @Test func aLongHistoryIsShortened() throws {
        let h = try Harness(env: ["CX_HISTORY": "20"]), s = try session(h), w = try SharedLayoutTests.Window(h, s.id)
        for i in 0..<50 { w.make(.init(.title, s.a, title: "n\(i)")); try w.send() }
        let log = h.socket + "-sessions/" + s.id + ".log"
        try h.wait("the file") { (try? String(contentsOfFile: log, encoding: .utf8))?.contains("n49") == true }
        #expect(try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n").count <= 21)
        #expect(try h.cx(["undo", "box"]).code == 0)
        #expect(try layout(h, s.id).tabs.first?.title == "n48")
        try h.waitForDisk("sessions", s.id, has: "\"revision\":\(#require(try SharedLayoutTests.stored(h, s.id).revision))")
        try h.replaceServer()
        #expect(try h.cx(["undo", "box"]).code == 0)
        #expect(try layout(h, s.id).tabs.first?.title == "n47")
    }
}
