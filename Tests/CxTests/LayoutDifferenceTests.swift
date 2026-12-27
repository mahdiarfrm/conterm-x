import CxCore
import Foundation
import Testing

/// Going from one arrangement to any other, which edits, undo and the copy on
/// another machine all rest on.
@Suite struct LayoutDifferenceTests {
    struct Dice: RandomNumberGenerator {
        var x: UInt64
        mutating func next() -> UInt64 {
            x &+= 0x9E37_79B9_7F4A_7C15
            var z = x
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
    static let groups = (0..<3).map { _ in UUID().uuidString }

    /// Anything a user or a script can do to a layout, one after the other.
    private static func shaken(_ a: Arrangement, _ d: inout Dice, times: Int, new: inout Int) -> Arrangement {
        var a = a
        for _ in 0..<times {
            let p = a.panes.randomElement(using: &d), q = a.panes.randomElement(using: &d)
            let axis: Cx.Axis = Bool.random(using: &d) ? .horizontal : .vertical
            switch Int.random(in: 0..<12, using: &d) {
            case 0, 1, 2:
                new += 1
                a.apply(.init(.place, "p\(new)", other: Bool.random(using: &d) ? p : nil, axis: axis, title: "t\(new)"))
            case 3: if a.panes.count > 1, let p { a.apply(.init(.remove, p)) }
            case 4, 5: if let p { a.apply(.init(.move, p, other: Bool.random(using: &d) ? q : nil, axis: axis)) }
            case 6: if let p, let q { a.apply(.init(.swap, p, other: q)) }
            case 7: if let p { a.apply(.init(.resize, p, direction: [.left, .right, .up, .down].randomElement(using: &d), step: 0.13)) }
            case 8:
                let g = groups.randomElement(using: &d)!
                if let p { a.apply(.init(.group, regroup: .init(panes: [p], group: Bool.random(using: &d) ? g : nil, name: "g\(Int.random(in: 0..<4, using: &d))"))) }
            case 9: if let g = a.groups.randomElement(using: &d) { a.apply(.init(.group, regroup: .init(group: g.id, name: "new\(Int.random(in: 0..<9, using: &d))"))) }
            case 10: if let p { a.apply(.init(.title, p, title: Bool.random(using: &d) ? "named \(p)" : nil)) }
            default:
                if let p { var c = LayoutChange(.order, p); c.index = Int.random(in: 0..<a.tabs.count, using: &d); a.apply(c) }
            }
        }
        return a
    }

    /// Without what only a window knows, and with the groups in any order.
    private static func shown(_ a: Arrangement) -> [String] {
        a.tabs.map { t in "\(t.tree.map { Arrangement.shape($0) } ?? "") \(t.group.flatMap { g in a.groups.first { $0.id == g }?.name } ?? "-") \(t.isNamed ? t.title : "")" }
    }

    @Test func anyArrangementCanBeMadeIntoAnyOther() throws {
        for seed in 0..<3000 {
            var d = Dice(x: UInt64(seed)), new = 0
            let a = Self.shaken(.init(), &d, times: 14, new: &new)
            // From the same past, or with little in common.
            let b = Self.shaken(seed % 5 == 0 ? .init() : a, &d, times: Int.random(in: 0...12, using: &d), new: &new)
            let changes = try #require(a.changes(to: b))
            var made = a
            for c in changes {
                // As it goes over the wire.
                let c = try JSONDecoder().decode(LayoutChange.self, from: JSONEncoder().encode(c))
                let did = made.apply(c)
                #expect(did, "\(seed): \(c.kind) does nothing")
            }
            #expect(Self.shown(made) == Self.shown(b), "\(seed)")
            #expect(made.isLike(b), "\(seed)")
            // Once more is the same as once, but for the two that say how much.
            var again = made
            for c in changes where c.kind != .swap && c.kind != .move && c.kind != .arrange && c.kind != .order { again.apply(c) }
            #expect(Set(again.panes) == Set(made.panes), "\(seed)")
        }
    }

    /// Two windows go on from the same layout. No pane that one of them opened
    /// is lost, none that one closed is back, and both can be brought to what
    /// the server has.
    @Test func changesOfTwoWindowsGoTogether() throws {
        for seed in 0..<2000 {
            var d = Dice(x: UInt64(seed) &+ 77), new = 0
            let base = Self.shaken(.init(), &d, times: 10, new: &new)
            let one = Self.shaken(base, &d, times: 4, new: &new), two = Self.shaken(base, &d, times: 4, new: &new)
            let a = try #require(base.changes(to: one)), b = try #require(base.changes(to: two))
            var server = one
            for c in b { server.apply(c) }
            let closed = Set(base.panes).subtracting(one.panes).union(Set(base.panes).subtracting(two.panes))
            let opened = Set(one.panes).union(two.panes).subtracting(base.panes)
            #expect(Set(server.panes) == Set(base.panes).subtracting(closed).union(opened), "\(seed)")
            #expect(server.panes.count == Set(server.panes).count, "\(seed)")
            #expect(server.tabs.allSatisfy { !$0.panes.isEmpty }, "\(seed)")
            var window = two
            for c in a { window.apply(c) }
            for c in try #require(window.changes(to: server)) { window.apply(c) }
            #expect(Self.shown(window) == Self.shown(server), "\(seed)")
        }
    }

    @Test func aSmallEditIsASmallChange() throws {
        var a = Arrangement()
        a.apply(.init(.place, "a", title: "one"))
        a.apply(.init(.place, "b", other: "a", axis: .horizontal))
        a.apply(.init(.place, "c", other: "b", axis: .vertical))
        func kinds(_ body: (inout Arrangement) -> Void) throws -> [LayoutChange.Kind] {
            var b = a
            body(&b)
            return try #require(a.changes(to: b)).map(\.kind)
        }
        #expect(try kinds { _ in } == [])
        #expect(try kinds { $0.apply(.init(.place, "d", other: "c", axis: .horizontal)) } == [.place])
        #expect(try kinds { $0.apply(.init(.place, "d")) } == [.place])
        #expect(try kinds { $0.apply(.init(.remove, "b")) } == [.remove])
        #expect(try kinds { $0.apply(.init(.swap, "a", other: "c")) } == [.swap])
        #expect(try kinds { $0.apply(.init(.resize, "c", direction: .down, step: 0.1)) } == [.divide])
        #expect(try kinds { $0.apply(.init(.move, "c")) } == [.move])
        #expect(try kinds { $0.apply(.init(.title, "a", title: "x")) } == [.title])
    }

    @Test func aKindOfANewerVersionIsNoError() throws {
        let c = try JSONDecoder().decode(LayoutChange.self, from: Data(#"{"revision":3,"kind":"fold","pane":"a"}"#.utf8))
        var a = Arrangement()
        a.apply(.init(.place, "a"))
        #expect(c.kind == .other && c.revision == 3)
        let did = a.apply(c)
        #expect(!did)
    }
}

private extension Arrangement {
    static func shape(_ n: Node) -> String {
        switch n {
        case .leaf(let id, _): id ?? "?"
        case .split(let x, let f, let a, let b, _): "(\(shape(a)) \(x == .horizontal ? "|" : "-")\(Int((f * 1000).rounded())) \(shape(b)))"
        }
    }
}
