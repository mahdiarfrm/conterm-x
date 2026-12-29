@testable import CxCore
import CxSys
import Foundation
import Testing

/// Sessions shared with somebody else, who calls in over a network that is
/// only played.
@Suite(.serialized) struct ShareTests {
    typealias Harness = ServerTests.Harness
    private static let them = NodeTests.Net.caller(user: 8, login: "Ann@test")

    private final class Two {
        let n: NodeTests.Net, shown: (pane: String, session: String), hidden: (pane: String, session: String)
        var h: Harness { n.h }
        init() throws {
            n = try NodeTests.Net()
            try n.signIn()
            shown = try n.h.start(); hidden = try n.h.start()
            try n.h.send(shown.pane, "echo SHO''WN\r"); try n.h.send(hidden.pane, "echo HID''DEN\r")
            try n.h.waitText(shown.pane, "SHOWN"); try n.h.waitText(hidden.pane, "HIDDEN")
            n.set("caller", ShareTests.them)
        }
        /// As the guest.
        func guest(_ a: String...) throws -> (out: String, code: Int32) { try h.cx(["-S", "ts://box"] + a, env: n.env) }
        /// The same without `cx`, which might be kinder than a stranger.
        func line() throws -> Int32 {
            let fd = try #require(try CxSocket.connect(n.home + "/in"))
            _ = CxSocket.writeAll(fd, Data((ShareTests.them + "\n").utf8))
            let said = try #require(TailNode.line(fd, within: 4000))
            #expect(String(decoding: said, as: UTF8.self) + "\n" == CxRemote.greeting)
            return fd
        }
        func ask(_ r: Cx.Request) throws -> Cx.Reply {
            let fd = try line()
            defer { close(fd) }
            return try CxSocket.call(fd, r)
        }
        func attach(_ id: String, _ size: Cx.Size = .init(cols: 80, rows: 24)) throws -> ServerTests.Attached {
            let a = ServerTests.Attached(fd: try line())
            var r = Cx.Request(op: .attach, id: id)
            r.size = size
            _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
            return a
        }
    }

    @Test func whoWatchesSeesThatSessionAndNothingElse() throws {
        let t = try Two()
        #expect(try t.guest("ls").out.contains("doesn't let Ann@test in"))
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@TEST").code == 0)
        let ls = try t.guest("ls").out
        #expect(ls.contains(t.shown.pane) && !ls.contains(t.hidden.pane), "\(ls)")
        let sessions = try t.guest("sessions").out
        #expect(sessions.contains(t.shown.session) && !sessions.contains(t.hidden.session))
        #expect(try t.guest("read", t.shown.pane).out.contains("SHOWN"))
        #expect(try !t.guest("read", t.hidden.pane).out.contains("HIDDEN"))
        #expect(try t.guest("send", t.shown.pane, "touch x", "--enter").code != 0)
        // Nor by the keyboard.
        let a = try t.attach(t.shown.pane)
        _ = try a.until("SHOWN")
        a.type("echo TY''PED\r")
        usleep(400_000)
        #expect(try !t.h.text(t.shown.pane).contains("TYPED"))
        #expect(try t.n.cx("share").out.contains("here now"))
        // One that is over is over at once.
        #expect(try t.n.cx("share", "--stop", "--with", "ann@test").code == 0)
        while try a.next(timeoutMS: 3000) != nil {}
        var one = pollfd(fd: a.fd, events: Int16(POLLIN), revents: 0), b: UInt8 = 0
        #expect(poll(&one, 1, 2000) > 0 && recv(a.fd, &b, 1, 0) <= 0)
        #expect(try t.guest("ls").out.contains("doesn't let Ann@test in"))
    }

