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
    private func asked(_ a: ServerTests.Attached, _ ms: Int32 = 5000) throws -> Cx.Event? {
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
    /// A command that waits for the page, while the test is the page.
    private func later(_ h: Harness, _ words: [String]) -> Task<(out: String, code: Int32), any Error> {
        nonisolated(unsafe) let h = h
        return Task.detached { let r = try h.cx(words); return (r.out, r.code) }
    }

    @Test func theFirstAppTakesWhatIsAsked() async throws {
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
        let r = try await read.value
        #expect(r.code == 0 && r.out == "Hello")
    }

    @Test func aPageThatCantSaysWhy() async throws {
        let h = try Harness(home: true)
        let page = h.dir.path + "/a.html"
        try "x".write(toFile: page, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", page]).out
        let app = try watch(h)
        let click = later(h, ["block", "call", id, "click", "Send"])
        let e = try #require(try asked(app))
        #expect(try take(h, e).result?["args"] == .object(["version": .text("1"), "steps": .list([.object(["do": .text("click"), "part": .text("Send")])])]))
        try answer(h, e, error: "there is no “Send” on the page")
        let r = try await click.value
        #expect(r.code != 0 && r.out.contains("there is no “Send”"))
        // Closing it is an answer too.
        let wait = later(h, ["block", "call", id, "wait", "text=done"])
        _ = try take(h, try #require(try asked(app)))
        #expect(try ask(h, .init(.close, id: id)).ok)
        #expect(try await wait.value.code != 0)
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

    @Test func aPictureBecomesAFile() async throws {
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
            #expect(try await shot.value.code == 0)
            #expect(FileManager.default.contents(atPath: to) == bytes)
        }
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

    @Test func theOldNameStillOpensIt() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.folder + "/browser.lua", toPath: dir + "/browser.lua")
        let r = try ask(h, .init(.inspect, type: "preview"))
        #expect(r.contract?.type == "browser", "\(r.error ?? "")")
    }
}
