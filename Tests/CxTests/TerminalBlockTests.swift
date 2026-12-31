import CxCore
import Foundation
import Testing

/// Blocks from files with a program on a screen: all that can be done with a
/// terminal can be done with them, and what the file adds besides.
@Suite struct TerminalBlockTests {
    typealias Harness = ServerTests.Harness

    /// Runs `cat`, or what it is told to, as often as it is told to.
    static let job = #"""
    return {
      about = "Runs a program.",
      takes = { { "command", "text", "What runs" }, { "times", "integer", "How often" } },
      state = { { "ran", "integer", "How often it has run", required = true }, { "last", "integer", "How it ended last" },
                { "heard", "text", "What an agent in it does" }, { "resume", "text", "What would take it up again" } },
      open = function(self, args, again)
        if not again then self:set { ran = 0 } end
      end,
      terminal = function(self)
        self:set { ran = self.state.ran + 1, resume = self.resume }
        return { command = self.args.command or "echo ready; cat", env = { NUMBER = tostring(self.state.ran) } }
      end,
      on = {
        ended = function(self, e)
          self:set { last = e.status }
          if self.state.ran < (self.args.times or 1) then self:start() elseif not self.args.times then self:finish() end
        end,
        agent = function(self, e) self:set { heard = e.phase or "gone" } end,
      },
      methods = {
        greet = { "Types a greeting", run = function(self) self:type("hello from lua", true) end },
        again = { "Starts it anew", run = function(self) self:start() end },
        other = { "Runs something else", run = function(self) self:start("echo another; cat") end },
        halt = { "Ends its program", effect = "end", run = function(self) self:stop() end },
        send = { "Types in capitals", takes = { { "text", "text", "What", required = true } },
          run = function(self, a) self:type(a.text:upper(), true) end },
      },
    }
    """#
    static let plain = #"return { about = "A program.", terminal = "echo up; read x; exit 7" }"#

    private func harness(_ files: [String: String] = ["job": job, "plain": plain], tools: String? = nil) throws -> Harness {
        let h = try Harness(home: true, bin: tools)
        let dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (name, code) in files { try code.write(toFile: "\(dir)/\(name).lua", atomically: true, encoding: .utf8) }
        return h
    }
    private func ask(_ h: Harness, _ q: BlockRequest) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try h.call(r)
    }
    private func open(_ h: Harness, _ type: String = "job", _ args: [String: JSON] = [:], beside: String? = nil) throws -> String {
        let r = try ask(h, .init(.open, type: type, args: .object(args), beside: beside))
        #expect(r.ok && r.contract?.isAttachable == true, "\(r.error ?? "")")
        return try #require(r.block)
    }
    private func call(_ h: Harness, _ id: String, _ method: String, _ args: [String: JSON] = [:]) throws -> Cx.Reply {
        try ask(h, .init(.call, id: id, method: method, args: .object(args)))
    }
    private func state(_ h: Harness, _ id: String) throws -> JSON? { try ask(h, .init(.list)).blocks?.first { $0.id == id }?.state }

    @Test func theContractHasBoth() throws {
        let h = try harness()
        let c = try #require(try ask(h, .init(.inspect, type: "job")).contract)
        #expect(c.isAttachable && c.isVisible)
        #expect(Set(["ran", "folder", "running", "pid"]).isSubset(of: c.state.map(\.name)))
        #expect(c.methods.filter { $0.name == "send" }.map(\.about) == ["Types in capitals"])
        #expect(Set(["greet", "read", "wait", "resize"]).isSubset(of: c.methods.map(\.name)))
        #expect(Set(["agent", "ended"]).isSubset(of: c.events.map(\.name)))
    }

    /// What PLUGINS.md shows is what works.
    @Test func theDocumentedServiceKeepsRunning() throws {
        let text = try String(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("PLUGINS.md").path, encoding: .utf8)
        let from = try #require(text.range(of: "-- ~/.config/conterm-x/blocks/service.lua\n")), to = try #require(text.range(of: "```", range: from.upperBound..<text.endIndex))
        let h = try harness(["service": String(text[from.upperBound..<to.lowerBound])])
        let id = try open(h, "service", ["command": .text("echo up; read x; exit $x")])
        try h.waitText(id, "up")
        #expect(try call(h, id, "send", ["text": .text("3"), "enter": .flag(true)]).ok)
        try h.wait("it to start again") { try state(h, id)?["starts"]?.integer == 2 && state(h, id)?["failed"]?.integer == 3 }
        try h.wait("the second run") { try h.text(id).components(separatedBy: "up").count == 3 }
        #expect(try call(h, id, "restart").ok)
        try h.wait("the third") { try h.text(id).components(separatedBy: "up").count == 4 }
        #expect(try call(h, id, "send", ["text": .text("0"), "enter": .flag(true)]).ok)
        try h.wait("it to end") { try state(h, id) == nil }
    }

    @Test func whatTheTerminalHasCantBeSaidAnew() throws {
        let h = try harness([
            "state": #"return { about = "x", terminal = "cat", state = { { "pid", "integer", "x" } } }"#,
            "event": #"return { about = "x", terminal = "cat", events = { agent = { "x" } } }"#,
            "ears": #"return { about = "x", terminal = "cat", on = { sneeze = function() end } }"#,
            "none": #"return { about = "x", on = { ended = function() end } }"#,
        ])
        for (type, why) in [("state", "the state “pid” already"), ("event", "the event “agent” already"), ("ears", "no sneeze"), ("none", "add terminal")] {
            let r = try ask(h, .init(.inspect, type: type))
            #expect(!r.ok && r.error?.contains(why) == true, "\(r.error ?? "no error")")
        }
    }

    @Test func itIsUsedLikeATerminal() throws {
        let h = try harness()
        let first = try h.start().pane, id = try open(h, beside: first)
        let a = try h.attach(id)
        _ = try a.until("ready")
        a.type("typed\r")
        _ = try a.until("typed")
        #expect(try call(h, id, "greet").ok)
        _ = try a.until("hello from lua")
        // Its own method goes before the terminal's, also for `cx send`.
        try h.send(id, "loud")
        try h.waitText(id, "LOUD")
        #expect(try call(h, id, "keys", ["keys": .list([.text("enter")])]).ok)
        let s = try #require(try state(h, id))
        #expect(s["ran"]?.integer == 1 && s["running"]?.flag == true && s["viewers"]?.integer == 1 && (s["pid"]?.integer ?? 0) > 0)

        let panes = try #require(try h.call(.init(op: .list)).panes)
        #expect(panes.contains { $0.id == id && $0.attached && $0.running == true && $0.type == "job" && $0.title == "job" })
        // Any app can show it as it would a terminal, without knowing its type.
        let all = try #require(try h.call(.init(op: .sessions)).sessions?.first { $0.panes.contains(first) })
        let session = try #require(try h.call(.init(op: .session, id: all.id)).sessions?.first)
        #expect(session.panes == [first, id])
        #expect(!String(decoding: session.layout ?? Data(), as: UTF8.self).contains("job"))
        #expect(try h.cx(["read", id]).out.contains("LOUD"))
    }

    @Test func anAgentInItIsHeard() throws {
        let h = try harness()
        let id = try open(h)
        try h.waitText(id, "ready")
        var r = Cx.Request(op: .report, id: id)
        r.agent = .init(tool: "claude", phase: .attention)
        #expect(try h.call(r).ok)
        try h.wait("the file to hear of it") { try state(h, id)?["heard"]?.text == "attention" }
        #expect(try state(h, id)?["agent"]?["tool"]?.text == "claude")
    }

    @Test func whoLooksOnStaysWhenItStartsAgain() throws {
        let h = try harness()
        let id = try open(h, "job", ["command": .text("echo run $NUMBER; read x; exit 4"), "times": .integer(2)])
        let a = try h.attach(id)
        _ = try a.until("run 1")
        a.type("\r")
        _ = try a.until("run 2")
        #expect(try state(h, id)?["last"]?.integer == 4)
        a.type("\r")
        // The last time it stays, with what was on its screen.
        try h.wait("the end") { try state(h, id)?["running"]?.flag == false }
        #expect(try h.text(id).contains("run 1") && h.text(id).contains("run 2"))
        #expect(try call(h, id, "keys", ["keys": .list([.text("enter")])]).error == "its program has ended")
        #expect(try call(h, id, "other").ok)
        _ = try a.until("another")
        a.type("still here\r")
        _ = try a.until("still here")
    }

    /// One that is killed can't leave the screen as it found it.
    @Test func aFullScreenProgramLeavesNothingOn() throws {
        let h = try harness()
        let full = #"echo run $NUMBER; [ $NUMBER = 1 ] && printf '\033[?1049h\033[?1003h\033[?25lfull'; read x; exit 1"#
        let id = try open(h, "job", ["command": .text(full), "times": .integer(2)])
        let a = try h.attach(id)
        _ = try a.until("full")
        a.type("\r")
        let after = String(decoding: try a.until("run 2"), as: UTF8.self)
        #expect(after.contains("\u{1b}[?1049l") && after.contains("\u{1b}[?1003l") && after.contains("\u{1b}[?25h"))
        try h.wait("both runs, one after the other") {
            let t = try h.text(id)
            return !t.contains("full") && t.range(of: "run 1").map { t[$0.upperBound...].contains("run 2") } == true
        }
    }

    @Test func waitingForOneThatHasNotStartedYet() throws {
        let h = try Harness(home: true), file = h.dir.path + "/slow.lua"
        try "return { about = \"Slow\", terminal = function() cx.sleep(1) return \"echo rea''dy; cat\" end }".write(toFile: file, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", file]).out, before = try h.call(.init(op: .server)).server?.pid
        var r = Cx.Request(op: .wait, id: id)
        r.until = .text; r.text = "ready"
        #expect(try h.call(r).ok)
        #expect(try h.call(.init(op: .server)).server?.pid == before)
    }

    @Test func startingAnewEndsWhatRuns() throws {
        let h = try harness()
        let id = try open(h)
        try h.waitText(id, "ready")
        let before = try state(h, id)?["pid"]?.integer
        #expect(try call(h, id, "again").ok)
        try h.wait("another program") { let p = try state(h, id)?["pid"]?.integer; return p != before && (p ?? 0) > 0 }
        #expect(try state(h, id)?["ran"]?.integer == 2 && state(h, id)?["last"] == nil)
    }

    @Test func withoutMoreToSayItEndsWithItsProgram() throws {
        let h = try harness()
        let first = try h.start().pane, id = try open(h, "plain", beside: first)
        let a = try h.attach(id)
        _ = try a.until("up")
        a.type("\r")
        var code: Int32?
        while let (k, d) = try a.next() { if k == .exit { code = Int32(d[d.startIndex]); break } }
        #expect(code == 7)
        try h.wait("it to be gone") { try state(h, id) == nil }
        var r = Cx.Request(op: .wait, id: id)
        r.until = .exit
        #expect(try h.call(r).exitCode == 7)
        try h.wait("its place to be gone") { try h.call(.init(op: .sessions)).sessions?.first?.panes == [first] }
    }

    @Test func itsFileCanEndIt() throws {
        let h = try harness()
        let id = try open(h)
        try h.waitText(id, "ready")
        // Its program ends, and with nothing left to run the file ends it.
        #expect(try call(h, id, "halt").ok)
        try h.wait("it to be gone") { try state(h, id) == nil }
        let other = try open(h)
        try h.waitText(other, "ready")
        #expect(try ask(h, .init(.close, id: other)).ok)
        try h.wait("the other too") { try state(h, other) == nil }
    }

    @Test func itsProgramOutlivesTheServer() throws {
        let h = try harness()
        let id = try open(h)
        try h.send(id, "before")
        try h.waitText(id, "BEFORE")
        let pid = try state(h, id)?["pid"]?.integer
        // Changes of the state are written half a second after the first.
        usleep(800_000)
        try h.replaceServer()
        try h.waitText(id, "BEFORE")
        #expect(try state(h, id)?["pid"]?.integer == pid)
        #expect(try call(h, id, "greet").ok)
        try h.waitText(id, "hello from lua")
        #expect(try state(h, id)?["ran"]?.integer == 1)
    }

    @Test func afterARestartItRunsAgainUnderItsHistory() throws {
        let h = try harness()
        let id = try open(h, beside: try h.start().pane)
        try h.waitText(id, "ready")
        try h.send(id, "before")
        try h.waitText(id, "BEFORE")
        try h.restart()
        let a = try h.attach(id)
        _ = try a.until("ready")
        try h.wait("its second run") { try state(h, id)?["ran"]?.integer == 2 }
        // The first is from before, and there as soon as it is attached.
        try h.wait("both runs on its screen") {
            let text = try h.text(id)
            return text.contains("BEFORE") && text.components(separatedBy: "ready").count == 3
        }
    }

    // MARK: What needs no process of its own

    private func hosts(_ h: Harness) throws -> Int {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-axww", "-o", "args"]; p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return text.split(separator: "\n").filter { $0.contains("block host \(h.dir.path)") }.count
    }

    @Test func aProgramThatIsOnlyDeclaredKeepsNoProcess() throws {
        let h = try harness()
        let id = try open(h, "plain")
        try h.waitText(id, "up")
        try h.wait("its file to be let go") { try hosts(h) == 0 }
        #expect(try state(h, id)?["running"] == .flag(true))
        // One that has something to do stays.
        _ = try open(h, "job")
        #expect(try hosts(h) == 1)
        #expect(try call(h, id, "send", ["text": .text("x"), "enter": .flag(true)]).ok)
        try h.wait("it to end with its program") { try state(h, id) == nil }
    }

    @Test func aDeclaredShellIsOneToTypeIn() throws {
        let h = try harness(["mine": #"return { about = "x", terminal = { shell = "/bin/sh", folder = "/usr", env = { FROM = "file" } } }"#])
        let id = try open(h, "mine")
        #expect(try call(h, id, "send", ["text": .text("echo \"<$FROM $PWD>\""), "enter": .flag(true)]).ok)
        try h.waitText(id, "<file /usr>")
    }

    /// `terminal.lua` in the user's folder, from the next terminal on.
    @Test func aNewTerminalIsAsTheUsersFileSays() throws {
        let h = try harness([:]), path = h.dir.path + "/.config/conterm-x/blocks/terminal.lua"
        func says(_ r: Cx.Request, _ text: String) throws {
            let id = try #require(try h.call(r).pane)
            var send = Cx.Request(op: .send)
            send.id = id; send.text = "echo \"<$FROM $PWD>\"\r"
            #expect(try h.call(send).ok)
            do { try h.waitText(id, text) } catch {
                var read = Cx.Request(op: .read)
                read.id = id
                Issue.record("\((try? String(contentsOfFile: path, encoding: .utf8)) ?? "no file"): \(try h.call(read).text ?? "")")
                throw error
            }
        }
        var new = Cx.Request(op: .new)
        new.cwd = "/"
        try says(new, "< />")
        try #"return { about = "x", terminal = { folder = "/usr", env = { FROM = "file" } } }"#.write(toFile: path, atomically: true, encoding: .utf8)
        try says(new, "<file />")
        new.cwd = nil
        try says(new, "<file /usr>")
        // What was asked for by name goes first.
        new.set = ["FROM": "asked"]
        try says(new, "<asked /usr>")
        #expect(try ask(h, .init(.inspect, type: "terminal")).contract?.type == "terminal")
        // Nobody is left without a terminal.
        for wrong in ["return {", #"return { about = "x", terminal = "true" }"#, #"return { about = "x", terminal = { shell = "/no/such" } }"#,
                      #"return { about = "x", terminal = {}, view = function() return {} end }"#] {
            try wrong.write(toFile: path, atomically: true, encoding: .utf8)
            new.set = nil; new.cwd = "/"
            try says(new, "< />")
            #expect(try ask(h, .init(.inspect, type: "terminal")).ok == false)
        }
        try FileManager.default.removeItem(atPath: path)
        try says(new, "< />")
    }

    /// A terminal opened beside a program takes over its environment, without
    /// what the program was given for itself.
    @Test func whatWasMeantForOneTerminalStaysThere() throws {
        let h = try harness()
        let program = try open(h, "job", ["command": .text("echo \"<$NUMBER>\"; cat")], beside: try h.start().pane)
        try h.waitText(program, "<1>")
        var new = Cx.Request(op: .new)
        new.cwd = "/"; new.set = ["NUMBER": "2"]
        let given = try #require(try h.call(new).pane)
        for (beside, own) in [(program, nil), (given, "2")] {
            if let own {
                try h.send(beside, "echo \"<$NUMBER>\"\r")
                try h.waitText(beside, "<\(own)>")
            }
            var split = Cx.Request(op: .split, id: beside)
            split.cwd = "/"
            let shell = try #require(try h.call(split).pane)
            try h.send(shell, "echo \"<$NUMBER>\"\r")
            try h.waitText(shell, "<>")
        }
    }

    // MARK: Neovim

    /// `CX_TEST_NVIM` names one that isn't in the PATH.
    static let nvim: String? = {
        let env = ProcessInfo.processInfo.environment
        let all = [env["CX_TEST_NVIM"]].compactMap { $0 } + (env["PATH"] ?? "").split(separator: ":").map { $0 + "/nvim" }
        return all.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// The block that comes with Conterm X, with another program in it.
    private func editor(_ program: String, tools: String? = nil) throws -> Harness {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/blocks/nvim.lua")
        let code = try String(contentsOf: file, encoding: .utf8), run = "start(self, \"nvim\")"
        #expect(code.contains(run))
        return try harness(["nvim": code.replacingOccurrences(of: run, with: "start(self, \"\(program)\")")], tools: tools)
    }

    private func soon(_ what: String, _ body: () throws -> Bool) throws {
        for _ in 0..<100 {
            if try body() { return }
            usleep(100_000)
        }
        Issue.record("never: \(what)")
    }

    @Test(.enabled(if: nvim != nil)) func neovimSaysWhatItHasOpenAndIsTold() throws {
        let h = try editor("\(#require(Self.nvim)) --clean"), file = h.dir.path + "/it's.txt"
        try "one\ntwo\nthrée four\n".write(toFile: file, atomically: true, encoding: .utf8)
        let id = try open(h, "nvim", ["file": .text(file), "line": .integer(2)])
        try soon("the file it began with") {
            let s = try state(h, id)
            return s?["file"]?.text?.hasSuffix("/it's.txt") == true && s?["line"]?.integer == 2 && s?["modified"]?.flag == false
        }
        #expect(try call(h, id, "open", ["line": .integer(3), "column": .integer(4)]).ok)
        try soon("the place") { try state(h, id)?["line"]?.integer == 3 && state(h, id)?["column"]?.integer == 4 }

        #expect(try call(h, id, "command", ["line": .text("call setline(1, 'new')")]).ok)
        try soon("a change") { try state(h, id)?["modified"]?.flag == true && state(h, id)?["unsaved"]?.integer == 1 }
        #expect(try call(h, id, "lines", ["to": .integer(2)]).result?["text"]?.text == "new\ntwo")
        #expect(try String(contentsOfFile: file, encoding: .utf8).hasPrefix("one"))
        #expect(try call(h, id, "save", [:]).ok)
        #expect(try String(contentsOfFile: file, encoding: .utf8).hasPrefix("new"))
        try soon("nothing left to save") { try state(h, id)?["unsaved"]?.integer == 0 }

        let wrong = try call(h, id, "command", ["line": .text("nosuch")])
        #expect(!wrong.ok && wrong.error?.contains("E492") == true, "\(wrong)")
        _ = try? call(h, id, "command", ["line": .text("qa")])
        try soon("its end") { try state(h, id) == nil }
    }

    /// An app that draws it asks Neovim itself, over the server.
    @Test(.enabled(if: nvim != nil)) func neovimCanBeDrawnByAnApp() throws {
        let h = try editor("\(#require(Self.nvim)) --clean"), id = try open(h, "nvim")
        let a = ServerTests.Attached(fd: try #require(try CxSocket.connect(h.socket)))
        var r = Cx.Request(op: .attach, id: id)
        r.stream = "nvim"; r.size = .init(cols: 90, rows: 30)
        _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
        let (_, d) = try #require(try a.next())
        #expect(try JSONDecoder().decode(Cx.Reply.self, from: d).ok)
        // [0, 1, "nvim_eval", ["6*7"]] in MessagePack, and [1, 1, nil, 42].
        _ = CxSocket.writeAll(a.fd, Cx.frame(.input, Data([0x94, 0, 1, 0xA9] + "nvim_eval".utf8 + [0x91, 0xA3] + "6*7".utf8)))
        while let (kind, d) = try a.next() {
            guard kind == .output else { continue }
            #expect(d == Data([0x94, 1, 1, 0xC0, 42]))
            return
        }
        Issue.record("no answer")
    }

    @Test(.enabled(if: nvim != nil)) func theNeovimBlockKeepsToTheContract() throws {
        let h = try editor("\(#require(Self.nvim)) --clean")
        let r = try h.cx(["block", "check", h.dir.path + "/.config/conterm-x/blocks/nvim.lua"])
        #expect(r.code == 0, "\(r.out)")
    }

    /// The tools as they are in the app, with a Neovim beside them that only says
    /// what it was started with.
    private func toolsWithNeovim() throws -> URL {
        let all = URL(fileURLWithPath: "/tmp/cxt-app-\(UUID().uuidString.prefix(8))"), bin = all.appendingPathComponent("Resources/nvim/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: all.appendingPathComponent("Helpers"), withIntermediateDirectories: true)
        for tool in ["cx", "cxd", "cx-hold"] {
            // Linked where that is possible: the system looks a new program over before it runs.
            let from = Harness.bin + "/" + tool, to = all.path + "/Helpers/" + tool
            do { try FileManager.default.linkItem(atPath: from, toPath: to) } catch { try FileManager.default.copyItem(atPath: from, toPath: to) }
        }
        try Harness.script("#!/bin/sh\necho \"it is ours\"; for a; do echo \"<$a>\"; done; exec sleep 60\n", at: bin.path + "/nvim")
        return all
    }

    @Test func aMachineWithoutNeovimHasTheOneThatCameAlong() throws {
        let tools = try toolsWithNeovim()
        defer { try? FileManager.default.removeItem(at: tools) }
        let h = try editor("no-such-nvim", tools: tools.path + "/Helpers")
        let id = try open(h, "nvim", ["file": .text("/tmp/it's.txt"), "line": .integer(2)])
        try h.waitText(id, "</tmp/it's.txt>")
        let all = try h.text(id)
        #expect(all.contains("it is ours") && all.contains("<+2>") && !all.contains("not installed"), "\(all)")
    }

    @Test func onlyWhatCameAlongIsFound() throws {
        let tools = try toolsWithNeovim()
        defer { try? FileManager.default.removeItem(at: tools) }
        let helpers = tools.path + "/Helpers"
        #expect(CxTools.bundled("nvim", tools: helpers) == tools.path + "/Resources/nvim/bin/nvim")
        #expect(CxTools.bundled("vim", tools: helpers) == nil && CxTools.bundled("../nvim", tools: helpers) == nil && CxTools.bundled("", tools: helpers) == nil)
        #expect(CxTools.bundled("nvim", tools: Harness.bin) == nil)
    }

    /// In the pane as well as to who calls it.
    @Test func aMachineWithoutNeovimSaysSo() throws {
        let h = try editor("no-such-nvim"), id = try open(h, "nvim")
        try h.waitText(id, "Neovim is not installed here")
        let r = try call(h, id, "lines", [:])
        #expect(!r.ok && r.error?.contains("no nvim") == true, "\(r)")
    }
}
