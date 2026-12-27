import CxCore
import Foundation
import Testing

/// `cx do` and init.lua, through the real programs.
@Suite struct LuaTests {
    typealias Harness = ServerTests.Harness

    private func lua(_ h: Harness, _ code: String, _ args: [String] = [], pane: String? = nil,
                     env: [String: String] = [:]) throws -> (out: String, code: Int32) {
        let f = h.dir.appendingPathComponent("t.lua")
        try code.write(to: f, atomically: true, encoding: .utf8)
        return try h.cx(["do", f.path] + args, pane: pane, env: env)
    }

    @Test func runsScripts() throws {
        let h = try Harness()
        #expect(try h.cx(["do", "-e", "print(1 + 1, ...)", "--json", "b"]).out == "2\t--json\tb")
        #expect(try lua(h, "print(arg[1], #arg); return 7", ["x"]) == ("x\t1", 7))
        #expect(try lua(h, "print 'é'; os.exit(3)") == ("é", 3))
        #expect(try h.cx(["do", "/no/such.lua"]).code == 2)
    }

    @Test func errorsNameTheLine() throws {
        let h = try Harness()
        func said(_ s: String) throws -> String { try lua(h, "local a = 1\n" + s).out }
        #expect(try said("error('no')").hasSuffix("t.lua:2: no"))
        #expect(try said("cx.read('nothere')").hasSuffix("t.lua:2: cx.read: no such pane: nothere"))
        #expect(try said("cx.run()").hasSuffix("t.lua:2: cx.run: name a pane"))
        #expect(try said("cx.wait('x', 5)").contains("t.lua:2: options are given as a table"))
        #expect(try said("cx.sleep('x')").contains("t.lua:2: cx.sleep: seconds must be"))
        #expect(try said("cx.action('x', function() end)").contains("t.lua:2: cx.action belongs in init.lua"))
        #expect(try said("cx.app('nope')").contains("is not one of"))
        #expect(try said("cx.app('new-tab')").hasSuffix("the app is not running"))
        #expect(try said("if").contains("t.lua:2:"))
        // Caught, it is a value like any other.
        #expect(try said("print(pcall(cx.read, 'nothere'))").hasPrefix("false\t"))
    }

    @Test func drivesPanes() throws {
        // One the harness starts has shell integration, which `run` reports by.
        let h = try Harness(), (p, _) = try h.start()
        let r = try lua(h, """
        local p = ...
        local seen = cx.events { event = "command", pane = p, timeout = 5 }
        local status, out = cx.run(p, "echo hi; false")
        print(status, out)
        print(seen().event)
        local q = cx.split(p, { down = true, command = "echo rea''dy" })
        print(cx.wait(q, { text = "ready", timeout = 5 }))
        print(cx.wait(q, { text = "never", timeout = 0.2 }))
        cx.send(q, "echo se''nt"); cx.key(q, "enter")
        print(cx.wait(q, { text = "sent", timeout = 5 }))
        cx.key(q, "h")
        """, [p])
        let last = r.out.components(separatedBy: "\ntrue\n").last ?? ""
        #expect(r.out.hasPrefix("1\thi\ncommand\ntrue\nfalse\ntrue\n"), "\(r.out)")
        #expect(last.hasSuffix("t.lua:11: cx.key: unknown key h"), "\(r.out)")
        #expect(r.code == 1)
        let more = try lua(h, """
        local p, s = cx.new("build box", { cwd = "/tmp", env = { GREETING = "hel" } })
        cx.send(p, "echo ${GREETING}lo", { enter = true })
        print(cx.wait(p, { text = "hello", timeout = 5 }))
        cx.rename("build box", "ci")
        cx.report("working", { pane = p, tool = "claude" })
        cx.sleep(0.2)
        local q = cx.split(p)
        cx.swap(p, q); cx.resize(q, "right", 25)
        local tree = cx.layout("ci")[1].tree
        print(tree.first.pane == q, tree.fraction)
        cx.move(q); print(#cx.layout("ci")); cx.kill(q)
        while #cx.layout("ci") > 1 do cx.sleep(0.05) end
        for _, x in ipairs(cx.sessions()) do if x.id == s then print(x.label, #x.panes) end end
        for _, x in ipairs(cx.panes()) do if x.id == p then print(x.agent.phase) end end
        local t = cx.tab("ci", { command = "exit" })
        print(cx.wait(t, { exit = true, timeout = 5 }))
        print(cx.exec("echo out; echo err >&2; exit 4"))
        cx.finish("ci")
        """)
        #expect(more.out == "true\ntrue\t0.75\n2\nci\t1\nworking\ntrue\n4\tout\nerr", "\(more.out)")
        #expect(more.code == 0)
    }

