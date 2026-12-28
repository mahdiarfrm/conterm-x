import Foundation

// What makes one arrangement into another. A window sends all of its layout, of
// which the server takes only what is new in it; and what was done can be taken
// back by going from how it was after to how it was before.

extension Arrangement {
    /// The changes that make this into `other`, as far as anybody but a window
    /// cares: which panes there are and where, the dividers, the groups, the
    /// order of the tabs and the names given to them. Nil if a pane of either
    /// has no ID, as in records from before they had one that lasts.
    public func changes(to other: Arrangement) -> [LayoutChange]? {
        guard (tabs + other.tabs).allSatisfy({ $0.tree?.leaves.contains(nil) == false }) else { return nil }
        var now = self, out: [LayoutChange] = []
        func make(_ c: LayoutChange) { if now.apply(c) { out.append(c) } }

        let wanted = Set(other.panes)
        for p in panes where !wanted.contains(p) { make(.init(.remove, p)) }

        // Every pane into its tab, next to the one it is next to there.
        var taken: Set<String> = []
        for t in other.tabs {
            guard let tree = t.tree else { continue }
            var home: String?
            for p in tree.panes {
                let at = now.index(of: p)
                if let home {
                    if at == nil || at != now.index(of: home) {
                        let inTab = Set(now.index(of: home).map { now.tabs[$0].panes } ?? []), spot = tree.spot(of: p, among: inTab) ?? (home, .horizontal)
                        if at == nil { make(.init(.place, p, other: spot.0, axis: spot.1, leaf: tree.leaf(p))) } else { make(.init(.move, p, other: spot.0, axis: spot.1)) }
                    }
                } else {
                    if at == nil { make(.init(.place, p, title: t.title, leaf: tree.leaf(p))) }
                    // Its tab belongs to one that came before.
                    else if let at, !taken.isDisjoint(with: now.tabs[at].panes) { make(.init(.move, p, title: t.title)) }
                    home = p
                }
                taken.insert(p)
            }
        }
        for t in other.tabs {
            guard let tree = t.tree, let first = tree.panes.first, let i = now.index(of: first), let mine = now.tabs[i].tree else { continue }
            guard !mine.isShaped(like: tree) else { continue }
            let a = mine.panes, b = tree.panes, moved = a.indices.filter { a.count == b.count && a[$0] != b[$0] }
            if moved.count == 2 {
                var try1 = now
                try1.apply(.init(.swap, a[moved[0]], other: a[moved[1]]))
                if let t = try1.tabs[i].tree, t.isShaped(like: tree) { make(.init(.swap, a[moved[0]], other: a[moved[1]])); continue }
            }
            make(.init(.arrange, first, tree: tree.outline))
        }
        for t in other.tabs {
            guard let tree = t.tree, let first = tree.panes.first, let i = now.index(of: first), let mine = now.tabs[i].tree else { continue }
            let had = Dictionary(uniqueKeysWithValues: mine.dividers.map { ($0.before + $0.after, $0.share) })
            for d in tree.dividers where abs((had[d.before + d.after] ?? d.share) - d.share) > 0.0005 {
                var c = LayoutChange(.divide, d.before, share: d.share)
                c.other = d.after
                make(c)
            }
        }
        var together: [String?: [String]] = [:]
        for t in other.tabs {
            guard let p = t.panes.first, let i = now.index(of: p), now.tabs[i].group != t.group else { continue }
            together[t.group, default: []].append(p)
        }
        func name(_ g: String?) -> String? { g.flatMap { g in other.groups.first { $0.id == g }?.name } }
        for (g, panes) in together.sorted(by: { ($0.key ?? "") < ($1.key ?? "") }) {
            // A group nobody has named can't be told of.
            guard g == nil || name(g) != nil else { continue }
            make(.init(.group, regroup: .init(panes: panes, group: g, name: name(g))))
        }
        for g in now.groups { if let n = name(g.id), n != g.name { make(.init(.group, regroup: .init(group: g.id, name: n))) } }
        for t in other.tabs {
            guard let p = t.panes.first, let i = now.index(of: p) else { continue }
            if t.isNamed { if !now.tabs[i].isNamed || now.tabs[i].title != t.title { make(.init(.title, p, title: t.title)) } }
            else if now.tabs[i].isNamed { make(.init(.title, p)) }
        }
        for (i, t) in other.tabs.enumerated() {
            guard let p = t.panes.first, let at = now.index(of: p), at != i else { continue }
            make(.init(.order, p, index: i))
        }
        return out
    }

