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
