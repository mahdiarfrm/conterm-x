import CxCore
import CxSys
import Foundation
import Testing

/// `cx block check`, the version of the contract, and the blocks that come with
/// Conterm X, which are held to it like any other.
@Suite struct BlockCheckTests {
    typealias Harness = ServerTests.Harness
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/blocks").path

    private func check(_ h: Harness, _ type: String, _ more: [String] = []) throws -> (all: [String: String?], code: Int32) {
        let r = try h.cx(["block", "check", type, "--json"] + more)
        let all = try JSONDecoder().decode(JSON.self, from: Data(r.out.utf8)).items
        return (Dictionary(all.map { ($0["check"]?.text ?? "", $0["ok"]?.flag == true ? nil : $0["text"]?.text ?? "") }) { a, _ in a }, r.code)
    }
    private func wrong(_ h: Harness, _ code: String) throws -> [String: String] {
        let f = h.dir.path + "/tried.lua"
        try code.write(toFile: f, atomically: true, encoding: .utf8)
        let r = try check(h, f)
        #expect(r.code == 1)
        return r.all.compactMapValues { $0 }
    }

    @Test(arguments: [["files"], ["agents"], ["log", "file=x.log"], ["browser"], ["browser", "address=1"], ["review"], ["terminal"]])
    func whatComesWithItKeepsToTheContract(_ words: [String]) throws {
        let h = try Harness(home: true)
        let type = words[0] == "terminal" ? words[0] : "\(Self.folder)/\(words[0]).lua"
        let r = try check(h, type, Array(words.dropFirst()))
        #expect(r.code == 0 && r.all.values.allSatisfy { $0 == nil }, "\(r.all)")
        #expect(r.all.keys.contains("restart") && r.all.keys.contains("close"))
        // It was tried elsewhere.
        #expect(try h.call(.init(op: .list)).panes?.isEmpty == true)
    }

    @Test func aProgramCanBeChecked() throws {
        let h = try Harness(home: true)
        let f = h.dir.path + "/service.lua"
        try #"return { about = "x", state = { { "n", "integer", "x" } }, terminal = function() return "cat" end }"#
            .write(toFile: f, atomically: true, encoding: .utf8)
        let r = try check(h, f)
        #expect(r.code == 0, "\(r.all)")
        #expect(try wrong(h, #"return { about = "x", state = { { "title", "text", "x" } }, terminal = "cat" }"#)["contract"]?.contains("title") == true)
    }

