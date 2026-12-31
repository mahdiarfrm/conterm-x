import CxCore
import Foundation
import Testing

/// Windows that show one session at the same time.
@Suite struct SharedLayoutTests {
    typealias Harness = ServerTests.Harness

    /// Does with its copy what the app does.
    final class Window {
        let h: Harness, id = UUID().uuidString, session: String
        var layout: Arrangement, label: String?, seen: UInt64
        var elsewhere = false

        init(_ h: Harness, _ session: String) throws {
            self.h = h; self.session = session
            let s = try SharedLayoutTests.stored(h, session)
            layout = try #require(s.layout.flatMap(Arrangement.init))
            label = s.label
            seen = s.revision ?? 0
        }
        func make(_ c: LayoutChange) { layout.apply(c) }
        @discardableResult
        func send(hears: Bool = true) throws -> Cx.Reply {
            var s = Cx.SessionInfo(id: session, label: label, title: "t", cwd: nil, tabs: layout.tabs.count, panes: layout.panes, open: true, layout: layout.data)
            s.revision = seen
            var r = Cx.Request(op: .put)
            r.session = s; r.window = id; r.elsewhere = elsewhere
            let reply = try h.call(r)
            #expect(reply.ok)
            guard hears else { return reply }
            for c in reply.changes ?? [] { if c.kind == .name { label = c.title } else { layout.apply(c) } }
            seen = reply.revision ?? seen
            return reply
        }
    }