    @Test func panesHaveNamesInLuaToo() throws {
        let h = try Harness()
        let p = try h.cx(["new", "work"]).out
        #expect(try h.cx(["do", "-e", "cx.label(..., 'web')", p]).code == 0)
        #expect(try h.cx(["do", "-e", "cx.send('web', 'echo a-$((40+2))', { enter = true }) print(cx.wait('web', { text = 'a-42', timeout = 10 }))"]).out == "true")
        #expect(try h.cx(["do", "-e", "print(cx.block.inspect('web').type, cx.block.call('web', 'read').text:find('a-42') ~= nil)"]).out == "terminal\ttrue")
        // With no app to do it, it is refused and not unheard of.
        let zoom = try h.cx(["do", "-e", "cx.zoom('web')"])
        #expect(zoom.code != 0 && zoom.out.contains("no app is showing"), "\(zoom.out)")
        #expect(try h.cx(["do", "-e", "cx.label('web')"]).code == 0 && h.call(.init(op: .list)).panes?.first?.label == nil)
    }

    @Test func aMachineThatCannotBeReachedIsAnError() throws {
        let h = try Harness()
        let ssh = h.dir.path + "/ssh"
        // As ssh does it; `up` can be reached, whatever its command says.
        try "#!/bin/sh\ncase \"$*\" in *up*) for a; do :; done; exec sh -c \"$a\";; esac\necho 'ssh: no route' >&2; exit 255\n".write(toFile: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh)
        let no = try h.cx(["do", "-e", "cx.host('down').exec('true')"], env: ["CX_SSH": ssh])
        #expect(no.code != 0 && no.out.contains("no route"), "\(no.out)")
        let yes = try h.cx(["do", "-e", "print((cx.host('up').exec('exit 255')))"], env: ["CX_SSH": ssh])
        #expect(yes.code == 0 && yes.out == "255", "\(yes.out)")
    }

    @Test func eventsEndWithTheTime() throws {
        let h = try Harness()
        #expect(try lua(h, "for e in cx.events { timeout = 0.2 } do print(e.event) end print 'end'").out == "end")
    }

    private func configured(_ h: Harness, _ text: String) throws -> [String: String] {
        let f = h.dir.appendingPathComponent("init.lua")
        try text.write(to: f, atomically: true, encoding: .utf8)
        return ["CX_INIT": f.path]
    }

    /// One of the app's is asked of the app, and one of the user's own with
    /// the same name goes before it.
    @Test func theAppsActionsRunByName() throws {
        let h = try Harness(), env = try configured(h, #"cx.action("find", function() print "mine" end)"#)
        let r = try h.cx(["do", "--action", "zoom"], env: env)
        #expect(r.code == 1 && r.out.contains("cx.app: the app is not running"), "\(r)")
        #expect(try h.cx(["do", "--action", "find"], env: env).out == "mine")
        #expect(try h.cx(["do", "--action", "nothing"], env: env).out.contains("there is no action"))
    }

    @Test func actionsRunOnlyWhenAsked() throws {
        let h = try Harness(), (p, s) = try h.start()
        let env = try configured(h, """
        print "loading"
        cx.action("Note it", { icon = "bolt" }, function(ctx) print(ctx.pane, ctx.session, ctx.cwd); cx.send(ctx.pane, "x") end)
        cx.action("Fails", function() cx.read("nothere") end)
        cx.bind("cmd+shift+y", "Note it")
        cx.bind("ctrl+a > n", function() print "bound" end)
        cx.bind("cmd+r", cx.mode("resize", { h = "Note it", l = "split-right" }))
        """)
        let dump = try h.cx(["config", "dump"], env: env)
        let c = try JSONDecoder().decode(CxConfig.self, from: Data(dump.out.drop { $0 != "{" }.utf8))
        #expect(c.actions.filter { $0.hidden != true }.map(\.name) == ["Note it", "Fails"] && c.actions[0].icon == "bolt")
        #expect(c.keys.count == 5 && c.modes == ["resize"] && c.problems.isEmpty)
        #expect(try h.cx(["config", "check"], env: env).out.hasSuffix("2 actions, 5 keys, no problems"))
        #expect(try h.cx(["do", "--action", "Note it"], pane: p, env: env).out == "loading\n\(p)\t\(s)\t\(h.real)")
        #expect(try h.cx(["do", "--action", "key ctrl+a > n"], env: env).out.hasSuffix("bound"))
        let bad = try h.cx(["do", "--action", "Fails"], env: env)
        #expect(bad.code == 1 && bad.out.contains("init.lua:3: cx.read: no such pane"))
        #expect(try h.cx(["do", "--action", "Nope"], env: env).out.contains("there is no action “Nope”"))
    }

    @Test func checkSaysWhatIsWrong() throws {
        let h = try Harness()
        func check(_ s: String) throws -> (out: String, code: Int32) { try h.cx(["config", "check"], env: configured(h, s)) }
        let r = try check("""
        cx.bind("y", "split-right")
        cx.bind("cmd+y", "Nope")
        cx.bind("cmd+hello", "split-right")
        """)
        #expect(r.code == 1 && r.out.split(separator: "\n").map { $0.prefix(11) } == ["init.lua:1:", "init.lua:2:", "init.lua:3:"])
        #expect(try check("cx.new('x')").out.hasPrefix("init.lua:1: cx.new can't be used while init.lua is read"))
        #expect(try check("\n\nif").out.hasPrefix("init.lua:3:"))
        #expect(try h.cx(["config", "check"], env: ["CX_INIT": h.dir.path + "/none"]).code == 0)
    }
}
