import CxCore
import Foundation
import Testing

/// `cx mcp`, spoken to as an app would.
@Suite struct MCPTests {
    typealias Harness = ServerTests.Harness

    final class Client {
        let p = Process(), to = Pipe(), from = Pipe()
        private var buffer = Data(), others: [[String: Any]] = [], next = 0
        init(_ h: Harness, _ args: [String] = [], pane: String? = nil) throws {
            p.executableURL = URL(fileURLWithPath: Harness.bin + "/cx")
            p.arguments = ["mcp"] + args
            p.environment = h.zsh.merging(["CX_SOCKET": h.socket]) { $1 }
            p.environment?["CX_PANE"] = pane
            p.standardInput = to; p.standardOutput = from
            try p.run()
        }
        func send(_ m: [String: Any]) throws {
            try to.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: m) + [0x0A])
        }
        @discardableResult func start(_ method: String, _ params: [String: Any] = [:]) throws -> Int {
            next += 1
            try send(["jsonrpc": "2.0", "id": next, "method": method, "params": params])
            return next
        }
        func reply(_ id: Int) throws -> [String: Any] {
            if let i = others.firstIndex(where: { $0["id"] as? Int == id }) { return others.remove(at: i) }
            while true {
                while let n = buffer.firstIndex(of: 0x0A) {
                    let m = try #require(try JSONSerialization.jsonObject(with: buffer[..<n]) as? [String: Any])
                    buffer = Data(buffer[(n + 1)...])
                    if m["id"] as? Int == id { return m }
                    others.append(m)
                }
                let d = from.fileHandleForReading.availableData
                try #require(!d.isEmpty, "cx mcp ended")
                buffer += d
            }
        }
        func ask(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] { try reply(start(method, params)) }
        func tool(_ name: String, _ a: [String: Any] = [:]) throws -> (text: String, failed: Bool) {
            try Self.result(ask("tools/call", ["name": name, "arguments": a]))
        }
        static func result(_ m: [String: Any]) throws -> (text: String, failed: Bool) {
            let r = try #require(m["result"] as? [String: Any], "\(m)")
            let c = try #require((r["content"] as? [[String: Any]])?.first?["text"] as? String)
            return (c, r["isError"] as? Bool ?? false)
        }
        func end() { try? to.fileHandleForWriting.close(); p.waitUntilExit() }
    }

    @Test func oldAndNewAppsAreUnderstood() throws {
        let h = try Harness(), c = try Client(h)
        defer { c.end() }
        // An old one probes, is told no, and shakes hands.
        #expect(try c.ask("server/discover")["error"] != nil)
        let i = try #require(try c.ask("initialize", ["protocolVersion": "2025-06-18"])["result"] as? [String: Any])
        #expect(i["protocolVersion"] as? String == "2025-06-18" && i["serverInfo"] != nil)
        try c.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        let old = try #require(try c.ask("tools/list")["result"] as? [String: Any])
        #expect((old["tools"] as? [Any])?.count == 22 && old["resultType"] == nil)
        // A new one says its version each time.
        func meta(_ v: String) -> [String: Any] { ["_meta": ["io.modelcontextprotocol/protocolVersion": v]] }
        let d = try #require(try c.ask("server/discover", meta("2026-07-28"))["result"] as? [String: Any])
        #expect(d["supportedVersions"] as? [String] == ["2026-07-28"] && d["resultType"] as? String == "complete" && d["ttlMs"] != nil)
        #expect((try c.ask("tools/list", meta("2099-01-01"))["error"] as? [String: Any])?["code"] as? Int == -32022)
        #expect((try c.ask("nonsense")["error"] as? [String: Any])?["code"] as? Int == -32601)
        try c.to.fileHandleForWriting.write(contentsOf: Data("{broken\n".utf8))
        #expect(try c.ask("ping")["result"] != nil)
    }

    @Test func anAppUsesABlock() throws {
        let h = try Harness(home: true), c = try Client(h)
        defer { c.end() }
        let dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try BlockTests.counter.write(toFile: dir + "/counter.lua", atomically: true, encoding: .utf8)
        #expect(try c.tool("list_blocks", ["types": true]).text.contains("counter"))
        #expect(try c.tool("describe_block", ["block": "counter"]).text.contains("Adds to it"))
        let opened = try c.tool("open_block", ["type": "counter", "arguments": ["start": 2]])
        let id = try #require(try JSONDecoder().decode([String: String].self, from: Data(opened.text.utf8))["block"])
        #expect(try c.tool("call_block", ["block": id, "method": "add", "arguments": ["by": 3]]).text.contains("5"))
        let bad = try c.tool("call_block", ["block": id, "method": "add", "arguments": ["by": "x"]])
        #expect(bad.failed && bad.text == "cx: by of add must be a whole number", "\(bad)")
        #expect(try c.tool("list_blocks").text.contains(id))
    }

    @Test func anAppDoesWorkInAPane() throws {
        let h = try Harness(), c = try Client(h)
        defer { c.end() }
        let own = try c.tool("open_pane", ["name": "helper", "folder": h.dir.path]).text
        #expect(try c.tool("list_panes").text.contains(own))
        #expect(try !c.tool("close_pane", ["pane": own]).failed)
        // At once, while the shell still starts.
        let p = try h.start().pane
        let r = try c.tool("run", ["pane": p, "command": "pwd; false"])
        #expect(!r.failed && r.text == "\(h.real)\n[exit status 1]")
        #expect(try c.tool("list_panes").text.contains(p))
        #expect(try !c.tool("send_text", ["pane": p, "text": "echo --he''llo", "enter": true]).failed)
        #expect(try !c.tool("wait", ["pane": p, "until": "text", "text": "--hello", "timeout": 10]).failed)
        #expect(try c.tool("read_pane", ["pane": p, "lines": 20]).text.contains("--hello"))
        let q = try c.tool("open_pane", ["where": "below", "pane": p, "command": "echo SEC''OND"]).text
        #expect(try !c.tool("wait", ["pane": q, "until": "text", "text": "SECOND", "timeout": 10]).failed)
        // A long wait holds nothing up, and can be called off.
        let long = try c.start("tools/call", ["name": "run", "arguments": ["pane": q, "command": "sleep 60"]])
        try h.wait("the sleep") { try h.call(.init(op: .list)).panes?.first { $0.id == q }?.running == true }
        #expect(try c.tool("run", ["pane": p, "command": "echo quick"]).text == "quick\n[exit status 0]")
        try c.send(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": long]])
        #expect(try !c.tool("press_keys", ["pane": q, "keys": ["ctrl-c"]]).failed)
        // In a tab of the session that a pane is in.
        let t = try c.tool("open_pane", ["where": "tab", "pane": q])
        let all = try h.call(.init(op: .list)).panes ?? []
        #expect(!t.failed && all.first { $0.id == t.text }?.session == all.first { $0.id == q }?.session, "\(t)")
        for x in [p, q, t.text] { #expect(try !c.tool("close_pane", ["pane": x]).failed) }
        try h.wait("the end") { try h.call(.init(op: .list)).panes?.isEmpty == true }
    }

    @Test func badCallsAreRefused() throws {
        let h = try Harness(), c = try Client(h), p = try h.start().pane
        defer { c.end() }
        for (name, a) in [("read_pane", [:]), ("read_pane", ["pane": "--json"]), ("read_pane", ["pane": p, "lines": "many"]),
                          ("list_panes", ["host": "-oProxyCommand=touch x"]), ("run", ["pane": p, "command": "ls", "cwd": "/"]),
                          ("press_keys", ["pane": p, "keys": []]), ("open_pane", ["where": "moon"]), ("use_page", ["steps": []]), ("use_page", ["steps": ["click"]]), ("open_page", [:]), ("read_page", ["page": "-S"]),
                          ("read_pane", ["pane": "nope"])] as [(String, [String: Any])] {
            #expect(try c.tool(name, a).failed, "\(name) \(a)")
        }
        let look = try Client(h, ["--read-only"])
        defer { look.end() }
        let l = try #require(try look.ask("tools/list")["result"] as? [String: Any])
        #expect((l["tools"] as? [[String: Any]])?.count == 12)
        #expect(try look.ask("tools/call", ["name": "run", "arguments": ["pane": p, "command": "ls"]])["error"] != nil)
    }
}