    static func stored(_ h: Harness, _ id: String) throws -> Cx.SessionInfo { try #require(try h.call(.init(op: .session, id: id)).sessions?.first) }
    private func now(_ h: Harness, _ id: String) throws -> Arrangement { try #require(try Self.stored(h, id).layout.flatMap(Arrangement.init)) }
    private func session(_ h: Harness) throws -> (id: String, a: String, b: String) {
        let a = try h.cx(["new", "box"]).out, b = try h.cx(["split"], pane: a).out
        return (try #require(try h.call(.init(op: .sessions)).sessions?.first?.id), a, b)
    }

    @Test func twoWindowsKeepEachOthersEdits() throws {
        let h = try Harness(), s = try session(h)
        let one = try Window(h, s.id), two = try Window(h, s.id)
        one.make(.init(.resize, s.a, direction: .right, step: 0.2))
        one.make(.init(.title, s.a, title: "mine"))
        #expect(try one.send().changes == nil)
        // It hasn't heard of that.
        two.make(.init(.move, s.b))
        two.label = "both"
        #expect(try two.send().changes?.isEmpty == false)
        #expect(two.layout.tabs.map(\.title).first == "mine")
        try one.send()
        #expect(try one.layout.isLike(two.layout) && one.layout.isLike(now(h, s.id)))
        #expect(try one.label == "both" && Self.stored(h, s.id).label == "both")
        #expect(one.seen == two.seen)
        // With nothing new nothing is counted.
        let n = one.seen
        #expect(try one.send().revision == n && two.send().revision == n)
    }

    /// Anything two windows do, in any order, ends in one layout for both.
    @Test func anyEditsOfTwoWindowsEndInOneLayout() throws {
        let h = try Harness(), s = try session(h)
        for _ in 0..<4 { _ = try h.cx(["split"], pane: s.b) }
        let windows = [try Window(h, s.id), try Window(h, s.id)]
        var d = LayoutDifferenceTests.Dice(x: 5)
        for _ in 0..<60 {
            let w = windows.randomElement(using: &d)!
            for _ in 0..<Int.random(in: 1...3, using: &d) {
                let p = w.layout.panes.randomElement(using: &d)!, q = w.layout.panes.randomElement(using: &d)!
                switch Int.random(in: 0..<5, using: &d) {
                case 0: w.make(.init(.move, p, other: Bool.random(using: &d) ? q : nil, axis: .vertical))
                case 1: w.make(.init(.swap, p, other: q))
                case 2: w.make(.init(.resize, p, direction: .left, step: 0.07))
                case 3: w.make(.init(.title, p, title: "t\(Int.random(in: 0..<5, using: &d))"))
                default: var c = LayoutChange(.order, p); c.index = 0; w.make(c)
                }
            }
            try w.send()
        }
        for w in windows + windows { try w.send() }
        #expect(windows[0].layout.isLike(windows[1].layout))
        #expect(try windows[0].layout.isLike(now(h, s.id)))
        #expect(Set(windows[0].layout.panes).count == 6)
    }

    /// The answer never came, so the window sends the same again, and by then
    /// the other has done something else to it.
    @Test func whatWasSentTwiceIsMadeOnce() throws {
        let h = try Harness(), s = try session(h)
        let one = try Window(h, s.id), two = try Window(h, s.id)
        one.make(.init(.title, s.a, title: "one"))
        try one.send(hears: false)
        try two.send()
        two.make(.init(.title, s.a, title: "two"))
        try two.send()
        try one.send()
        #expect(one.layout.tabs.first?.title == "two")
        #expect(try now(h, s.id).tabs.first?.title == "two")
    }

    @Test func aWindowElsewhereDoesNotDecideWhatThisMacOpens() throws {
        let h = try Harness(), s = try session(h)
        let here = try Window(h, s.id), there = try Window(h, s.id)
        there.elsewhere = true
        try here.send()
        #expect(try Self.stored(h, s.id).open)
        there.make(.init(.title, s.a, title: "far"))
        var info = try Self.stored(h, s.id)
        info.open = false; info.layout = there.layout.data; info.revision = there.seen
        var r = Cx.Request(op: .put)
        r.session = info; r.window = there.id; r.elsewhere = true
        #expect(try h.call(r).ok)
        #expect(try Self.stored(h, s.id).open && now(h, s.id).tabs.first?.title == "far")
    }

    @Test func opensAgainWhereItWasLastWorkedIn() throws {
        let h = try Harness(), s = try session(h), c = try h.cx(["tab"], pane: s.a).out
        let here = try Window(h, s.id), there = try Window(h, s.id)
        there.elsewhere = true
        here.layout.use(s.a)
        try here.send()
        // Gone to from another machine.
        there.layout.use(c)
        try there.send()
        #expect(try now(h, s.id).inUse == c)
        // The window here is only open, and has a change of its own to tell.
        here.make(.init(.title, s.a, title: "mine"))
        try here.send()
        #expect(try now(h, s.id).inUse == c)
        here.layout.use(s.b)
        try here.send()
        #expect(try now(h, s.id).inUse == s.b)
    }

    /// Nobody is to see a terminal fill, nor its program draw itself anew for the
    /// window it has come to.
    @Test func aTerminalThatJoinsShowsItselfWhole() throws {
        let h = try Harness(), hold = Data("\u{1b}[?2026h".utf8), release = "\u{1b}[?2026l"
        let id = try h.cx(["new", "box", "--", "/bin/sh", "-c", "trap 'sleep 0.05; echo DREW' WINCH; echo UP; while :; do sleep 0.02; done"]).out
        let first = try h.attach(id, .init(cols: 80, rows: 24))
        _ = try first.until("UP")
        let narrow = try h.attach(id, .init(cols: 60, rows: 24)), seen = try narrow.until(release)
        #expect(seen.starts(with: hold) && seen.range(of: Data("DREW".utf8)) != nil)
        // As wide as the pane is by now: there is nothing to wait for.
        let began = Date(), same = try h.attach(id, .init(cols: 60, rows: 24)), whole = try same.until(release)
        #expect(whole.starts(with: hold) && whole.range(of: Data("UP".utf8)) != nil && Date().timeIntervalSince(began) < 0.1)
    }

    /// The change was on the disk, its record not yet.
    @Test func whatTheRecordLacksComesFromItsHistory() throws {
        let h = try Harness(), s = try session(h), file = h.socket + "-sessions/" + s.id
        try h.wait("the record") { (try? String(contentsOfFile: file + ".json", encoding: .utf8))?.contains("\"revision\":2") == true }
        let old = try Data(contentsOf: URL(fileURLWithPath: file + ".json"))
        let w = try Window(h, s.id)
        w.make(.init(.title, s.a, title: "late"))
        w.label = "named"
        try w.send()
        try h.wait("the history") { (try? String(contentsOfFile: file + ".log", encoding: .utf8))?.contains("named") == true }
        try h.replaceServer { try old.write(to: URL(fileURLWithPath: file + ".json")) }
        #expect(try now(h, s.id).tabs.first?.title == "late" && Self.stored(h, s.id).label == "named")
        #expect(try Self.stored(h, s.id).revision == w.seen)
        // It goes on where it was: a window that was away is told apart still.
        let late = try Window(h, s.id)
        late.make(.init(.remove, s.b))
        try late.send()
        #expect(try Self.stored(h, s.id).revision == w.seen + 1)
    }

    /// Half a line at its end, and a history of another number.
    @Test func aDamagedHistoryCostsNoLayout() throws {
        for damage in ["{\"at\":1,\"cha", "\n{\"at\":1,\"change\":{\"kind\":\"remove\",\"pane\":\"x\",\"revision\":99}}\n"] {
            let h = try Harness(), s = try session(h), log = h.socket + "-sessions/" + s.id + ".log"
            try h.wait("the history") { (try? String(contentsOfFile: log, encoding: .utf8))?.contains(s.b) == true }
            try h.waitForDisk("sessions", s.id, has: s.b)
            try h.replaceServer {
                let f = try #require(FileHandle(forWritingAtPath: log))
                try f.seekToEnd(); try f.write(contentsOf: Data(damage.utf8)); try f.close()
            }
            let w = try Window(h, s.id)
            #expect(Set(w.layout.panes) == [s.a, s.b])
            w.make(.init(.move, s.b))
            try w.send()
            let n = try #require(try Self.stored(h, s.id).revision), file = h.socket + "-sessions/" + s.id + ".json"
            try h.wait("the move on disk") { (try? String(contentsOfFile: file, encoding: .utf8))?.contains("\"revision\":\(n)") == true }
            try h.replaceServer()
            #expect(try now(h, s.id).tabs.count == 2)
        }
    }

    /// An older server must be able to go on with it, and none reads a kind of
    /// change it doesn't know.
    @Test func theRecordHasNoChangesInIt() throws {
        let h = try Harness(), s = try session(h), w = try Window(h, s.id)
        w.make(.init(.title, s.a, title: "x"))
        try w.send()
        let file = h.socket + "-sessions/" + s.id + ".json"
        try h.wait("the record") { (try? String(contentsOfFile: file, encoding: .utf8))?.contains("\"revision\":3") == true }
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])
        #expect(raw["changes"] == nil && raw["shown"] as? Int == 3)
        let mode = try FileManager.default.attributesOfItem(atPath: h.socket + "-sessions/" + s.id + ".log")[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try h.call(.init(op: .end, id: s.id)).ok)
        try h.wait("its history to go") { !FileManager.default.fileExists(atPath: h.socket + "-sessions/" + s.id + ".log") }
    }
}
