import CxCore
import Foundation
import Testing

/// Sessions kept up to date on another machine.
@Suite struct MirrorTests {
    private func mirrors(_ h: ServerTests.Harness) throws -> [Cx.Mirror] { try #require(try h.call(.init(op: .mirror)).mirrors) }
    /// A server that has what its helper needs to reach the other.
    private func pair() throws -> (RemoteTests.Pair, start: (String) throws -> (out: String, code: Int32)) {
        let t = try RemoteTests.Pair(env: ["CX_MIRROR_EVERY": "0.2"])
        return (t, { try t.here.cx(["mirror", $0, "--to", "box"], env: ["CX_SSH": t.ssh]) })
    }

    @Test func aCopyFollowsAndIsGoneOnWith() throws {
        let (t, start) = try pair(), s = try t.here.start()
        #expect(try t.here.cx(["rename", s.session, "work"]).code == 0)
        try t.here.send(s.pane, "echo FIR''ST\r")
        try t.here.waitText(s.pane, "FIRST")
        #expect(try start("work").code == 0)
        try t.there.wait("the copy") { try mirrors(t.there).first?.name == "work" }
        // Once more is the same one.
        #expect(try start("work").code == 0)
        #expect(try mirrors(t.here).count == 1)

        // It sleeps: no shell of it runs there, and it is no session yet.
        #expect(try t.there.call(.init(op: .list)).panes?.isEmpty == true)
        #expect(try t.there.call(.init(op: .sessions)).sessions?.isEmpty == true)

        // What comes later is there too.
        let q = try t.here.cx(["split"], pane: s.pane).out
        try t.here.send(q, "echo SEC''OND\r")
        try t.here.waitText(q, "SECOND")
        let id = try #require(try mirrors(t.here).first?.id), dir = t.there.socket + "-mirrored/"
        // It may have been sent before anything was typed in it.
        try t.there.wait("the second pane") { try t.there.kept(dir + id + "." + q + ".json").map { String(decoding: $0.history, as: UTF8.self).contains("SECOND") } ?? false }
        try t.here.wait("word of it") { try mirrors(t.here).first?.at != nil && mirrors(t.here).first?.problem == nil }

        // This machine goes; the other goes on.
        try t.here.replaceServer(SIGTERM) {}
        let new = try t.there.cx(["mirror", "--open", "work"])
        #expect(new.code == 0, "\(new)")
        let there = try SharedLayoutTests.stored(t.there, new.out)
        #expect(there.label == "work" && there.panes.count == 2 && Set(there.panes).isDisjoint(with: [s.pane, q]))
        let shown = try there.panes.map { try t.there.attach($0) }
        for word in ["FIRST", "SECOND"] { try t.there.wait(word) { try there.panes.contains { try t.there.text($0).contains(word) } } }
        withExtendedLifetime(shown) {}
        #expect(try t.there.cx(["mirror", "--open", "work"]).code == 3)

        // The server that came after sends on, and is told.
        try t.here.wait("word that it was opened") { try mirrors(t.here).first?.taken == true }
        #expect(try SharedLayoutTests.stored(t.there, new.out).panes == there.panes)
        #expect(try t.here.cx(["mirror"]).out.contains("opened there"))
    }

    @Test func withTheSessionGoesTheCopy() throws {
        let (t, start) = try pair(), s = try t.here.start()
        #expect(try start(s.session).code == 0)
        try t.there.wait("the copy") { try !mirrors(t.there).isEmpty }
        #expect(try t.here.call(.init(op: .end, id: s.session)).ok)
        try t.there.wait("it to go") { try mirrors(t.there).isEmpty }
        try t.here.wait("word of it") { try mirrors(t.here).isEmpty }
        try t.there.wait("its files to go") { try FileManager.default.contentsOfDirectory(atPath: t.there.socket + "-mirrored").isEmpty }
    }

    @Test func stoppingRemovesTheCopy() throws {
        let (t, start) = try pair(), s = try t.here.start()
        #expect(try start(s.session).code == 0)
        try t.there.wait("the copy") { try !mirrors(t.there).isEmpty }
        #expect(try t.here.cx(["mirror", "--stop", s.session], env: ["CX_SSH": t.ssh]).code == 0)
        #expect(try mirrors(t.here).isEmpty)
        try t.there.wait("it to go") { try mirrors(t.there).isEmpty }
        #expect(try t.here.cx(["mirror", "--stop", s.session]).code != 0)
    }

    /// The other machine has its own to protect: what is sent names files.
    @Test func whatIsSentIsChecked() throws {
        let h = try ServerTests.Harness(), id = UUID().uuidString
        var r = Cx.Request(op: .mirror, id: "../../x")
        r.text = "keep"; r.parcel = Data("{}".utf8)
        #expect(try !h.call(r).ok)
        r.id = id
        #expect(try !h.call(r).ok)
        let pane = UUID().uuidString
        let bad = #"{"version":1,"home":"/","session":{"id":"\#(UUID().uuidString)","title":"t","tabs":1,"panes":["\#(pane)"],"open":false,"updated":0},"panes":[{"id":"../../../evil","history":""}],"blocks":[],"known":{"../../../evil":"1"}}"#
        r.parcel = Data(bad.utf8)
        #expect(try !h.call(r).ok)
        r.parcel = Data(bad.replacingOccurrences(of: #"{"id":"../../../evil","history":""}"#, with: "").utf8)
        let kept = try h.call(r)
        #expect(kept.ok && kept.known?["../../../evil"] == nil, "\(kept)")
        #expect(try h.call(.init(op: .mirror)).mirrors?.map(\.id) == [id])
    }
}

private extension ServerTests.Harness {
    struct Pane: Decodable { var history: Data }
    func kept(_ path: String) throws -> Pane? { try FileManager.default.contents(atPath: path).map { try JSONDecoder().decode(Pane.self, from: $0) } }
}