    @Test func whatIsNotNamedIsRefused() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test", "--type").code == 0)
        // All there is, also what is added one day.
        for op in Cx.Request.Op.allCases {
            var r = Cx.Request(op: op, id: t.hidden.pane)
            r.text = "x"; r.sessionID = t.hidden.session; r.existingOnly = true
            let a = try t.ask(r)
            switch op {
            case .ping: #expect(a.ok)
            case .watch: #expect(a.ok && a.number == nil)
            case .list: #expect(a.ok && a.panes?.map(\.id) == [t.shown.pane])
            case .sessions: #expect(a.ok && a.sessions?.map(\.id) == [t.shown.session])
            default: #expect(!a.ok, "\(op)")
            }
        }
        // And none of these on what is shared with them either.
        for op in [Cx.Request.Op.kill, .split, .label, .report, .rename, .regroup, .act, .end, .put, .browse, .pipe, .dial, .share, .stop] {
            var r = Cx.Request(op: op, id: t.shown.pane)
            r.sessionID = t.shown.session; r.text = "true"; r.on = true
            #expect(try !t.ask(r).ok, "\(op)")
        }
        for verb in [BlockRequest.Verb.types, .open, .close, .inspect] {
            var r = Cx.Request(op: .block)
            r.block = .init(verb)
            r.block?.id = t.hidden.pane; r.block?.type = "terminal"
            #expect(try !t.ask(r).ok, "\(verb)")
        }
        // A program's own socket would let them do more than type.
        var own = Cx.Request(op: .attach, id: t.shown.pane)
        own.stream = "nvim"
        #expect(try t.ask(own).error?.contains("not for a guest") == true)
        #expect(try t.h.call(.init(op: .list)).panes?.count == 2)
    }

    @Test func whoMayTypeTypesThereOnly() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test", "--type").out.contains("do all that you can"))
        #expect(try t.guest("run", t.shown.pane, "echo $((40+2))").out.contains("42"))
        #expect(try t.guest("send", t.hidden.pane, "x").code != 0)
        let a = try t.attach(t.shown.pane)
        a.type("echo $((50+5))\r")
        _ = try a.until("55")
        // Sharing it again only to watch takes that away from who is there.
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test").code == 0)
        a.type("echo $((60+6))\r")
        usleep(400_000)
        #expect(try !t.h.text(t.shown.pane).contains("\n66"))
    }

    @Test func aGuestDoesNotChangeTheSize() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test", "--type").code == 0)
        let own = try t.h.attach(t.shown.pane, .init(cols: 100, rows: 30))
        func size() throws -> Cx.Size? { try t.h.call(.init(op: .list)).panes?.first { $0.id == t.shown.pane }?.size }
        try t.h.wait("its size") { try size()?.cols == 100 }
        let a = try t.attach(t.shown.pane, .init(cols: 40, rows: 10))
        a.type("\u{1b}[A")
        // They see the end of it, cut at their edge.
        _ = try a.until("\u{1b}[?7l")
        let s = try size()
        #expect(s?.cols == 100 && s?.rows == 30)
        withExtendedLifetime(own) {}
    }

    @Test func aPaneThatLeavesTheSessionIsNoLongerSeen() throws {
        let t = try Two()
        let other = try t.n.cx("split", t.shown.pane).out
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test").code == 0)
        let a = try t.attach(other)
        try t.h.wait("there") { try t.n.cx("share").out.contains("here now") }
        #expect(try t.h.cx(["kill", other]).code == 0)
        while try a.next(timeoutMS: 2000) != nil {}
        #expect(try t.ask(.init(op: .read, id: other)).ok == false)
    }

    @Test func itEndsByItself() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test", "--for", "soon").code != 0)
        // 1.8 seconds.
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test", "--for", "0.03m").code == 0)
        let a = try t.attach(t.shown.pane)
        _ = try a.until("SHOWN")
        try t.h.wait("its end") { try t.n.cx("share").out.contains("nothing is shared") }
        while try a.next(timeoutMS: 1500) != nil {}
        #expect(try t.guest("ls").out.contains("doesn't let Ann@test in"))
    }

    @Test func whoReadsSlowlyIsSentAwayToo() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test").code == 0)
        let a = try t.attach(t.shown.pane, .init(cols: 300, rows: 100))
        _ = try a.until("SHOWN")
        // More answers than the sockets hold, so something is always yet to
        // be read. In a smaller window they would be sent pictures instead.
        var r = Cx.Request(op: .block)
        r.block = .init(.inspect, id: t.shown.pane)
        let ask = try Cx.frame(json: r)
        for _ in 0..<150 { _ = CxSocket.writeAll(a.fd, ask) }
        usleep(300_000)
        #expect(try t.n.cx("share", "--stop", t.shown.session).code == 0)
        try t.h.send(t.shown.pane, "echo AFTER''WARDS\r")
        try t.h.waitText(t.shown.pane, "AFTERWARDS")
        var all = Data()
        while let (_, d) = try a.next(timeoutMS: 1500) { all.append(d) }
        #expect(all.range(of: Data("AFTERWARDS".utf8)) == nil)
    }

    @Test func onlyThePaneAttachedLastIsSent() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test").code == 0)
        #expect(try t.n.cx("share", t.hidden.session, "--with", "ann@test").code == 0)
        let a = try t.attach(t.shown.pane)
        _ = try a.until("SHOWN")
        var r = Cx.Request(op: .attach, id: t.hidden.pane)
        r.size = .init(cols: 80, rows: 24)
        _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
        _ = try a.until("HIDDEN")
        try t.h.send(t.shown.pane, "echo FIRST''ONE\r"); try t.h.waitText(t.shown.pane, "FIRSTONE")
        try t.h.send(t.hidden.pane, "echo SECOND''ONE\r")
        #expect(try a.until("SECONDONE").range(of: Data("FIRSTONE".utf8)) == nil)
    }

    @Test func aGuestWhoNeverReadsCostsLittle() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test").code == 0)
        try t.h.send(t.shown.pane, "for i in $(seq 1 20000); do echo a-line-to-be-asked-for-again-$i; done; echo FILL''ED\r")
        try t.h.waitText(t.shown.pane, "FILLED")
        let fd = try t.line()
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let ask = try Cx.frame(json: Cx.Request(op: .attach, id: t.shown.pane))
        var sent = 0
        let end = Date() + 2
        while Date() < end { if ask.withUnsafeBytes({ write(fd, $0.baseAddress!, $0.count) }) == ask.count { sent += 1 } else { usleep(2000) } }
        let pid = try #require(try t.h.call(.init(op: .server)).server?.pid)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-o", "rss=", "-p", "\(pid)"]; p.standardOutput = out
        try p.run(); p.waitUntilExit()
        let kb = Int(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? .max
        #expect(kb < 300_000, "\(kb) KB after \(sent) requests")
        // One line is not all they may have, and there is an end to that too.
        var more: [Int32] = []
        defer { for l in more { close(l) } }
        for _ in 0..<20 { if let l = try? t.line() { more.append(l) } }
        #expect(try t.h.call(.init(op: .clients)).clients?.count ?? 0 <= 18)
    }

    @Test func eventsTellOnlyOfWhatIsShared() throws {
        let t = try Two()
        #expect(try t.n.cx("share", t.shown.session, "--with", "ann@test").code == 0)
        let a = ServerTests.Attached(fd: try t.line())
        var r = Cx.Request(op: .watch)
        r.on = true; r.label = "app"; r.after = 0
        _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
        _ = try a.next()
        // It is no app that pages are sent to.
        #expect(try t.h.call(.init(op: .clients)).clients?.contains { $0.app } == false)
        _ = try t.n.cx("open", "http://localhost:1/private")
        for p in [t.hidden.pane, t.shown.pane] { _ = try t.h.cx(["run", p, "echo hi"]) }
        var seen: [Cx.Event] = []
        while let (k, d) = try a.next(timeoutMS: 2500) { if k == .event { seen.append(try JSONDecoder().decode(Cx.Event.self, from: d)) } }
        #expect(!seen.isEmpty && seen.allSatisfy { $0.pane == t.shown.pane }, "\(seen)")
    }
}
