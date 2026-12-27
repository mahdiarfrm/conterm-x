import CxCore
import Foundation
import Testing

/// Sessions with panes on more than one machine.
@Suite struct ElsewhereTests {
    typealias Pair = RemoteTests.Pair

    private struct Two {
        let t: Pair
        let near: String, session: String
        init(home: Bool = false) throws {
            t = try Pair(home: home)
            let r = try t.here.start(nil)
            near = r.pane; session = r.session
        }
        func cx(_ a: String...) throws -> (out: String, code: Int32) { try t.here.cx(a, env: ["CX_SSH": t.ssh]) }
        var kept: Cx.SessionInfo? { get throws { try t.here.call(.init(op: .session, id: session)).sessions?.first } }
        func layout() throws -> Arrangement { try #require(kept?.layout.flatMap(Arrangement.init)) }
        func far() throws -> [String] { try t.there.call(.init(op: .list)).panes?.map(\.id) ?? [] }
    }

    @Test func aPaneOfAnotherMachineIsUsedByItsID() throws {
        let s = try Two()
        let p = try s.cx("split", s.near, "--down", "--on", "box", "-e", "SHELL=/bin/zsh").out
        #expect(try s.far() == [p] && s.t.here.call(.init(op: .list)).panes?.map(\.id) == [s.near])
        // Its session is here, and only here.
        #expect(try s.t.there.call(.init(op: .sessions)).sessions?.isEmpty == true)
        #expect(try s.kept?.panes == [s.near, p] && s.kept?.hosts == [p: "box"] && s.kept?.live == 2)
        #expect(try s.layout().outline == .list([.object(["title": .text(s.layout().tabs[0].title), "tree": .object([
            "split": .text("vertical"), "fraction": .number(0.5), "first": .object(["pane": .text(s.near)]),
            "second": .object(["pane": .text(p), "host": .text("box")])])])]))

        #expect(try s.cx("send", p, "echo from-$HOME", "--enter").code == 0)
        #expect(try s.cx("wait", String(p.prefix(6)), "--text", "from-\(s.t.there.dir.path)", "--timeout", "10").code == 0)
        #expect(try s.cx("read", p).out.contains("from-\(s.t.there.dir.path)"))
        // Arranged where the session is kept.
        #expect(try s.cx("swap", p, s.near).code == 0 && s.layout().panes == [p, s.near])
        // Beside it, the next one runs there too.
        let q = try s.cx("split", p).out
        #expect(try Set(s.far()) == [p, q] && s.kept?.hosts == [p: "box", q: "box"])
        #expect(try s.cx("tab", "-s", s.session, "--on", "box").code == 0 && s.layout().tabs.count == 2)
        // The session can be told by a pane of it, wherever that runs.
        #expect(try s.cx("tab", "-s", q).code == 0 && s.layout().tabs.count == 3)
        // Still running, so there is something to wait for.
        #expect(try s.cx("wait", q, "--exit", "--timeout", "1").code == 124)
    }

    @Test func endingReachesEveryMachine() throws {
        let s = try Two()
        let p = try s.cx("split", s.near, "--on", "box").out, q = try s.cx("split", s.near, "--on", "box").out
        #expect(try s.cx("kill", p).code == 0)
        #expect(try eventually { try s.far() == [q] } && s.kept?.panes.contains(p) == false)
        // One that has ended over there has its place until it is ended here too.
        _ = try s.t.there.call(.init(op: .kill, id: q))
        #expect(try eventually { try s.far().isEmpty } && s.kept?.panes.contains(q) == true)
        #expect(try s.cx("kill", q).code == 0 && s.kept?.panes == [s.near])

        let r = try s.cx("split", s.near, "--on", "box").out
        // The last shell here ends; the session goes on for the one over there.
        #expect(try s.cx("kill", s.near).code == 0)
        #expect(try eventually { try s.kept?.panes == [r] })
        #expect(try s.cx("end", s.session).code == 0)
        #expect(try eventually { try s.far().isEmpty } && s.kept == nil)
    }

    @Test func whatCannotBePlacedIsNotLeftRunning() throws {
        let s = try Two()
        #expect(try s.cx("split", s.near, "--on", "-oProxyCommand=x").code == 64)
        #expect(try s.cx("split", UUID().uuidString, "--on", "box").code != 0)
        #expect(try s.far().isEmpty)
        let p = try s.cx("split", s.near, "--on", "box").out
        func place(_ p: Cx.Placement) throws -> Cx.Reply {
            var r = Cx.Request(op: .place)
            r.placement = p
            return try s.t.here.call(r)
        }
        #expect(try !place(.init(pane: p, beside: s.near, host: "box")).ok)
        #expect(try !place(.init(pane: s.near, beside: p, host: "box")).ok)
        #expect(try !place(.init(pane: UUID().uuidString, beside: s.near)).ok)
        #expect(try !place(.init(pane: "x", beside: s.near, host: "box")).ok)
        // Out of reach: said, and nothing is lost from the session.
        try Data().write(to: URL(fileURLWithPath: s.t.there.dir.path + "/down"))
        #expect(try s.cx("kill", p).code != 0 && s.kept?.panes.contains(p) == true)
        #expect(try s.cx("end", s.session).out.contains(p))
    }

    @Test func fromLua() throws {
        let s = try Two()
        let said = try s.cx("do", "-e", """
        local p = cx.split("\(s.near)", { on = "box" })
        cx.send(p, "echo lua-$HOME", { enter = true })
        print(cx.wait(p, { text = "lua-\(s.t.there.dir.path)", timeout = 10 }))
        local q = cx.split(p)
        cx.kill(p)
        print(cx.sessions()[1].hosts[q])
        cx.finish("\(s.session)")
        """)
        #expect(said.out == "true\nbox")
        #expect(try eventually { try s.far().isEmpty })
    }

    /// A terminal is opened there like any other block.
    @Test func aTerminalOfAnotherMachineAsABlock() throws {
        let s = try Two()
        let p = try s.cx("block", "open", "terminal", "command=echo here", "--beside", s.near, "--down", "--on", "box").out
        #expect(try s.far() == [p] && s.t.there.call(.init(op: .sessions)).sessions?.isEmpty == true)
        #expect(try s.kept?.panes == [s.near, p] && s.kept?.hosts == [p: "box"])
        let q = try s.cx("do", "-e", "print(cx.block.open('terminal', nil, { on = 'box', session = '\(s.session)' }))").out
        #expect(try Set(s.far()) == [p, q] && s.layout().tabs.count == 2 && s.t.there.call(.init(op: .sessions)).sessions?.isEmpty == true)
        // Beside one of that machine it runs there without being told.
        let r = try s.cx("do", "-e", "print(cx.block.open('terminal', nil, { beside = '\(q)' }))").out
        #expect(try s.kept?.hosts?[r] == "box")
        // With no place here it is that machine's own.
        let own = try s.cx("block", "open", "terminal", "--on", "box").out
        #expect(try s.kept?.panes.contains(own) == false && s.t.there.call(.init(op: .sessions)).sessions?.first?.panes == [own])
    }

    @Test func aBlockOfAnotherMachine() throws {
        let s = try Two(home: true), blocks = s.t.there.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: blocks, withIntermediateDirectories: true)
        try """
        return { about = "Greets.", state = { { "to", "text", "Whom" } },
          open = function(self) self:set { to = "you" } end,
          view = function(self) return { title = "Hello", text = self.state.to } end }
        """.write(toFile: blocks + "/greeting.lua", atomically: true, encoding: .utf8)
        let b = try s.cx("block", "open", "greeting", "--beside", s.near, "--on", "box")
        #expect(b.code == 0, "\(b.out)")
        #expect(try s.kept?.hosts == [b.out: "box"])
        #expect(try s.cx("block", "call", b.out, "view").out.contains("Hello"))
        #expect(try s.cx("block", "close", b.out).code == 0 && s.kept?.panes == [s.near])
    }

    private func eventually(_ body: () throws -> Bool) rethrows -> Bool {
        for _ in 0..<100 { if try body() { return true }; usleep(50_000) }
        return false
    }
}
