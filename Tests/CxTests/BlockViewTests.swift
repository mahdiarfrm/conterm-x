import CxCore
import Foundation
import Testing

/// Blocks that can be seen: what they say of themselves, where they are put,
/// and how a terminal draws them.
@Suite struct BlockViewTests {
    typealias Harness = ServerTests.Harness
    private static let files = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/blocks/files.lua").path

    /// `files` is put where anyone's blocks go, so it has nothing they haven't.
    private func harness(_ more: [String: String] = [:]) throws -> Harness {
        let h = try Harness(home: true)
        let dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.files, toPath: dir + "/files.lua")
        for (name, code) in more { try code.write(toFile: "\(dir)/\(name).lua", atomically: true, encoding: .utf8) }
        for d in ["work/sub", "work/.git"] { try FileManager.default.createDirectory(atPath: h.dir.path + "/" + d, withIntermediateDirectories: true) }
        try "hello".write(toFile: h.dir.path + "/work/note.txt", atomically: true, encoding: .utf8)
        try "x".write(toFile: h.dir.path + "/work/main.swift", atomically: true, encoding: .utf8)
        return h
    }
    private func ask(_ h: Harness, _ q: BlockRequest) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try h.call(r)
    }
    private func view(_ h: Harness, _ id: String) throws -> BlockView {
        let r = try ask(h, .init(.call, id: id, method: "view"))
        #expect(r.ok, "\(r.error ?? "")")
        return try BlockView(#require(r.result), of: #require(ask(h, .init(.inspect, id: id)).contract))
    }
    private func call(_ h: Harness, _ id: String, _ c: BlockView.Call?) throws -> Cx.Reply {
        let c = try #require(c)
        return try ask(h, .init(.call, id: id, method: c.method, args: c.args))
    }

    @Test func aBlockCanBeReadLikeATerminal() throws {
        let h = try harness(), work = h.real + "/work"
        let id = try #require(try ask(h, .init(.open, type: "files", folder: work)).block)
        var read = Cx.Request(op: .read, id: id)
        let lines = try #require(try h.call(read).text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first?.hasPrefix("work") == true && lines.contains("  sub"))
        #expect(lines.contains { $0.hasPrefix("  note.txt ") && $0.hasSuffix("  5 bytes") }, "\(lines)")
        read.lines = 1
        #expect(try h.call(read).text == lines[0])
    }

    @Test func aViewInWords() throws {
        let v = try JSONDecoder().decode(BlockView.self, from: Data(#"""
        {"title":"Disk","detail":"2 volumes","parts":[
          {"kind":"meter","title":"Main","value":0.254},
          {"kind":"image","about":"A chart","data":""},
          {"kind":"later","text":"not known"},
          {"kind":"rows","rows":[{"id":"a","title":"Data","detail":"10 GB"},{"id":"b","title":"System","detail":"2 GB"},{"id":"c","title":"More"}]}]}
        """#.utf8))
        #expect(v.words == "Disk  2 volumes\n\nMain\n25 %\n\nA chart\n\n  Data    10 GB\n  System  2 GB\n  More")
    }

    @Test func filesShowsAFolder() throws {
        let h = try harness(), work = h.real + "/work"
        let id = try #require(try ask(h, .init(.open, type: "files", folder: work)).block)
        var v = try view(h, id)
        #expect(v.title == "work" && v.detail == "3 items" && v.rows?.map(\.title) == ["sub", "main.swift", "note.txt"])
        #expect(v.rows?.map(\.icon) == ["folder", "code", "file"] && v.rows?.last?.file == work + "/note.txt" && v.rows?.last?.detail == "5 bytes")
        // Everything else is done with what the view itself offers.
        #expect(try call(h, id, v.rows?.first?.call).ok)
        v = try view(h, id)
        #expect(v.title == "sub" && v.rows == nil && v.note == "Empty folder")
        #expect(try call(h, id, v.back).ok)
        #expect(try call(h, id, view(h, id).actions?.first { $0.title == "Hidden Files" }?.call).ok)
        v = try view(h, id)
        #expect(v.title == "work" && v.rows?.map(\.title) == [".git", "sub", "main.swift", "note.txt"] && v.actions?.last?.on == true)
        let no = try ask(h, .init(.call, id: id, method: "go", args: .object(["path": .text("nowhere")])))
        #expect(!no.ok && no.error?.contains("No such file") == true, "\(no.error ?? "")")
        // What is changed by others is told as a change of its state.
        func version() throws -> Int? { try ask(h, .init(.list)).blocks?.first?.state["version"]?.integer }
        let was = try version()
        try "new".write(toFile: work + "/new.txt", atomically: true, encoding: .utf8)
        try h.wait("the new file") { try version() != was }
        #expect(try view(h, id).rows?.contains { $0.title == "new.txt" } == true)
    }

    @Test func blocksArePutLikePanes() throws {
        let h = try harness(["quiet": #"return { about = "Unseen.", methods = {} }"#])
        let shell = try h.cx(["new", "box", "--cwd", h.real + "/work"]).out
        let id = try h.cx(["block", "open", "files", "--beside", shell, "--down"]).out
        let s = try #require(try h.call(.init(op: .sessions)).sessions?.first)
        #expect(s.panes == [shell, id] && s.tabs == 1 && s.live == 2)
        #expect(try view(h, id).title == "work")
        let tree = try JSONDecoder().decode(JSON.self, from: Data(h.cx(["layout", "box"]).out.utf8)).items.first?["tree"]
        #expect(tree?["split"]?.text == "vertical" && tree?["second"] == .object(["pane": .text(id), "type": .text("files")]))
        #expect(try h.cx(["swap", shell, String(id.prefix(8))]).code == 0)
        // From the block's own button comes a terminal in its folder.
        #expect(try call(h, id, view(h, id).actions?.first { $0.title == "Terminal Here" }?.call).ok)
        #expect(try h.call(.init(op: .list)).panes?.count == 2)
        // A shell may say /tmp for what is /private/tmp.
        func real(_ p: String?) -> String? { p.flatMap { realpath($0, nil) }.map { String(cString: $0) } }
        try h.wait("both in the folder") { try h.call(.init(op: .list)).panes?.allSatisfy { real($0.cwd) == h.real + "/work" } == true }
        let tab = try h.cx(["block", "open", "files", "-s", "box"]).out
        #expect(try h.call(.init(op: .sessions)).sessions?.first?.tabs == 2)
        let no = try h.cx(["block", "open", "quiet", "--beside", shell])
        #expect(no.code != 0 && no.out.contains("no view"), "\(no.out)")
        #expect(try ask(h, .init(.list)).blocks?.contains { $0.type == "quiet" } == false)
        // A shell never takes its place, and it ends like a pane.
        var r = Cx.Request(op: .attach, id: id)
        r.size = .init(cols: 80, rows: 24); r.env = h.env
        let refused = try h.call(r)
        #expect(!refused.ok && refused.block == "files")
        #expect(try h.cx(["kill", id]).code == 0 && h.cx(["kill", tab]).code == 0)
        // Nor when it was closed while who shows it was on the way.
        #expect(try h.call(r).error == "the block was closed")
        try h.wait("gone") { try h.call(.init(op: .sessions)).sessions?.first.map { $0.tabs == 1 && $0.panes.count == 2 } == true }
        // It is there again with a new server.
        let last = try h.cx(["block", "open", "files", "path=sub", "--beside", shell]).out
        try h.waitForDisk("blocks", last)
        try h.waitForDisk("sessions", s.id, has: last)
        try h.replaceServer()
        #expect(try view(h, last).title == "sub")
        #expect(try h.call(.init(op: .sessions)).sessions?.first?.panes.contains(last) == true)
    }

    @Test func aTerminalDrawsABlock() throws {
        let h = try harness()
        let id = try h.cx(["block", "open", "files", "--cwd", h.real + "/work"]).out
        let p = try h.start("cx attach \(id); echo LEFT-$?").pane
        let a = try h.attach(p)
        try h.waitText(p, "note.txt  5 bytes")
        a.type("\r"); try h.waitText(p, "Empty folder")
        a.type("\u{7f}"); try h.waitText(p, "note.txt")
        a.type("3"); try h.waitText(p, ".git")
        #expect(try h.cx(["block", "close", id]).code == 0)
        try h.waitText(p, "LEFT-0")
    }

    @Test func aNewTypeWorksAsItIsWritten() throws {
        let h = try harness()
        #expect(try h.cx(["block", "new", "todo"]).out == h.dir.path + "/.config/conterm-x/blocks/todo.lua")
        #expect(try h.cx(["block", "new", "todo"]).code != 0 && h.cx(["block", "new", "../x"]).code != 0)
        let id = try h.cx(["block", "open", "todo"]).out
        #expect(try view(h, id).rows?.count == 2)
        #expect(try call(h, id, view(h, id).rows?.first?.call).ok)
        #expect(try h.cx(["block", "call", id, "add", "what=Ship it"]).code == 0)
        #expect(try view(h, id).rows?.map(\.title) == ["Change it", "Ship it"])
    }

    static let garden = #"""
    return {
      about = "A garden.",
      state = { { "beds", "list", "What grows", required = true } },
      open = function(self, args, again) if not again then self:set { beds = { "Beans" } } end end,
      methods = {
        plant = { "Plants something", takes = { { "what", "text", "What", required = true }, { "deep", "flag", "Deep down" } },
          run = function(self, a) local b = self.state.beds b[#b + 1] = a.what self:set { beds = b } end },
      },
      view = function(self)
        local rows = {}
        for i, b in ipairs(self.state.beds) do rows[i] = { id = b, title = b, icon = "check" } end
        return { title = "Garden", parts = {
          { kind = "prose", text = "# Today\nWater the **beds** before noon." },
          { kind = "image", file = "/tmp/garden.png", about = "The garden from above" },
          { kind = "page", html = "<p>hi</p>", about = "The weather" },
          { kind = "meter", title = "Water", value = 0.5, detail = "5 l" },
          { kind = "field", title = "Plant", into = "what", call = { method = "plant", args = { deep = true } } },
          { kind = "rows", title = "Beds", rows = rows },
        } }
      end,
    }
    """#

    @Test func aViewCanHaveSeveralParts() throws {
        let h = try harness(["garden": Self.garden])
        let shell = try h.cx(["new", "box"]).out, id = try h.cx(["block", "open", "garden", "--beside", shell]).out
        let v = try view(h, id)
        #expect(v.known.map(\.kind) == ["prose", "image", "page", "meter", "field", "rows"])
        let field = try #require(v.known.first { $0.kind == "field" }), call = try #require(field.call)
        #expect(try ask(h, .init(.call, id: id, method: call.method, args: call.filled(field.into!, "Peas"))).ok)
        #expect(try view(h, id).known.last?.rows?.map(\.title) == ["Beans", "Peas"])

        // As text, in a terminal, where a field can be typed in as well.
        let p = try h.start("\(Harness.bin)/cx attach \(id)").pane
        try h.waitText(p, "Water the beds before noon.")
        let text = try h.text(p)
        for s in ["Today", "[The garden from above]", "[The weather]", "50 %", "Plant", "Beds", "Peas"] { #expect(text.contains(s), "\(s) in \(text)") }
        for k in ["down", "down", "enter"] { #expect(try h.cx(["key", p, k]).code == 0) }
        try h.waitText(p, "▏")
        try h.send(p, "Leek \r")
        try h.wait("the leek") { try view(h, id).known.last?.rows?.last?.title == "Leek " }
    }

    @Test func aPartSaysWhatItLacks() throws {
        func why(_ part: String) throws -> String {
            let c = BlockContract(type: "x", about: "x", methods: [BlockView.method, .init("go", "Goes", .act, takes: [.init("to", .text, "Where")])])
            let v = try JSONDecoder().decode(JSON.self, from: Data(#"{"title":"T","parts":[\#(part)]}"#.utf8))
            do { _ = try BlockView(v, of: c); return "" } catch { return "\(error)" }
        }
        for (part, says) in [
            (#"{"kind":"text"}"#, "needs text"), (#"{"kind":"image","about":"a"}"#, "either file or data"),
            (#"{"kind":"image","about":"a","file":"a.png"}"#, "full path"), (#"{"kind":"image","about":"a","data":"?"}"#, "not base64"),
            (#"{"kind":"image","file":"/a.png"}"#, "in words"), (#"{"kind":"page","about":"a","url":"file:///etc/passwd"}"#, "only http and https"),
            (#"{"kind":"meter","value":2}"#, "from 0 to 1"), (#"{"kind":"field"}"#, "needs a call"),
            (#"{"kind":"field","into":"far","call":{"method":"go"}}"#, "has no “far”"), (#"{"kind":"rows","rows":[{"id":"a","title":"a","call":{"method":"no"}}]}"#, "no method"),
        ] {
            let said = try why(part)
            #expect(said.contains(says), "\(part): \(said)")
        }
        // Of a newer version, so not for this one to judge.
        #expect(try why(#"{"kind":"hologram"}"#) == "")
        let h = try harness(["odd": #"return { about = "x", view = function() return { title = "x", parts = { { kind = "hologram" } } } end }"#])
        let id = try #require(try ask(h, .init(.open, type: "odd")).block)
        #expect(try ask(h, .init(.call, id: id, method: "view")).error?.contains("there is no part “hologram”") == true)
    }

    /// What PLUGINS.md shows is what works.
    @Test func theGuideIsRight() throws {
        let guide = try String(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("PLUGINS.md").path, encoding: .utf8)
        let code = try #require(guide.components(separatedBy: "blocks/tasks.lua\n").dropFirst().first?.components(separatedBy: "```").first)
        let h = try harness(["tasks": code])
        let id = try h.cx(["block", "open", "tasks"]).out
        #expect(try call(h, id, view(h, id).rows?.first?.call).ok)
        #expect(try view(h, id).rows?.map(\.title) == ["Buy seeds"] && view(h, id).detail == "1 left")
        let icons = try #require(guide.components(separatedBy: "\nThe icons are ").last?.components(separatedBy: ".").first)
        #expect(Set(icons.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)) == Set(BlockView.symbols.keys))
    }

    @Test func theDocumentedPartsWork() throws {
        let guide = try String(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("PLUGINS.md").path, encoding: .utf8)
        // The page has marks of its own, so the end is one on a line.
        let code = try #require(guide.components(separatedBy: "blocks/greenhouse.lua\n").dropFirst().first?.components(separatedBy: "\n```\n").first)
        let h = try harness(["greenhouse": code])
        let id = try h.cx(["block", "open", "greenhouse"]).out
        let field = try #require(view(h, id).known.last), call = try #require(field.call)
        #expect(try ask(h, .init(.call, id: id, method: call.method, args: call.filled(field.into!, "Mint"))).ok)
        #expect(try ask(h, .init(.call, id: id, method: "air")).ok)
        let v = try view(h, id)
        #expect(v.known.map(\.kind) == ["page", "meter", "prose", "rows", "field"] && v.known[3].rows?.map(\.title) == ["Basil", "Mint"])
        let kinds = try #require(guide.components(separatedBy: "| Kind | Takes |").last?.components(separatedBy: "\n\n").first)
        for k in BlockView.Kind.allCases { #expect(kinds.contains("| `\(k.rawValue)` |")) }
    }

    @Test func mistakesInAViewAreExplained() throws {
        let views = [("{}", "needs title"), (#"{ title = "x", rows = { { title = "a" } } }"#, "the view's rows 1 id is missing"),
                     (#"{ title = "x", rows = { { id = "a", title = "a" }, { id = "a", title = "b" } } }"#, "two rows"),
                     (#"{ title = "x", back = { method = "gone" } }"#, "no method “gone”"),
                     (#"{ title = "x", actions = { { title = "Go", call = { method = "go" } } } }"#, "go needs path")]
        for (v, why) in views {
            let h = try harness(["bad": """
            return { about = "Bad.", methods = { go = { "Goes", takes = { { "path", "text", "Where", required = true } }, run = function() end } },
              view = function() return \(v) end }
            """])
            let id = try #require(try ask(h, .init(.open, type: "bad")).block)
            let r = try ask(h, .init(.call, id: id, method: "view"))
            #expect(!r.ok && r.error?.contains(why) == true, "\(r.error ?? "took it")")
        }
    }
}
