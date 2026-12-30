import CxCore
import Foundation
import Testing

@Suite struct LayoutTests {
    private func leaf(_ id: String, _ more: String = "") -> String { #"{"kind":"leaf","paneID":"\#(id)"\#(more)}"# }
    private func split(_ a: String, _ b: String, _ axis: String = "horizontal", _ f: Double = 0.5) -> String {
        #"{"kind":"split","axis":"\#(axis)","fraction":\#(f),"first":\#(a),"second":\#(b)}"#
    }
    private func record(_ trees: String..., more: String = "") -> Data {
        let tabs = trees.enumerated().map { #"{"title":"t\#($0)","customTitle":false,"indexLabel":"Terminal \#($0 + 1)","activePaneIndex":0,"tree":\#($1)}"# }
        return Data(#"{"frame":"{{1, 2}, {3, 4}}","selectedIndex":0,"tabs":[\#(tabs.joined(separator: ","))]\#(more)}"#.utf8)
    }
    private func json(_ d: Data) throws -> JSON { try JSONDecoder().decode(JSON.self, from: d) }

    @Test func recordsComeBackAsTheyWere() throws {
        let d = record(split(leaf("a", #","scrollback":"x\u001b[1m","agentSession":"s","later":[1,2.5,null]"#), leaf("b"), "vertical", 0.3), leaf("c"),
                       more: #","themeID":"nord","groups":[{"id":"g","name":"G"}],"new":{"deep":true}"#)
        let a = try #require(Arrangement(d))
        #expect(a.panes == ["a", "b", "c"])
        #expect(try json(#require(a.data)) == json(d))
        // From before panes had an ID, and before tabs had a tree.
        let old = record(#"{"kind":"leaf","cwd":"/x"}"#)
        #expect(try json(#require(Arrangement(old)?.data)) == json(old))
        let older = Data(#"{"frame":"","selectedIndex":0,"tabs":[{"title":"t","customTitle":false,"cwd":"/x","indexLabel":"Terminal 1"}]}"#.utf8)
        #expect(try json(#require(Arrangement(older)?.data)) == json(older))
        for bad in ["", "[]", "{}", #"{"tabs":[{"tree":{"kind":"web"}}]}"#] { #expect(Arrangement(Data(bad.utf8)) == nil) }
    }

    @Test func changesDoWhatTheySay() throws {
        var a = try #require(Arrangement(record(split(leaf("a"), split(leaf("b"), leaf("c"), "vertical")), leaf("d"))))
        func made(_ c: LayoutChange) -> Bool { a.apply(c) }
        func fails(_ c: LayoutChange) { let was = a; #expect(!made(c) && a == was) }
        #expect(made(.init(.swap, "a", other: "c")) && a.tabs[0].panes == ["c", "b", "a"])
        fails(.init(.swap, "a", other: "d")); fails(.init(.swap, "a", other: "a"))
        #expect(made(.init(.resize, "b", direction: .left, step: 0.1)))
        guard case .split(_, let f, _, _, _)? = a.tabs[0].tree else { Issue.record("no split"); return }
        #expect(abs(f - 0.4) < 0.001)
        fails(.init(.resize, "d", direction: .left, step: 0.1))
        // Its tab goes with the last pane.
        #expect(made(.init(.move, "d", other: "b", axis: .vertical)) && a.tabs.map(\.panes) == [["c", "b", "d", "a"]])
        #expect(made(.init(.move, "c")) && a.tabs.map(\.panes) == [["b", "d", "a"], ["c"]])
        fails(.init(.move, "c")); fails(.init(.move, "c", other: "gone")); fails(.init(.move, "gone"))
        #expect(made(.init(.place, "e", other: "c")) && a.tabs[1].panes == ["c", "e"])
        fails(.init(.place, "e"))
        #expect(made(.init(.remove, "c")) && made(.init(.remove, "e")) && a.tabs.count == 1)
    }

    @Test func wordsBecomeChanges() {
        #expect(LayoutChange(["move", "b", "down"], of: "a") == .init(.move, "a", other: "b", axis: .vertical))
        #expect(LayoutChange(["move"], of: "a") == .init(.move, "a", axis: .horizontal))
        #expect(LayoutChange(["resize", "left", "10"], of: "a") == .init(.resize, "a", direction: .left, step: 0.1))
        for no in [["zoom"], ["swap"], ["resize", "left"], ["resize", "in", "10"], []] { #expect(LayoutChange(no, of: "a") == nil) }
    }
}

extension ServerTests {
    private func stored(_ h: Harness, _ id: String) throws -> Cx.SessionInfo { try #require(try h.call(.init(op: .session, id: id)).sessions?.first) }
    private func layout(_ s: Cx.SessionInfo) throws -> Arrangement { try #require(s.layout.flatMap(Arrangement.init)) }
    private func put(_ h: Harness, _ s: Cx.SessionInfo) throws -> Cx.Reply {
        var r = Cx.Request(op: .put); r.session = s
        let reply = try h.call(r)
        #expect(reply.ok)
        return reply
    }

    @Test func layoutChangesNeedNoWindow() throws {
        let h = try Harness()
        let a = try h.cx(["new", "box"]).out, b = try h.cx(["split"], pane: a).out, c = try h.cx(["tab"], pane: a).out
        #expect(try h.cx(["swap", a, b]).code == 0)
        #expect(try h.cx(["move", c, a, "--down"]).code == 0)
        #expect(try h.cx(["resize", b, "right", "20"]).code == 0)
        #expect(try h.cx(["swap", a, a]).code != 0)
        let shape = try h.cx(["layout", "box"])
        let v = try JSONDecoder().decode(JSON.self, from: Data(shape.out.utf8))
        #expect(shape.code == 0 && v.items.count == 1)
        let tree = v.items.first?["tree"]
        #expect(tree?["first"]?["pane"]?.text == b && tree?["second"]?["split"]?.text == "vertical")
        #expect(tree?["second"]?["first"]?["pane"]?.text == a && tree?["second"]?["second"]?["pane"]?.text == c)
        let id = try #require(try h.call(.init(op: .sessions)).sessions?.first?.id)
        try h.restart(SIGKILL)
        #expect(try layout(stored(h, id)).panes == [b, a, c])
        #expect(try stored(h, id).revision == 6)
    }

    @Test func aWindowAndTheServerKeepEachOthersChanges() throws {
        let h = try Harness()
        let a = try h.cx(["new", "box"]).out, b = try h.cx(["split"], pane: a).out
        let id = try #require(try h.call(.init(op: .sessions)).sessions?.first?.id)
        var window = try stored(h, id), mine = try layout(window)
        #expect(window.revision == 2 && window.changes == nil)
        // The user moves the divider while a tab is opened from elsewhere.
        let c = try h.cx(["tab"], pane: a).out
        let moved = mine.apply(.init(.resize, a, direction: .right, step: 0.2))
        #expect(moved)
        window.layout = mine.data
        let lacks = try put(h, window)
        // What the window did has a number too.
        #expect(lacks.revision == 4 && lacks.changes?.map(\.pane) == [c])
        let both = try stored(h, id)
        #expect(both.panes == [a, b, c])
        for change in lacks.changes ?? [] { mine.apply(change) }
        #expect(try layout(both) == mine)
        // It has closed that tab again; that isn't undone.
        mine.apply(.init(.remove, c))
        window.layout = mine.data
        window.revision = 3
        #expect(try put(h, window).changes == nil)
        #expect(try stored(h, id).panes == [a, b])
        // A server that lost the record goes on from the window's number.
        #expect(try h.cx(["swap", a, b]).code == 0)
        window = try stored(h, id)
        try FileManager.default.removeItem(atPath: h.socket + "-sessions/\(id).json")
        try h.replaceServer()
        _ = try put(h, window)
        #expect(try h.cx(["swap", a, b]).code == 0)
        #expect(try stored(h, id).revision == 7)
    }

    @Test func recordsOfOlderServersAreTakenOver() throws {
        let h = try Harness()
        let a = UUID().uuidString, b = UUID().uuidString, c = UUID().uuidString, g = UUID().uuidString
        func record(_ id: String, _ layout: Data) throws {
            var s = Cx.SessionInfo(id: id, label: "old", title: "t", cwd: nil, tabs: 1, panes: [a, b, c], open: true, layout: layout)
            s.added = [.init(pane: b, beside: a, axis: .vertical, cwd: "/x"), .init(pane: c)]
            var r = Cx.Regroup(panes: [c], group: g, name: "Work")
            r.id = "1"
            s.regroups = [r]
            try JSONEncoder().encode(s).write(to: URL(fileURLWithPath: h.socket + "-sessions/\(id).json"))
        }
        let id = UUID().uuidString, broken = UUID().uuidString
        try FileManager.default.createDirectory(atPath: h.socket + "-sessions", withIntermediateDirectories: true)
        try h.replaceServer {
            try record(id, Data(#"{"frame":"f","themeID":"nord","selectedIndex":0,"tabs":[{"title":"mine","customTitle":true,"indexLabel":"Terminal 1","tree":{"kind":"leaf","paneID":"\#(a)","scrollback":"history"}}]}"#.utf8))
            try record(broken, Data("{".utf8))
        }
        let s = try stored(h, id), all = try layout(s)
        #expect(all.tabs.map(\.panes) == [[a, b], [c]] && all.tabs.map(\.group) == [nil, g] && all.tabs[0].title == "mine")
        #expect(s.added == nil && s.regroups?.map(\.id) == ["1"] && s.revision == 3)
        let text = String(decoding: try #require(s.layout), as: UTF8.self)
        #expect(text.contains("nord") && text.contains("history"))
        #expect(try layout(stored(h, broken)).panes == [a, b, c])
        #expect(FileManager.default.contents(atPath: h.socket + "-sessions/\(broken).json.unreadable") == Data("{".utf8))
    }

    /// People tell sessions apart by it, so it never changes hands while one is there.
    @Test func aSessionKeepsItsNumber() throws {
        let h = try Harness()
        func numbers() throws -> [String: Int] {
            Dictionary(uniqueKeysWithValues: try h.call(.init(op: .sessions)).sessions?.map { ($0.name, $0.number ?? 0) } ?? [])
        }
        for name in ["one", "two", "three"] { #expect(try h.cx(["new", name]).code == 0) }
        #expect(try numbers() == ["one": 1, "two": 2, "three": 3])
        #expect(try h.cx(["sessions"]).out.contains("#2 two"))
        #expect(try h.cx(["rename", "2", "second"]).code == 0 && h.cx(["end", "#1"]).code == 0)
        try h.replaceServer()
        #expect(try numbers() == ["second": 2, "three": 3])
        // A window can't give it one, and the lowest that is free comes next.
        let s = try #require(try h.call(.init(op: .sessions)).sessions?.first { $0.number == 3 })
        var window = try stored(h, s.id)
        window.number = 9
        _ = try put(h, window)
        #expect(try h.cx(["new", "3"]).code == 0)
        #expect(try numbers() == ["second": 2, "three": 3, "3": 1])
        // A name comes before a number.
        #expect(try h.cx(["rename", "3", "first"]).code == 0)
        #expect(try numbers() == ["second": 2, "three": 3, "first": 1])
    }

    @Test func sessionsOfAnOlderServerAreNumberedByAge() throws {
        let h = try Harness(), ids = (0..<3).map { _ in UUID().uuidString }
        try FileManager.default.createDirectory(atPath: h.socket + "-sessions", withIntermediateDirectories: true)
        try h.replaceServer {
            for (i, id) in ids.enumerated() {
                let s = Cx.SessionInfo(id: id, label: nil, title: "t", cwd: nil, tabs: 1, panes: [UUID().uuidString], open: true, updated: Date(timeIntervalSince1970: 100 - Double(i)))
                try JSONEncoder().encode(s).write(to: URL(fileURLWithPath: h.socket + "-sessions/\(id).json"))
            }
        }
        #expect(try ids.map { try stored(h, $0).number } == [3, 2, 1])
    }

    @Test func aNoteOfAnotherMachineKeepsItsNumber() throws {
        let h = try Harness()
        var s = Cx.SessionInfo(id: UUID().uuidString, label: nil, title: "t", cwd: nil, tabs: 0, panes: [], open: true,
                               layout: Data(#"{"frame":"","selectedIndex":0,"tabs":[]}"#.utf8))
        s.host = "box"
        s.revision = 9
        _ = try put(h, s)
        #expect(try stored(h, s.id).revision == 9)
        s.revision = 4
        _ = try put(h, s)
        #expect(try stored(h, s.id).revision == 4)
    }
}
