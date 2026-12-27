import CxCore
import Foundation
import Testing

/// Sessions taken to another machine.
@Suite struct CloneTests {
    private static let list = #"""
    return { about = "A list", state = { { "where", "text", "A folder" }, { "n", "integer", "A number" } },
      open = function(self, _, again) if not again then self:set { where = os.getenv("HOME") .. "/shop", n = 7 } end end,
      view = function(self) return { title = "x", text = self.state.where .. " " .. self.state.n } end }
    """#

    @Test func aSessionGoesOnElsewhereWithItsHistory() throws {
        let t = try RemoteTests.Pair(home: true), fm = FileManager.default
        for h in [t.here, t.there] { try fm.createDirectory(atPath: h.dir.path + "/shop", withIntermediateDirectories: true) }
        let blocks = t.there.dir.path + "/.config/conterm-x/blocks"
        try fm.createDirectory(atPath: blocks, withIntermediateDirectories: true)
        try Self.list.write(toFile: blocks + "/shelf.lua", atomically: true, encoding: .utf8)
        let mine = t.here.dir.path + "/shelf.lua"
        try Self.list.write(toFile: mine, atomically: true, encoding: .utf8)

        let s = try t.here.start()
        func here(_ a: String...) throws -> (out: String, code: Int32) { try t.here.cx(a, env: ["CX_SSH": t.ssh]) }
        try t.here.send(s.pane, "cd \(t.here.dir.path)/shop && echo FROM''-HERE\r")
        try t.here.waitText(s.pane, "FROM-HERE")
        #expect(try here("rename", s.session, "work").code == 0)
        let b = try here("block", "open", mine, "--beside", s.pane).out
        try t.here.wait("its folder") { try t.here.call(.init(op: .list)).panes?.first { $0.id == s.pane }?.cwd?.hasSuffix("/shop") == true }

        #expect(try here("clone", "work").code == 64)
        let r = try here("clone", "work", "--to", "box")
        #expect(r.code == 0, "\(r)")
        let there = try #require(try t.there.call(.init(op: .session, id: r.out)).sessions?.first)
        #expect(there.id != s.session && there.label == "work" && there.panes.count == 2)
        // Its IDs are new, everywhere.
        #expect(Set(there.panes).isDisjoint(with: [s.pane, b]))
        #expect(try #require(there.layout.flatMap(Arrangement.init)).panes == there.panes)
        // The block has its state, with the folder where it is there, and runs
        // the file of that machine.
        var q = Cx.Request(op: .block)
        q.block = .init(.list)
        let listed = try #require(try t.there.call(q).blocks)
        let block = try #require(listed.first { $0.type == "shelf" })
        #expect(there.panes.contains(block.id))
        #expect(block.state.fields["n"] == .integer(7) && block.state.fields["where"] == .text(t.there.dir.path + "/shop"), "\(block.state)")
        // The shell starts where it was, under what it had printed.
        let p = try #require(there.panes.first { $0 != block.id })
        let a = try t.there.attach(p)
        _ = try a.until("FROM-HERE")
        try t.there.send(p, "pwd\r")
        try t.there.waitText(p, t.there.dir.path + "/shop")
        // What it is a copy of goes on.
        #expect(try t.here.call(.init(op: .list)).panes?.contains { $0.id == s.pane } == true)
    }

    @Test func oneIsFetchedAndOutlivesARestart() throws {
        let t = try RemoteTests.Pair()
        let s = try t.there.start()
        try t.there.send(s.pane, "echo FET''CHED\r")
        try t.there.waitText(s.pane, "FETCHED")
        let r = try t.cx("clone", s.session)
        #expect(r.code == 0, "\(r)")
        try t.here.replaceServer()
        let p = try #require(try t.here.call(.init(op: .session, id: r.out)).sessions?.first?.panes.first)
        _ = try t.here.attach(p).until("FETCHED")
    }

    /// What another machine says is to be run isn't, here.
    @Test func aCommandIsNotFetchedAlong() throws {
        let h = try ServerTests.Harness(), s = try h.start()
        let script = """
        b64() { printf %s "$1" | base64 | tr -d '\\n='; }
        body="pid=$$:time=$(date +%s):argv=$(b64 echo),$(b64 back-again)"
        mac=$(printf %s "$body:$OSC7577_TOKEN" | shasum -a 256 | cut -c1-64)
        printf '\\033]7577;%s:mac=%s\\033\\\\' "$body" "$mac"
        echo told; sleep 30
        """
        try script.write(to: h.dir.appendingPathComponent("prog"), atomically: true, encoding: .utf8)
        try h.send(s.pane, "sh ./prog\r")
        try h.waitText(s.pane, "told")
        var r = Cx.Request(op: .unpack)
        r.parcel = try #require(try h.call(.init(op: .pack, id: s.session)).parcel)
        func kept() throws -> Bool {
            let id = try #require(try h.call(r).session)
            let pane = try #require(try h.call(.init(op: .session, id: id)).sessions?.first?.panes.first)
            let file = h.socket + "-panes/" + pane + ".json"
            try h.wait("its record") { FileManager.default.fileExists(atPath: file) }
            return try String(contentsOfFile: file, encoding: .utf8).contains("\"resume\"")
        }
        #expect(try kept())
        r.elsewhere = true
        #expect(try !kept())
    }

    private func parcel(_ h: ServerTests.Harness, _ id: String, _ edit: (inout [String: Any]) throws -> Void) throws -> Data {
        let d = try #require(try h.call(.init(op: .pack, id: id)).parcel)
        var o = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
        var s = try #require(o["session"] as? [String: Any])
        try edit(&s)
        o["session"] = s
        return try JSONSerialization.data(withJSONObject: o)
    }
    private func layout(_ leaf: [String: Any]) throws -> String {
        try JSONSerialization.data(withJSONObject: ["selectedTabIndex": 0, "tabs": [["title": "a", "tree": ["kind": "leaf"].merging(leaf) { $1 }]]])
            .base64EncodedString()
    }

    /// The app brings an agent back from the layout, too.
    @Test func anAgentInAFetchedLayoutIsLeftOut() throws {
        let h = try ServerTests.Harness(), s = try h.start()
        var r = Cx.Request(op: .unpack)
        r.parcel = try parcel(h, s.session) {
            $0["layout"] = try layout(["paneID": s.pane, "agentSession": "--settings=x", "scrollback": "SHOWN"])
        }
        func has() throws -> String {
            let id = try #require(try h.call(r).session)
            let data = try #require(try h.call(.init(op: .session, id: id)).sessions?.first?.layout)
            return String(decoding: data, as: UTF8.self)
        }
        #expect(try has().contains("--settings=x"))
        r.elsewhere = true
        let taken = try has()
        #expect(!taken.contains("settings") && !taken.contains("SHOWN") && taken.contains("paneID"), "\(taken)")
    }

    /// Ending such a session would end a pane of another one.
    @Test func aLayoutNamesOnlyItsOwnPanes() throws {
        let h = try ServerTests.Harness(), s = try h.start(), other = try h.start()
        var r = Cx.Request(op: .unpack)
        r.parcel = try parcel(h, s.session) { $0["layout"] = try layout(["paneID": other.pane]) }
        #expect(try h.call(r).error?.contains("doesn't fit") == true)
        r.parcel = try parcel(h, s.session) {
            $0["layout"] = try layout(["paneID": s.pane, "host": "-oProxyCommand=x"])
            $0["hosts"] = [s.pane: "-oProxyCommand=x"]
        }
        #expect(try !h.call(r).ok)
        // One that is said to be on a third machine, and is here.
        r.parcel = try parcel(h, s.session) {
            $0["panes"] = [other.pane]
            $0["layout"] = try layout(["paneID": other.pane, "host": "box"])
            $0["hosts"] = [other.pane: "box"]
        }.replacingPanes()
        let id = try #require(try h.call(r).session)
        #expect(try h.call(.init(op: .end, id: id)).ok)
        #expect(try h.call(.init(op: .list)).panes?.contains { $0.id == other.pane } == true)
    }

    @Test func whatIsNoParcelIsRefused() throws {
        let h = try ServerTests.Harness(), s = try h.start()
        var r = Cx.Request(op: .unpack)
        for bad in ["", "{}", "nonsense"] { r.parcel = Data(bad.utf8); #expect(try !h.call(r).ok) }
        let good = try #require(try h.call(.init(op: .pack, id: s.session)).parcel)
        // An ID becomes the name of a file.
        r.parcel = Data(String(decoding: good, as: UTF8.self).replacingOccurrences(of: s.pane, with: "../../x").utf8)
        #expect(try !h.call(r).ok)
        r.parcel = good
        #expect(try h.call(r).ok)
        #expect(try h.call(.init(op: .sessions)).sessions?.count == 2)
    }
}

private extension Data {
    /// Without what its panes had, which are no longer in its session.
    func replacingPanes() throws -> Data {
        var o = try #require(try JSONSerialization.jsonObject(with: self) as? [String: Any])
        o["panes"] = [Any]()
        return try JSONSerialization.data(withJSONObject: o)
    }
}