    @Test func itSaysWhatIsWrong() throws {
        let h = try Harness(home: true)
        #expect(try wrong(h, #"return { about = "x", method = {} }"#)["contract"]?.contains("there is no method") == true)
        #expect(try wrong(h, #"return { api = 99, about = "x" }"#)["contract"]?.contains("needs version 99") == true)
        #expect(try wrong(h, #"return { api = "1.5", about = "x" }"#)["contract"]?.contains("whole number") == true)
        #expect(try wrong(h, #"return { about = "x", state = { { "n", "integer", "N", required = true } } }"#)["open"]?.contains("needs n") == true)
        #expect(try wrong(h, #"return { about = "x", view = function() return { title = "T" } end }"#)["view"]?.contains("shows nothing") == true)
        #expect(try wrong(h, #"return { about = "x", methods = { m = { "M", effect = "look", gives = { { "n", "integer", "N", required = true } }, run = function() end } } }"#)["m"]?.contains("needs n") == true)
        // Only what comes back after a restart is wrong.
        let late = try wrong(h, #"return { about = "x", open = function(self, args, again) if again then error("lost") end end }"#)
        #expect(late["open"] == nil && late["again: state"]?.contains("lost") == true, "\(late)")
        // A mistake in the arguments leaves nothing behind either.
        let no = try h.cx(["block", "check", "terminal", "nope=1"])
        #expect(no.code == 64 && no.out.contains("has no nope"))
    }

    @Test func theVersionIsTold() throws {
        let h = try Harness(home: true)
        #expect(try h.cx(["block", "inspect", "terminal"]).out.contains("Version \(BlockContract.version) of the contract"))
        let f = h.dir.path + "/later.lua"
        try #"return { api = 99, about = "x" }"#.write(toFile: f, atomically: true, encoding: .utf8)
        let no = try h.cx(["block", "open", f])
        #expect(no.code != 0 && no.out.contains("update Conterm X"), "\(no.out)")
        // A contract from before there were versions can still be read.
        let old = try JSONDecoder().decode(BlockContract.self, from: Data(#"{"type":"a","about":"b","takes":[],"state":[],"methods":[],"events":[],"streams":[]}"#.utf8))
        #expect(old.api == nil && old.problem == nil)
    }

    private func view(_ h: Harness, _ id: String) throws -> BlockView {
        func ask(_ q: BlockRequest) throws -> Cx.Reply { var r = Cx.Request(op: .block); r.block = q; return try h.call(r) }
        return try BlockView(#require(ask(.init(.call, id: id, method: "view")).result), of: #require(ask(.init(.inspect, id: id)).contract))
    }

    @Test func theLogIsFollowed() throws {
        let h = try Harness(home: true), f = h.dir.path + "/x.log"
        try "one\n\u{1b}[31mtwo\u{1b}[0m\n".write(toFile: f, atomically: false, encoding: .utf8)
        let id = try h.cx(["block", "open", Self.folder + "/log.lua", "file=x.log", "mark=error"]).out
        func lines(_ more: String...) throws -> String { try h.cx(["block", "call", id, "lines"] + more).out }
        #expect(try lines() == #"["one","two"]"#)
        func add(_ s: String) throws {
            let w = try #require(FileHandle(forWritingAtPath: f))
            defer { try? w.close() }
            w.seekToEndOfFile(); w.write(Data(s.utf8))
        }
        try add("an error\nhal")
        try h.wait("the new line") { try lines("count=1") == #"["an error"]"# }
        try add("f\n")
        try h.wait("all of a line") { try lines("count=1") == #"["half"]"# }
        #expect(try lines("with=ERR") == #"["an error"]"#)
        #expect(try h.cx(["block", "call", id, "filter", "text=two"]).code == 0)
        #expect(try view(h, id).parts?.last?.text == "two")
        // Another file by its name.
        try "anew\n".write(toFile: f, atomically: true, encoding: .utf8)
        try h.wait("the new file") { try lines() == #"["anew"]"# }
        try FileManager.default.removeItem(atPath: f)
        #expect(try h.cx(["block", "call", id, "filter", "text="]).code == 0)
    }

    @Test func agentsAreGrouped() throws {
        let h = try Harness(home: true)
        let a = try h.cx(["new", "api"]).out, b = try h.cx(["new", "web"]).out
        #expect(try h.cx(["report", "working", a, "--tool", "claude"]).code == 0 && h.cx(["report", "attention", b, "--tool", "codex"]).code == 0)
        try h.wait("both agents") { try h.call(.init(op: .list)).panes?.filter { $0.agent != nil }.count == 2 }
        let id = try h.cx(["block", "open", Self.folder + "/agents.lua"]).out
        var v = try view(h, id)
        #expect(v.detail == "1 waiting" && v.parts?.map(\.title) == ["Waiting for You", "Working"], "\(v)")
        #expect(v.parts?.first?.rows?.first?.pane == b)
        #expect(try h.cx(["report", "ready", a, "--tool", "claude"]).code == 0)
        try h.wait("one that is done") { v = try view(h, id); return v.parts?.map(\.title) == ["Waiting for You", "Done"] }
    }

    @Test func theBrowserWaitsForItsServer() throws {
        let h = try Harness(home: true)
        // One that is free now; nobody else is told of it.
        let l = cx_tcp_listen("127.0.0.1", 0)
        let port = cx_tcp_port(l)
        close(l)
        let id = try h.cx(["block", "open", Self.folder + "/browser.lua", "address=\(port)"]).out
        #expect(try view(h, id).parts == nil && view(h, id).note?.contains("localhost:\(port)") == true)
        let s = cx_tcp_listen("127.0.0.1", port)
        try #require(s >= 0)
        defer { close(s) }
        try h.wait("the page") { try view(h, id).parts?.first?.url == "http://localhost:\(port)" }
        let was = try view(h, id).parts?.first?.version
        #expect(try h.cx(["block", "call", id, "reload"]).code == 0)
        #expect(try view(h, id).parts?.first?.version != was)
        #expect(try h.cx(["block", "call", id, "go", "address=ftp://x"]).code != 0)
        // What it knocks with asks for nothing.
        var one = pollfd(fd: s, events: Int16(POLLIN), revents: 0)
        try #require(poll(&one, 1, 4000) > 0)
        let c = sysAccept(s)
        defer { close(c) }
        var b = [UInt8](repeating: 0, count: 16)
        #expect(read(c, &b, b.count) == 0)
    }

    @Test func aRowLeadsToOnePlace() throws {
        let c = BlockContract(type: "t", about: "T", methods: [BlockView.method])
        func view(_ row: String) throws { _ = try BlockView(JSONDecoder().decode(JSON.self, from: Data(#"{"title":"T","rows":[{"id":"a","title":"A",\#(row)}]}"#.utf8)), of: c) }
        try view(#""pane":"\#(UUID().uuidString)""#)
        #expect(throws: BlockFailure.self) { try view(#""pane":"abcd""#) }
        #expect(throws: BlockFailure.self) { try view(#""pane":"\#(UUID().uuidString)","file":"/a""#) }
    }
}