    /// The same to everybody but a window.
    public func isLike(_ other: Arrangement) -> Bool { changes(to: other)?.isEmpty == true }

    /// What a window knows better than anybody: what its shells print and where
    /// they are, and the names its tabs give themselves. With `all`, how the
    /// window looks too.
    public mutating func takeDetails(from w: Arrangement, all: Bool) {
        for i in tabs.indices {
            tabs[i].tree = tabs[i].tree?.mapping { id, n in
                guard let id, case .leaf(_, let rest)? = w.index(of: id).flatMap({ w.tabs[$0].tree?.leaf(id) }) else { return n }
                return .leaf(id, rest: rest)
            }
            guard let p = tabs[i].panes.first(where: { w.index(of: $0) != nil }), let theirs = w.index(of: p).map({ w.tabs[$0] }) else { continue }
            let named = tabs[i].rest["customTitle"]
            tabs[i].rest = theirs.rest
            tabs[i].rest["customTitle"] = named
            if !tabs[i].isNamed { tabs[i].title = theirs.title }
            let ids = theirs.panes
            tabs[i].active = theirs.active.flatMap { ids.indices.contains($0) ? tabs[i].panes.firstIndex(of: ids[$0]) : nil } ?? tabs[i].active
        }
        guard all else { return }
        rest = w.rest
    }

    /// The pane that is worked in, by which the session opens again.
    public var inUse: String? {
        guard tabs.indices.contains(selected) else { return nil }
        let panes = tabs[selected].panes, at = tabs[selected].active ?? 0
        return panes.indices.contains(at) ? panes[at] : panes.first
    }
    public mutating func use(_ pane: String) {
        guard let i = index(of: pane) else { return }
        selected = i
        // Without one it is the first, and stays as it was written.
        let at = tabs[i].panes.firstIndex(of: pane)
        if at != tabs[i].active ?? 0 { tabs[i].active = at }
    }

    /// Without histories and what belongs to a window: as much as is kept of
    /// each moment.
    public var plain: Arrangement {
        var a = self
        a.rest = [:]
        a.selected = 0
        for i in a.tabs.indices {
            a.tabs[i].active = nil
            a.tabs[i].rest = tabs[i].rest.filter { ["customTitle", "indexLabel", "cwd"].contains($0.key) }
            a.tabs[i].tree = tabs[i].tree?.mapping { _, n in
                guard case .leaf(let id, let rest) = n else { return n }
                return .leaf(id, rest: rest.filter { ["cwd", "type", "host"].contains($0.key) })
            }
        }
        return a
    }

    mutating func arrange(_ i: Int, _ outline: JSON) {
        let named = Node.panes(outline: outline), there = Set(panes), here = tabs[i].panes
        let ids = here, active = tabs[i].active.flatMap { ids.indices.contains($0) ? ids[$0] : nil }
        var leaves: [String: Node] = [:]
        for t in tabs { for p in t.panes where named.contains(p) || here.contains(p) { leaves[p] = t.tree?.leaf(p) } }
        guard var new = Node(outline: outline, { there.contains($0) ? leaves[$0] : nil }) else { return }
        // Of those the change didn't know, none is lost.
        for p in here where !named.contains(p) { if let l = leaves[p] { new = .split(.horizontal, fraction: 0.5, new, l, rest: [:]) } }
        tabs[i].tree = new
        if tabs[i].active != nil { tabs[i].active = active.flatMap { new.panes.firstIndex(of: $0) } ?? 0 }
        let mine = Set(new.panes)
        for j in tabs.indices.reversed() where j != i && !mine.isDisjoint(with: tabs[j].panes) { drop(mine, from: j) }
    }
}

