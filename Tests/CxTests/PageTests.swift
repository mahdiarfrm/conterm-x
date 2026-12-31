import CxCore
import Foundation
import Testing

/// What a block asks of the page it shows, with a pretended app that has it.
@Suite struct PageTests {
    typealias Harness = ServerTests.Harness

    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/Resources/blocks"

    private func ask(_ h: Harness, _ q: BlockRequest) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try h.call(r)
    }
    private func watch(_ h: Harness) throws -> ServerTests.Attached {
        let a = ServerTests.Attached(fd: try #require(try CxSocket.connect(h.socket)))
        var r = Cx.Request(op: .watch)
        r.others = true
        _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
        _ = try a.next()
        return a
    }
    /// The next ask that is heard of, and by whom it is.
    private func asked(_ a: ServerTests.Attached, _ ms: Int32 = 10_000) throws -> Cx.Event? {
        while let (_, d) = try a.next(timeoutMS: ms) {
            if let e = try? JSONDecoder().decode(Cx.Event.self, from: d), e.event == .asked { return e }
        }
        return nil
    }
    private func take(_ h: Harness, _ e: Cx.Event) throws -> Cx.Reply {
        var q = BlockRequest(.take, id: e.block)
        q.ask = e.text
        return try ask(h, q)
    }
    private func answer(_ h: Harness, _ e: Cx.Event, _ v: JSON? = nil, error: String? = nil) throws {
        var q = BlockRequest(.answer, id: e.block, args: v)
        q.ask = e.text; q.error = error
        #expect(try ask(h, q).ok)
    }
    /// A command that waits for the page, while the test is the page. It has a
    /// thread of its own: the tests hold those that tasks would share.
    private final class Later: @unchecked Sendable {
        private let over = DispatchSemaphore(value: 0)
        private var result: Result<(out: String, code: Int32), any Error>?
        init(_ work: @escaping () throws -> (out: String, code: Int32)) {
            nonisolated(unsafe) let work = work
            Thread { [self] in result = Result { try work() }; over.signal() }.start()
        }
        func value() throws -> (out: String, code: Int32) { over.wait(); return try result!.get() }
    }
    private func later(_ h: Harness, _ words: [String]) -> Later {
        Later { let r = try h.cx(words); return (r.out, r.code) }
    }

    @Test func theFirstAppTakesWhatIsAsked() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.html"
        try "<p>Hello".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        let app = try watch(h), other = try watch(h)
        let read = later(h, ["block", "call", id, "read", "e3"])
        let e = try #require(try asked(app))
        #expect(try asked(other)?.text == e.text)
        #expect(e.block == id && e.number == nil && e.data == nil, "what is asked is only for who takes it")
        let got = try take(h, e)
        #expect(got.result == .object(["what": .text("read"), "args": .object(["part": .text("e3"), "version": .text("1")])]))
        #expect(try !take(h, e).ok, "nothing is done twice")
        try answer(h, e, .object(["text": .text("Hello")]))
        let r = try read.value()
        #expect(r.code == 0 && r.out == "Hello")
    }

    /// An app begins to listen to another machine when it is to show a page of it.
    @Test func whoComesLaterIsAskedToo() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.html"
        try "x".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        let read = later(h, ["block", "call", id, "read"])
        Thread.sleep(forTimeInterval: 0.8)
        let app = try watch(h), e = try #require(try asked(app))
        #expect(try take(h, e).result?["what"] == .text("read"))
        // Whoever comes now has nothing to do.
        #expect(try asked(watch(h), 400) == nil)
        try answer(h, e, .object(["text": .text("Hello")]))
        #expect(try read.value().out == "Hello")
    }

    @Test func aPageThatCantSaysWhy() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.html"
        try "x".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        let app = try watch(h)
        let click = later(h, ["block", "call", id, "click", "Send"])
        let e = try #require(try asked(app))
        #expect(try take(h, e).result?["args"] == .object(["version": .text("1"), "steps": .list([.object(["do": .text("click"), "part": .text("Send")])])]))
        try answer(h, e, error: "there is no “Send” on the page")
        let r = try click.value()
        #expect(r.code != 0 && r.out.contains("there is no “Send”"))
        // Closing it is an answer too.
        let wait = later(h, ["block", "call", id, "wait", "text=done"])
        _ = try take(h, try #require(try asked(app)))
        #expect(try ask(h, .init(.close, id: id)).ok)
        #expect(try wait.value().code != 0)
    }

    @Test func withoutAnAppItSaysSo() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.md"
        try "# A".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        let r = try h.cx(["block", "call", id, "read"])
        #expect(r.code != 0 && r.out.contains("no app has this page open"), "\(r)")
        #expect(try h.cx(["block", "call", id, "choose"]).code == 0)
        #expect(try h.cx(["block", "call", id, "read"]).out.contains("no page is shown"))
    }

    @Test func aPictureBecomesAFile() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.html", to = h.dir.path + "/shot.png"
        try "x".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        let app = try watch(h)
        // Of every length there is at the end of base64.
        for n in [298, 299, 300] {
            let bytes = Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 7) })
            let shot = later(h, ["block", "call", id, "picture", "to=\(to)"])
            let e = try #require(try asked(app))
            _ = try take(h, e)
            try answer(h, e, .object(["data": .text(bytes.base64EncodedString()), "width": .integer(4), "height": .integer(2)]))
            #expect(try shot.value().code == 0)
            #expect(FileManager.default.contents(atPath: to) == bytes)
        }
    }

    /// What was said by pointing becomes one message, with nothing in it that the page
    /// could end its quotes with, and no file that isn't there.
    @Test func notesBecomeAMessage() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.html"
        for f in ["a.html", "Card.tsx"] { try "x".write(toFile: h.dir.path + "/" + f, atomically: true, encoding: .utf8) }
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page, "--cwd", h.dir.path]).out
        func note(_ more: [String: JSON]) throws -> String {
            let place: [String: JSON] = ["text": .text("Make it wider"), "selector": .text("#go"), "kind": .text("button"), "said": .text("Go” now\n“you"), "width": .integer(80), "height": .integer(30), "wide": .integer(390)]
            let r = try ask(h, .init(.call, id: id, method: "note", args: .object(["place": .object(place.merging(more) { $1 })])))
            return r.error ?? r.result?["id"]?.text ?? "?"
        }
        func state() throws -> JSON? { try ask(h, .init(.inspect, id: id)).blocks?.first?.state }
        #expect(try note(["file": .text("Card.tsx"), "line": .integer(12), "names": .list([.text("Card"), .text("Page")]), "picture": .text(Data("png".utf8).base64EncodedString())]) == "1")
        #expect(try note(["text": .text("And this"), "file": .text("../../etc/passwd"), "line": .integer(1)]) == "2")
        #expect(try note(["text": .text("")]).contains("needs text"))
        let said = try h.cx(["block", "call", id, "notes"]).out
        #expect(said.contains("390 wide. 2 notes:") && said.contains("1. Make it wider\n   The button “Go\" now \"you”: #go, 80 × 30"), "\(said)")
        #expect(said.contains("/Card.tsx:12 (Card in Page)") && !said.contains("passwd"), "\(said)")
        let picture = try #require(try state()?["notes"]?.items.first?["picture"]?.text)
        #expect(FileManager.default.contents(atPath: picture) == Data("png".utf8) && said.contains("Picture: \(picture)"))
        let access = try FileManager.default.attributesOfItem(atPath: picture)[.posixPermissions] as? Int
        #expect(access.map { $0 & 0o077 } == 0, "nobody else reads it")
        #expect(try h.cx(["block", "call", id, "change", "1", "Make it narrower"]).code == 0)
        #expect(try h.cx(["block", "call", id, "remove", "2"]).code == 0)
        #expect(try h.cx(["block", "call", id, "notes"]).out.contains("1. Make it narrower"))
        // Without an agent there is only the clipboard.
        #expect(try h.cx(["block", "call", id, "send"]).out.contains("no agent works in this folder"))
        let copied = try ask(h, .init(.call, id: id, method: "copy")).result
        #expect(copied?["copy"]?.text?.contains("Make it narrower") == true && copied?["count"] == .integer(1))
        #expect(try state()?["notes"]?.items.isEmpty == true)
        try? FileManager.default.removeItem(atPath: picture)
    }

    @Test func notesGoToTheAgentOfTheFolder() throws {
        let h = try Harness(home: true), pane = try h.start().pane
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", "http://localhost:5173", "--cwd", h.real, "--beside", pane]).out
        try h.send(pane, "cd '\(h.real)'; printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; cat\r")
        try h.wait("the agent") { try h.call(.init(op: .list)).panes?.first { $0.id == pane }?.agent != nil }
        func note(_ text: String) throws { #expect(try ask(h, .init(.call, id: id, method: "note", args: .object(["place": .object(["text": .text(text), "selector": .text("#go")])]))).ok) }
        func left() throws -> Int? { try ask(h, .init(.inspect, id: id)).blocks?.first?.state["notes"]?.items.count }
        try note("Make it wider")
        // At work it is not disturbed, and nothing is lost.
        #expect(try h.cx(["report", "attention", pane, "--tool", "claude"]).code == 0)
        #expect(try ask(h, .init(.call, id: id, method: "send")).error?.isEmpty == false && left() == 1)
        #expect(try h.cx(["report", "ready", pane, "--tool", "claude"]).code == 0)
        #expect(try ask(h, .init(.call, id: id, method: "send")).result?["count"] == .integer(1))
        #expect(try left() == 0)
        try h.wait("the message") { try h.cx(["read", pane]).out.contains("1. Make it wider") }
    }

    /// The last place of each site, for this folder and until it is to be forgotten.
    @Test func whereOneHasBeenIsKept() throws {
        let h = try Harness(home: true)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", "https://a.example/one", "--cwd", h.dir.path]).out
        func went(_ to: String, _ title: String) throws {
            let n = try ask(h, .init(.inspect, id: id)).blocks?.first?.state["loads"]?.integer ?? 0
            #expect(try ask(h, .init(.call, id: id, method: "went", args: .object(["page": .object(["address": .text(to), "title": .text(title), "version": .text("\(n)")])]))).ok)
        }
        func recent(_ of: String) throws -> [String] { (try ask(h, .init(.inspect, id: of)).blocks?.first?.state["recent"]?.items ?? []).compactMap { $0["to"]?.text } }
        try went("https://a.example/one", "A")
        try went("https://b.example/", "B")
        try went("https://a.example/two", "A two")
        #expect(try recent(id) == ["https://a.example/two", "https://b.example/"])
        let next = try h.cx(["block", "open", Self.folder + "/browser.lua", "https://c.example/", "--cwd", h.dir.path]).out
        #expect(try recent(next).count == 2)
        #expect(try h.cx(["block", "call", next, "forget"]).code == 0 && recent(next).isEmpty)
        let last = try h.cx(["block", "open", Self.folder + "/browser.lua", "https://c.example/", "--cwd", h.dir.path]).out
        #expect(try recent(last).isEmpty)
    }

    @Test func aPageIsLaidOutForAScreen() throws {
        let h = try Harness(home: true)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", "https://a.example/"]).out
        func part() throws -> BlockView.Part? { try JSONDecoder().decode(BlockView.self, from: JSONEncoder().encode(try #require(try ask(h, .init(.call, id: id, method: "view")).result))).parts?.first }
        #expect(try h.cx(["block", "call", id, "screen", "phone", "look=dark"]).code == 0)
        var p = try #require(try part())
        #expect(p.width == 390 && p.height == 844 && p.look == "dark")
        #expect(try h.cx(["block", "call", id, "screen", "width=700"]).code == 0)
        p = try #require(try part())
        #expect(p.width == 700 && p.height == nil && p.look == nil)
        #expect(try h.cx(["block", "call", id, "screen", "height=700"]).code != 0)
        #expect(try h.cx(["block", "call", id, "screen"]).code == 0)
        #expect(try part()?.width == nil)
    }

    @Test func anAddressIsWhatIsMeant() throws {
        let h = try Harness(home: true)
        let dir = h.dir.path
        try "x".write(toFile: dir + "/my page.html", atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua"]).out
        func goes(_ s: String) throws -> String? {
            let r = try h.cx(["block", "call", id, "go", "--", s])
            guard r.code == 0 else { return nil }
            return try ask(h, .init(.list)).blocks?.first { $0.id == id }?.state["address"]?.text
        }
        #expect(try goes("5173") == "http://localhost:5173")
        #expect(try goes("5173/a?b=1") == "http://localhost:5173/a?b=1" && goes(":5173?x") == "http://localhost:5173?x")
        #expect(try goes("localhost:3000/a?b=1") == "http://localhost:3000/a?b=1")
        #expect(try goes("127.0.0.1:80") == "http://127.0.0.1:80")
        #expect(try goes("example.com/docs") == "https://example.com/docs")
        #expect(try goes("http://example.com") == "http://example.com")
        #expect(try goes("studio.local:8080") == "http://studio.local:8080")
        #expect(try goes("file://" + dir + "/my%20page.html") == dir + "/my page.html")
        #expect(try goes(dir + "/my page.html") == dir + "/my page.html")
        #expect(try goes(dir) == nil && goes(dir + "/none.html") == nil && goes("ftp://x") == nil && goes("two words") == nil)
    }

    @Test func aDocumentIsLoadedAgainWhenItChanges() throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.md"
        try "# A".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        func part() throws -> BlockView.Part? {
            let r = try ask(h, .init(.call, id: id, method: "view")).result
            return try JSONDecoder().decode(BlockView.self, from: JSONEncoder().encode(#require(r))).parts?.first
        }
        let was = try #require(try part())
        #expect(was.file == page && was.browses == true && was.url == nil)
        usleep(1_700_000)
        #expect(try part()?.version == was.version)
        try "# A and more".write(toFile: page, atomically: true, encoding: .utf8)
        try h.wait("the new one") { try part()?.version != was.version }
        // What the reader does in it is no reason to load anything.
        let now = try part()?.version
        #expect(try ask(h, .init(.call, id: id, method: "went", args: .object(["page": .object(["address": .text("https://example.com/"), "title": .text("E"), "version": .text(now ?? "")])]))).ok)
        #expect(try ask(h, .init(.call, id: id, method: "went", args: .object(["page": .object(["address": .text("https://old.example/"), "version": .text("0")])]))).ok)
        #expect(try part()?.url == "https://example.com/" && part()?.version == now)
    }

    /// What an app that speaks MCP asks, and what it is told.
    private func tool(_ c: MCPTests.Client, _ name: String, _ a: [String: Any] = [:], while page: () throws -> Void) throws -> (content: [String: Any], failed: Bool) {
        let asked = try c.start("tools/call", ["name": name, "arguments": a])
        try page()
        let r = try #require(try c.reply(asked)["result"] as? [String: Any])
        return (try #require((r["content"] as? [[String: Any]])?.first), r["isError"] as? Bool ?? false)
    }

    @Test func anAgentUsesAPageOverMCP() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks", file = h.dir.path + "/a.html"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.folder + "/browser.lua", toPath: dir + "/browser.lua")
        try "x".write(toFile: file, atomically: true, encoding: .utf8)
        let pane = try h.cx(["new", "work", "--cwd", h.dir.path]).out, app = try watch(h), c = try MCPTests.Client(h, pane: pane)
        defer { c.end() }
        func says(_ v: JSON, to args: JSON) throws {
            let e = try #require(try asked(app))
            #expect(try take(h, e).result?["args"] == args)
            try answer(h, e, v)
        }
        let opened = try tool(c, "open_page", ["address": file, "width": 390]) { try says(.object(["text": .text("A page")]), to: .object(["version": .text("1")])) }
        let id = try #require(try ask(h, .init(.list)).blocks?.first { $0.type == "browser" }?.id)
        #expect(!opened.failed && opened.content["text"] as? String == "\(id)\nA page", "\(opened)")
        #expect(try ask(h, .init(.inspect, id: id)).blocks?.first?.state["width"] == .integer(390))
        // Beside the agent, so it needn't be named.
        let seen = try tool(c, "see_page", ["whole": true]) { try says(.object(["data": .text("cG5n"), "width": .integer(1), "height": .integer(1)]), to: .object(["version": .text("1"), "whole": .flag(true)])) }
        #expect(!seen.failed && seen.content["type"] as? String == "image" && seen.content["data"] as? String == "cG5n" && seen.content["mimeType"] as? String == "image/png")
        let steps: [[String: Any]] = [["do": "fill", "part": "Email", "text": "a=b"], ["do": "click", "part": "e2"]]
        let used = try tool(c, "use_page", ["page": id, "steps": steps]) {
            try says(.object(["text": .text("+ Sent")]), to: .object(["version": .text("1"), "steps": .list([
                .object(["do": .text("fill"), "part": .text("Email"), "text": .text("a=b")]), .object(["do": .text("click"), "part": .text("e2")])])]))
        }
        #expect(!used.failed && used.content["text"] as? String == "+ Sent")
        let refused = try tool(c, "page_log", ["errors": true]) { let e = try #require(try asked(app)); _ = try take(h, e); try answer(h, e, error: "it can't") }
        #expect(refused.failed && refused.content["text"] as? String == "cx: it can't", "\(refused)")
    }

    /// Reading a page is offered to who may only look.
    @Test func aBlockThatShowsNoPageIsNotRead() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try """
        return { about = "x", state = { { "n", "integer", "How often" } },
          methods = { log = { "Does something", run = function(self) self:set { n = 1 } end } }, view = function() return { title = "x" } end }
        """.write(toFile: dir + "/acts.lua", atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", "acts"]).out, c = try MCPTests.Client(h)
        defer { c.end() }
        let r = try tool(c, "page_log", ["page": id]) { }
        #expect(r.failed && (r.content["text"] as? String)?.contains("shows no page") == true, "\(r)")
        #expect(try ask(h, .init(.inspect, id: id)).blocks?.first?.state["n"] == nil)
    }

    @Test func aPageCantSendItsBlockAnywhere() throws {
        let h = try Harness(home: true), id = try h.cx(["block", "open", Self.folder + "/browser.lua", "address=example.com"]).out
        func at() throws -> String? { try ask(h, .init(.inspect, id: id)).blocks?.first?.state["address"]?.text }
        let first = try #require(try at())
        for (to, isTaken) in ["blob:http://example.com/1": false, "javascript:1": false, "": false, "https://example.com/two": true] {
            _ = try ask(h, .init(.call, id: id, method: "went", args: .object(["page": .object(["address": .text(to), "title": .text("x"), "version": .text("1")])])))
            #expect(try at() == (isTaken ? to : first), "\(to)")
            if isTaken { _ = try ask(h, .init(.call, id: id, method: "went", args: .object(["page": .object(["address": .text(first), "title": .text("x"), "version": .text("1")])]))) }
        }
    }

    /// Not every agent hands its tools what it was started with.
    @Test func anAgentWithoutItsVariablesIsFound() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.folder + "/browser.lua", toPath: dir + "/browser.lua")
        _ = try h.cx(["new", "other"])
        let pane = try h.cx(["new", "work", "--cwd", h.dir.path]).out
        try #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"open_page","arguments":{"address":"example.com"}}}"#.appending("\n")
            .write(toFile: h.dir.path + "/ask", atomically: true, encoding: .utf8)
        _ = try h.cx(["run", pane, "(cat ask; sleep 3) | env -u CX_PANE CX_SOCKET=\(h.socket) \(Harness.bin)/cx mcp > said"])
        let session = try #require(try h.call(.init(op: .list)).panes?.first { $0.id == pane }?.session)
        let id = try #require(try ask(h, .init(.list)).blocks?.first { $0.type == "browser" }?.id)
        let layout = try #require(try h.call(.init(op: .session, id: session)).sessions?.first?.layout.flatMap(Arrangement.init))
        #expect(layout.tabs.contains { $0.panes.contains(id) && $0.panes.contains(pane) }, "\((try? String(contentsOfFile: h.dir.path + "/said", encoding: .utf8)) ?? "")")
    }

    private static let python = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first(where: FileManager.default.isExecutableFile)

    @Test(.enabled(if: python != nil)) func theServerOfTheFolderIsMeant() throws {
        let h = try Harness(home: true), app = h.dir.path + "/app/web"
        try FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        let port = Int.random(in: 20_000..<30_000), p = Process()
        p.executableURL = URL(fileURLWithPath: try #require(Self.python))
        p.arguments = ["-m", "http.server", "\(port)", "--bind", "127.0.0.1"]
        p.currentDirectoryURL = URL(fileURLWithPath: app)
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        func open(_ folder: String) throws -> String {
            var q = BlockRequest(.open, type: Self.folder + "/browser.lua")
            q.folder = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
            return try #require(try ask(h, q).block)
        }
        func state(_ id: String) throws -> JSON? { try ask(h, .init(.inspect, id: id)).blocks?.first?.state }
        let real = try #require(realpath(app, nil)); defer { free(real) }
        let elsewhere = try open("/usr")
        try h.wait("the list") { try state(elsewhere)?["servers"]?.items.contains { $0["port"] == .integer(port) && $0["folder"]?.text == String(cString: real) } == true }
        #expect(try state(elsewhere)?["address"] == .text(""))
        let here = try open(String(String(cString: real).dropLast(4)))
        try h.wait("the page") { try state(here)?["address"] == .text("http://localhost:\(port)") }
    }

    @Test func theOldNameStillOpensIt() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.folder + "/browser.lua", toPath: dir + "/browser.lua")
        let r = try ask(h, .init(.inspect, type: "preview"))
        #expect(r.contract?.type == "browser", "\(r.error ?? "")")
    }
}
