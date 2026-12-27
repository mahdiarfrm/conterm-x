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
        try h.wait("gone") { try h.call(.init(op: .sessions)).sessions?.first.map { $0.tabs == 1 && $0.panes.count == 2 } == true }
        // It is there again with a new server.
        let last = try h.cx(["block", "open", "files", "path=sub", "--beside", shell]).out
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