extension Arrangement.Tab {
    /// Whether its name was given to it.
    public var isNamed: Bool { rest["customTitle"]?.flag == true }
}

extension Arrangement.Node {
    var outline: JSON {
        switch self {
        case .leaf(let id, let its): .object(some: ["pane": id.map { .text($0) }, "type": its["type"], "host": its["host"]])
        case .split(let axis, let f, let a, let b, _):
            .object(["split": .text(axis.rawValue), "fraction": .number(f), "first": a.outline, "second": b.outline])
        }
    }
    public static func panes(outline o: JSON) -> [String] {
        if let p = o["pane"]?.text { return [p] }
        return (o["first"].map(panes) ?? []) + (o["second"].map(panes) ?? [])
    }
    /// With the leaves that `leaf` gives; without the others.
    init?(outline o: JSON, _ leaf: (String) -> Arrangement.Node?) {
        if let p = o["pane"]?.text {
            guard let l = leaf(p) else { return nil }
            self = l
            return
        }
        let a = o["first"].flatMap { Self(outline: $0, leaf) }, b = o["second"].flatMap { Self(outline: $0, leaf) }
        guard let a, let b else {
            guard let one = a ?? b else { return nil }
            self = one
            return
        }
        self = .split(o["split"]?.text.flatMap(Cx.Axis.init) ?? .horizontal, fraction: o["fraction"]?.share ?? 0.5, a, b, rest: [:])
    }
    /// The same panes split the same way, wherever the dividers are.
    func isShaped(like o: Arrangement.Node) -> Bool {
        switch (self, o) {
        case (.leaf(let a, _), .leaf(let b, _)): a == b
        case (.split(let x, _, let a, let b, _), .split(let y, _, let c, let d, _)): x == y && a.isShaped(like: c) && b.isShaped(like: d)
        default: false
        }
    }
    /// Each by the panes on its two sides, of which no other divider has both.
    var dividers: [(before: String, after: String, share: Double)] {
        guard case .split(_, let f, let a, let b, _) = self else { return [] }
        return [(a.panes.last ?? "", b.panes.first ?? "", f)] + a.dividers + b.dividers
    }
    /// The divider with `a` before it and `b` after it.
    func dividing(_ a: String, _ b: String, at share: Double) -> Arrangement.Node? {
        guard case .split(let x, let f, let one, let two, let rest) = self else { return nil }
        if one.has(a), two.has(b) { return .split(x, fraction: share, one, two, rest: rest) }
        if one.has(a), one.has(b) { return one.dividing(a, b, at: share).map { .split(x, fraction: f, $0, two, rest: rest) } }
        if two.has(a), two.has(b) { return two.dividing(a, b, at: share).map { .split(x, fraction: f, one, $0, rest: rest) } }
        return nil
    }
    /// Next to which of `others` a pane is, and how they are split.
    func spot(of id: String, among others: Set<String>) -> (String, Cx.Axis)? {
        guard case .split(let x, _, let a, let b, _) = self else { return nil }
        let (mine, next) = a.has(id) ? (a, b) : (b, a)
        guard mine.has(id) else { return nil }
        if let s = mine.spot(of: id, among: others) { return s }
        return (a.has(id) ? next.panes.first : next.panes.last).flatMap { others.contains($0) ? ($0, x) : nil }
            ?? next.panes.first { others.contains($0) }.map { ($0, x) }
    }
}

extension LayoutChange {
    init(_ kind: Kind, _ pane: String, other: String? = nil, axis: Cx.Axis? = nil, title: String? = nil, leaf: Arrangement.Node?) {
        var its: [String: JSON] = [:]
        if case .leaf(_, let rest)? = leaf { its = rest }
        self.init(kind, pane, other: other, axis: axis, cwd: its["cwd"]?.text, type: its["type"]?.text, host: its["host"]?.text, title: title)
    }
}

extension JSON {
    /// A fraction, which may have been written as a whole number.
    public var share: Double? { switch self { case .number(let d): d; case .integer(let i): Double(i); default: nil } }
}
