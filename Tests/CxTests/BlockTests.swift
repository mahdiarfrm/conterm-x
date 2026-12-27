import CxCore
import Foundation
import Testing

/// Blocks of every type, over the same requests.
@Suite struct BlockTests {
    typealias Harness = ServerTests.Harness

    static let counter = #"""
    local ui = cx.ui
    return {
      about = "Counts.",
      takes = { { "start", "integer", "Where it begins" } },
      state = { { "count", "integer", "How far it is", required = true }, { "note", "text", "A remark" } },
      methods = {
        add = { "Adds to it",
          takes = { { "by", "integer", "How much", required = true } },
          gives = { { "count", "integer", "How far it is now", required = true } },
          run = function(self, a)
            self:set { count = self.state.count + a.by }
            if self.state.count >= 10 then self:tell("full", { count = self.state.count }) end
            return { count = self.state.count }
          end },
        slow = { "Answers from a command", effect = "look", gives = { { "text", "text", "What it said" } },
          run = function(self, a, done)
            ui.exec("sleep 0.3; echo said", function(status, out) done { text = out } end)
            return self.later
          end },
        note = { "Sets or clears the remark", takes = { { "text", "text", "The remark" } },
          run = function(self, a) if a.text then self:set { note = a.text } else self:clear("note") end end },
        wrong = { "Breaks its word", run = function(self) self:set { count = "many" } end },
        lies = { "Gives something else", gives = { { "n", "integer", "A number" } }, run = function() return { n = "x" } end },
        crash = { "Ends its program", run = function() os.exit(3) end },
        hang = { "Never comes back", run = function() while true do end end },
      },
      events = { full = { "It has reached ten", gives = { { "count", "integer", "How far it is" } } } },
      open = function(self, a, again)
        if not again then self:set { count = a.start or 0 } end
        print("opened")
      end,
    }
    """#

    private func harness(_ files: [String: String] = ["counter": counter], env: [String: String] = [:]) throws -> Harness {
        // The server reads its folder from here; each harness has its own.
        let h = try Harness(home: true, env: env)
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
    private func open(_ h: Harness, _ type: String = "counter", _ args: JSON = .object([:])) throws -> String {
        let r = try ask(h, .init(.open, type: type, args: args))
        #expect(r.ok, "\(r.error ?? "")")
        return try #require(r.block)
    }
    private func call(_ h: Harness, _ id: String, _ method: String, _ args: [String: JSON] = [:]) throws -> Cx.Reply {
        try ask(h, .init(.call, id: id, method: method, args: .object(args)))
    }
    private func info(_ h: Harness, _ id: String) throws -> BlockInfo? { try ask(h, .init(.list)).blocks?.first { $0.id == id } }

    // MARK: The contract

    @Test func valuesAreHeldToTheirFields() throws {
        let f: [BlockContract.Field] = [.init("n", .integer, "a", required: true), .init("s", .text, "b", options: ["x", "y"]), .init("l", .list, "c")]
        #expect(try f.check(.object(["n": .number(3), "l": .object([:])]), of: "it") == .object(["n": .integer(3), "l": .list([])]))
        for (v, why) in [(["s": JSON.text("x")], "it needs n: a"), (["n": .integer(1), "s": .text("z")], "s of it must be one of x, y"),
                         (["n": .number(1.5)], "n of it must be a whole number"), (["n": .integer(1), "m": .null], "it has no “m”; it has n, s, l")] {
            do { _ = try f.check(.object(v), of: "it"); Issue.record("took \(v)") } catch { #expect("\(error)" == why) }
        }
        #expect(try f.check(.object(["s": .null]), of: "it", partly: true) == .object(["s": .null]))
        #expect(f.schema["required"] == .list([.text("n")]))
        #expect(f[0].read("12") == .integer(12) && f[0].read("x") == nil && f[1].read("x") == .text("x"))
    }

    @Test func namesCanBeFilesAndArguments() {
        for good in ["a", "file-list", "x_2"] { #expect(BlockContract.isName(good)) }
        for bad in ["", "../x", "A", "2x", "a b", "é", "a/b", String(repeating: "a", count: 65)] { #expect(!BlockContract.isName(bad)) }
    }

    // MARK: Terminals

    @Test func aTerminalIsABlock() throws {
        let h = try harness()
        let c = try #require(try ask(h, .init(.inspect, type: "terminal")).contract)
        #expect(c.problem == nil && c.type == "terminal")
        let id = try open(h, "terminal", .object(["name": .text("work")]))
        let r = try call(h, id, "run", ["command": .text("echo out-$((40+2))")])
        #expect(r.ok, "\(r.error ?? "")")
        #expect(try call(h, id, "send", ["text": .text("echo typed-$((1+1))"), "enter": .flag(true)]).ok)
        #expect(try call(h, id, "wait", ["until": .text("text"), "text": .text("\ntyped-2")]).ok)
        #expect(try call(h, id, "read").result?["text"]?.text?.contains("out-42") == true)
        #expect(try call(h, id, "resize", ["cols": .integer(90), "rows": .integer(20)]).ok)
        #expect(try call(h, id, "rename", ["name": .text("mine")]).ok)
        let state = try #require(try info(h, id)).state
        #expect(state["name"] == .text("mine") && state["size"]?["cols"] == .integer(90))
        // Nothing in it that the contract doesn't name.
        #expect((try? c.state.check(state, of: "the state")) != nil, "\(state)")
        #expect(try h.call(.init(op: .list)).panes?.first { $0.id == id }?.label == "mine")
        let a = try h.attach(id)
        #expect(try call(h, id, "resize", ["cols": .integer(50), "rows": .integer(20)]).error == "its size is that of the terminals showing it")
        withExtendedLifetime(a) {}
        #expect(try call(h, id, "fly").error?.hasPrefix("a terminal has no method “fly”") == true)
        #expect(try call(h, id, "keys", ["keys": .list([.text("hyper")])]).error == "unknown key hyper")
        #expect(try ask(h, .init(.close, id: id)).ok)
        try h.wait("closed") { try info(h, id) == nil }
    }

    // MARK: Files

    @Test func aFileMakesAType() throws {
        let h = try harness()
        #expect(try ask(h, .init(.types)).types?.map(\.type).prefix(2) == ["terminal", "counter"])
        let c = try #require(try ask(h, .init(.inspect, type: "counter")).contract)
        #expect(c.methods.map(\.name) == ["add", "crash", "hang", "lies", "note", "slow", "wrong"] && c.methods.last?.effect == .act)
        #expect(try ask(h, .init(.list)).blocks?.isEmpty == true)
        let id = try open(h, "counter", .object(["start": .integer(5)]))
        #expect(try call(h, id, "add", ["by": .integer(2)]).result == .object(["count": .integer(7)]))
        #expect(try info(h, id)?.state == .object(["count": .integer(7)]))
        #expect(try call(h, id, "slow").result?["text"] == .text("said\n"))
        #expect(try call(h, id, "add", ["by": .text("x")]).error == "by of add must be a whole number")
        #expect(try call(h, id, "add").error == "add needs by: How much")
        #expect(try ask(h, .init(.open, type: "counter", args: .object(["stop": .integer(1)]))).error?.contains("has no “stop”") == true)
        // Not a pane: older apps would take it for a shell.
        #expect(try h.call(.init(op: .list)).panes?.isEmpty == true)
    }

    @Test func aBlockIsHeldToItsContract() throws {
        let h = try harness()
        let id = try open(h)
        let wrong = try #require(try call(h, id, "wrong").error)
        #expect(wrong.contains("counter.lua:") && wrong.hasSuffix("count of the state must be a whole number"), "\(wrong)")
        #expect(try call(h, id, "lies").error?.hasSuffix("n of what lies gives must be a whole number") == true)
        #expect(try info(h, id)?.state == .object(["count": .integer(0)]))
    }

    @Test func aBrokenFileSaysWhy() throws {
        let h = try harness(["syntax": "return {", "number": "return 5", "empty": "return { state = { { \"x\", \"thing\", \"?\" } }, about = \"a\" }",
                             "unset": "return { about = \"a\", state = { { \"x\", \"text\", \"The x\", required = true } } }"])
        for (type, why) in [("syntax", "syntax.lua:1:"), ("number", "must return a table"), ("empty", "x in state must be text, integer"), ("nothing", "there is no type of block “nothing”"),
                            ("../x", "there is no type"), ("unset", "the state needs x: The x")] {
            let r = try ask(h, .init(.open, type: type))
            #expect(!r.ok && r.error?.contains(why) == true, "\(type): \(r.error ?? "opened")")
        }
        #expect(try ask(h, .init(.list)).blocks?.isEmpty == true)
    }

    @Test func aCrashIsItsOwn() throws {
        let h = try harness()
        let id = try open(h, "counter", .object(["start": .integer(3)])), other = try open(h)
        #expect(try call(h, id, "crash").error == "its program ended")
        #expect(try info(h, id)?.problem == "its program ended")
        #expect(try call(h, other, "add", ["by": .integer(1)]).ok)
        // The next call starts it again, with its state.
        #expect(try call(h, id, "add", ["by": .integer(1)]).result?["count"] == .integer(4))
        #expect(try info(h, id)?.problem == nil)
    }

    @Test func oneThatHangsHoldsUpNothing() throws {
        let h = try harness()
        let id = try open(h)
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        var r = Cx.Request(op: .block)
        r.block = .init(.call, id: id, method: "hang")
        _ = CxSocket.writeAll(fd, try Cx.frame(json: r))
        let began = Date()
        #expect(try hosts(h) == 1)
        #expect(try h.call(.init(op: .ping)).ok && -began.timeIntervalSinceNow < 1)
        #expect(try ask(h, .init(.close, id: id)).ok)
        #expect(try info(h, id) == nil)
        try h.wait("its process gone") { try self.hosts(h) == 0 }
    }
    private func hosts(_ h: Harness) throws -> Int {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-f", "cx block host \(h.dir.path)/"]
        p.standardOutput = out
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return d.split(separator: 0x0A).count
    }

    @Test(arguments: [SIGKILL, SIGTERM]) func aBlockOutlivesItsServer(_ how: Int32) throws {
        let h = try harness()
        let id = try open(h, "counter", .object(["start": .integer(5)]))
        #expect(try call(h, id, "add", ["by": .integer(2)]).ok)
        #expect(try call(h, id, "note", ["text": .text("mine")]).ok)
        usleep(800_000)
        try h.replaceServer(how)
        #expect(try info(h, id)?.state == .object(["count": .integer(7), "note": .text("mine")]))
        #expect(try call(h, id, "add", ["by": .integer(1)]).result?["count"] == .integer(8))
        #expect(try ask(h, .init(.close, id: id)).ok)
        // Taken off the disk on a queue of its own.
        try h.wait("its record to go") { !FileManager.default.fileExists(atPath: h.socket + "-blocks/" + id + ".json") }
        try h.replaceServer(how)
        #expect(try ask(h, .init(.list)).blocks?.isEmpty == true)
    }

    // MARK: Events

    private final class Watch {
        let a: ServerTests.Attached
        var first: Cx.Reply?
        init(_ h: Harness, blocks: Bool = true, others: Bool = false, after: UInt64? = nil, journal: String? = nil) throws {
            a = ServerTests.Attached(fd: try #require(try CxSocket.connect(h.socket)))
            var r = Cx.Request(op: .watch)
            r.blocks = blocks; r.others = others; r.after = after; r.journal = journal
            _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
            first = try a.next().map { try JSONDecoder().decode(Cx.Reply.self, from: $0.1) }
        }
        func next(_ ms: Int32 = 3000) throws -> Cx.Event? { try a.next(timeoutMS: ms).map { try JSONDecoder().decode(Cx.Event.self, from: $0.1) } }
        func until(_ name: String) throws -> [Cx.Event] {
            var all: [Cx.Event] = []
            while let e = try next() { all.append(e); if e.name == name { return all } }
            throw CxSocket.Failure("never told of \(name): \(all)")
        }
    }

    @Test func whatHappensIsTold() throws {
        let h = try harness()
        let w = try Watch(h), plain = try Watch(h, blocks: false), both = try Watch(h, blocks: false, others: true)
        let id = try open(h)
        #expect(try w.until("opened").last?.data == .object(["type": .text("counter")]))
        _ = try call(h, id, "add", ["by": .integer(12)])
        let all = try w.until("full")
        #expect(all.map(\.name) == ["changed", "full"] && all[0].data == .object(["state": .object(["count": .integer(12)])]))
        #expect(all.allSatisfy { $0.block == id })
        _ = try call(h, id, "note", ["text": .text("a")])
        _ = try call(h, id, "note")
        _ = try w.until("changed")
        #expect(try w.until("changed").last?.data == .object(["state": .object(["note": .null])]))
        _ = try ask(h, .init(.close, id: id))
        _ = try w.until("closed")
        // One that asked for panes hears nothing of all this.
        #expect(try plain.next(200) == nil)
        // One that shows them all hears of a terminal once, as a pane.
        let shell = try h.start("").pane
        _ = try h.call(.init(op: .kill, id: shell))
        var heard: [String] = []
        while let e = try both.next(700) { heard.append(e.event == .block ? "\(e.name ?? "") \(e.block == id)" : "\(e.event)") }
        #expect(heard.first == "opened true" && heard.contains("closed true") && heard.contains("placed") && heard.contains("exited"), "\(heard)")
        #expect(!heard.contains { $0.hasSuffix("false") }, "\(heard)")
    }

    @Test func oneThatWasAwayIsToldWhatItMissed() throws {
        let h = try harness()
        let id = try open(h)
        var w: Watch? = try Watch(h)
        let journal = try #require(w?.first?.journal)
        _ = try call(h, id, "add", ["by": .integer(1)])
        let seen = try #require(try w?.until("changed").last?.number)
        w = nil
        for _ in 0..<3 { _ = try call(h, id, "add", ["by": .integer(1)]) }
        let back = try Watch(h, after: seen, journal: journal)
        #expect(back.first?.missed == false)
        let old = try (0..<3).map { _ in try #require(try back.next()) }
        #expect(old.map { $0.data?["state"]?["count"] } == [.integer(2), .integer(3), .integer(4)])
        #expect(old.map { $0.number ?? 0 } == old.map { $0.number ?? 0 }.sorted() && old[0].number! > seen)
        _ = try call(h, id, "add", ["by": .integer(1)])
        #expect(try back.next()?.data?["state"]?["count"] == .integer(5))
        // Another server's numbers mean nothing here.
        #expect(try Watch(h, after: seen, journal: "x").first?.missed == true)
        #expect(try Watch(h, after: 1 << 40, journal: journal).first?.missed == true)
    }

    /// An update replaces the server; who watches goes on where it was.
    @Test func theJournalGoesOnWithTheNextServer() throws {
        let h = try harness(), s = try h.start(), id = try open(h)
        let first = try #require(try Watch(h).first)
        _ = try call(h, id, "add", ["by": .integer(1)])
        let pid = try #require(try h.call(.init(op: .list)).panes?.first { $0.id == s.pane }?.pid)
        try h.replaceServer(SIGTERM) { kill(pid, SIGKILL); usleep(200_000) }
        let back = try Watch(h, after: first.number, journal: first.journal)
        #expect(back.first?.missed == false && back.first?.journal == first.journal)
        #expect(try back.until("changed").last?.data?["state"]?["count"] == .integer(1))
        // The shell ended while nobody was there.
        let panes = try Watch(h, blocks: false, after: first.number, journal: first.journal)
        #expect(try #require(try panes.next()).event == .exited)
        // One that was killed may have told of more than it left word of.
        try h.replaceServer(SIGKILL, abrupt: true)
        #expect(try Watch(h, after: first.number, journal: first.journal).first?.missed == true)
    }

    @Test func whatIsForgottenIsAdmitted() throws {
        let h = try harness()
        let id = try open(h)
        let first = try Watch(h).first
        let note = String(repeating: "n", count: 200_000)
        for i in 0..<4 { _ = try call(h, id, "note", ["text": .text("\(i)" + note)]) }
        #expect(try Watch(h, after: first?.number, journal: first?.journal).first?.missed == true)
    }

    // MARK: cx

    @Test func theDocumentedExampleWorks() throws {
        let text = try String(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("PLUGINS.md").path, encoding: .utf8)
        let from = try #require(text.range(of: "-- ~/.config/conterm-x/blocks/counter.lua\n")), to = try #require(text.range(of: "```", range: from.upperBound..<text.endIndex))
        let h = try harness(["counter": String(text[from.upperBound..<to.lowerBound])])
        let w = try Watch(h)
        let id = try open(h, "counter", .object(["start": .integer(5)]))
        #expect(try h.cx(["block", "call", id, "add", "by=2"]).out == "7")
        _ = try call(h, id, "add", ["by": .integer(3)])
        #expect(try w.until("full").last?.block == id)
    }

    @Test func cxUsesAnyBlock() throws {
        let h = try harness()
        #expect(try h.cx(["block", "types"]).out.contains("terminal  built in"))
        let described = try h.cx(["block", "inspect", "counter"]).out
        #expect(described.contains("add  (acts)  Adds to it") && described.contains("by  integer, required.  How much"), "\(described)")
        let id = try h.cx(["block", "open", "counter", "start=4"]).out
        #expect(UUID(uuidString: id) != nil, "\(id)")
        #expect(try h.cx(["block", "call", id, "add", "by=3"]).out == "7")
        #expect(try h.cx(["block", "call", String(id.prefix(8)), "add", #"{"by":1}"#, "--json"]).out.contains("\"count\" : 8"))
        let bad = try h.cx(["block", "call", id, "add", "by=x"])
        #expect(bad.code == 64 && bad.out == "cx: by must be a whole number")
        #expect(try h.cx(["block", "list"]).out.contains("counter"))
        let lua = try h.cx(["do", "-e", "local b = cx.block.open('counter', { start = 1 }); print(cx.block.call(b, 'add', { by = 1 }).count); cx.block.close(b)"])
        #expect(lua.out == "2" && lua.code == 0, "\(lua)")
        #expect(try h.cx(["block", "close", id]).code == 0)
        #expect(try h.cx(["block", "list"]).out == "")
    }
}
