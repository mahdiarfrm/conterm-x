import Foundation

/// How a session's tabs and splits are arranged. It reads and writes the
/// record the app has always kept, and carries along what it doesn't know in
/// there: the window's place and theme, history, and whatever comes later.
public struct Arrangement: Equatable, Sendable {
    public indirect enum Node: Equatable, Sendable {
        /// Without an ID in records from before panes had one that lasts.
        case leaf(String?, rest: [String: JSON])
        /// `fraction` is the share of the first, which is at the left or top.
        case split(Cx.Axis, fraction: Double, Node, Node, rest: [String: JSON])

        /// `type` is that of a block that is no terminal; `host` the machine it
        /// runs on, when not the one that keeps the session.
        public static func pane(_ id: String, cwd: String? = nil, type: String? = nil, host: String? = nil) -> Node {
            var rest: [String: JSON] = [:]
            rest["cwd"] = cwd.map { .text($0) }
            rest["type"] = type.map { .text($0) }
            rest["host"] = host.map { .text($0) }
            return .leaf(id, rest: rest)
        }
    }
    public struct Tab: Equatable, Sendable {
        public var title: String
        public var tree: Node?
        public var group: String?
        /// Which of its panes is in use, counted from the first.
        var active: Int?
        var rest: [String: JSON]
    }
    public struct Group: Equatable, Sendable {
        public var id: String, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    public var tabs: [Tab] = []
    public var groups: [Group] = []
    public var selected = 0
    var rest: [String: JSON] = ["frame": .text("")]

    public init() {}
    public var panes: [String] { tabs.flatMap(\.panes) }
    /// The machines of the panes that run on another than the session is kept on.
    public var hosts: [String: String] { tabs.reduce(into: [:]) { $1.tree?.addHosts(to: &$0) } }
    /// The terminals on the machine that keeps the session, and the folder each
    /// was in.
    public var terminals: [(id: String, folder: String?)] { tabs.flatMap { $0.tree?.terminals ?? [] } }
}

extension Arrangement.Tab {
    public var panes: [String] { tree?.panes ?? [] }
}

extension Arrangement.Node {
    /// From the first to the last, as they are numbered.
    var leaves: [String?] {
        switch self {
        case .leaf(let id, _): [id]
        case .split(_, _, let a, let b, _): a.leaves + b.leaves
        }
    }
    public var panes: [String] { leaves.compactMap { $0 } }
    func has(_ id: String) -> Bool { leaves.contains(id) }
    fileprivate var terminals: [(id: String, folder: String?)] {
        switch self {
        case .leaf(let id, let its): if let id, its["type"]?.text == nil, its["host"]?.text == nil { [(id, its["cwd"]?.text)] } else { [] }
        case .split(_, _, let a, let b, _): a.terminals + b.terminals
        }
    }
    fileprivate func addHosts(to all: inout [String: String]) {
        switch self {
        case .leaf(let id, let its): if let id, let h = its["host"]?.text { all[id] = h }
        case .split(_, _, let a, let b, _): a.addHosts(to: &all); b.addHosts(to: &all)
        }
    }

    /// With every leaf replaced by what `change` makes of it; without those it
    /// makes nothing of. Nil when none is left.
    func mapping(_ change: (String?, Arrangement.Node) -> Arrangement.Node?) -> Arrangement.Node? {
        switch self {
        case .leaf(let id, _): return change(id, self)
        case .split(let axis, let f, let a, let b, let rest):
            guard let one = a.mapping(change) else { return b.mapping(change) }
            guard let two = b.mapping(change) else { return one }
            return .split(axis, fraction: f, one, two, rest: rest)
        }
    }
    func leaf(_ id: String) -> Arrangement.Node? {
        switch self {
        case .leaf(let mine, _): mine == id ? self : nil
        case .split(_, _, let a, let b, _): a.leaf(id) ?? b.leaf(id)
        }
    }

    /// Moves the nearest divider that way by a share of its split: of a pane's
    /// two sides the one towards `to`, or the other when the pane reaches the
    /// edge there. The app's `PaneTree.resize` does the same to a window.
    func resizing(_ id: String, _ to: LayoutChange.Direction, by step: Double) -> Arrangement.Node? {
        let axis: Cx.Axis = to == .left || to == .right ? .horizontal : .vertical, forward = to == .right || to == .down
        /// The splits around the pane, the nearest last, by the turns taken.
        var around: [(turns: [Bool], inFirst: Bool)] = []
        func walk(_ n: Arrangement.Node, _ turns: [Bool]) {
            guard case .split(let x, _, let a, let b, _) = n else { return }
            let first = a.has(id)
            guard first || b.has(id) else { return }
            if x == axis { around.append((turns, first)) }
            walk(first ? a : b, turns + [first])
        }
        walk(self, [])
        guard let at = around.last(where: { $0.inFirst == forward }) ?? around.last else { return nil }
        func change(_ n: Arrangement.Node, _ turns: ArraySlice<Bool>) -> Arrangement.Node? {
            guard case .split(let x, let f, let a, let b, let rest) = n else { return nil }
            guard let first = turns.first else {
                let new = min(max(f + (forward ? step : -step), 0.1), 0.9)
                return new == f ? nil : .split(x, fraction: new, a, b, rest: rest)
            }
            guard let inner = change(first ? a : b, turns.dropFirst()) else { return nil }
            return .split(x, fraction: f, first ? inner : a, first ? b : inner, rest: rest)
        }
        return change(self, at.turns[...])
    }
}

/// One change to an arrangement. The server numbers and keeps them, and both it
/// and each window carry them out on what they have. But for `swap` and
/// `resize`, which `cx` asks for, making one twice is the same as once.
public struct LayoutChange: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// `pane` is new: beside `other`, or in a tab of its own.
        case place
        /// It goes beside `other`, or into a tab of its own.
        case move
        /// It trades places with `other`, in the same tab.
        case swap
        /// The divider next to it moves by `step`, a share of its split.
        case resize
        case remove
        /// See `regroup`.
        case group
        /// The tab with `pane` in it is split like `tree`. Panes from other tabs
        /// come along, and none that is there is lost.
        case arrange
        /// The divider between `pane` and `other` leaves `share` to the first.
        case divide
        /// The tab with `pane` in it is called `title`, or without one by
        /// itself again.
        case title
        /// The tab with `pane` in it is number `index`, from 0.
        case order
        /// The session is called `title`, or nothing.
        case name
        /// Of a newer version. It does nothing here.
        case other

        public init(from d: Decoder) throws { self = Kind(rawValue: try d.singleValueContainer().decode(String.self)) ?? .other }
    }
    public enum Direction: String, Codable, Sendable { case left, right, up, down }

    /// Its number in the session, from 1. Given by the server.
    public var revision: UInt64
    public var kind: Kind
    public var pane: String?
    public var other: String?
    public var axis: Cx.Axis?
    public var cwd: String?
    /// Of a new pane that is no terminal.
    public var type: String?
    /// See `Placement.host`.
    public var host: String?
    /// See `Placement.streams`.
    public var streams: [String]?
    /// Of the tab it gets.
    public var title: String?
    public var direction: Direction?
    public var step: Double?
    public var regroup: Cx.Regroup?
    /// A window has it, so an app that can't say what it has seen isn't told
    /// again.
    public var settled: Bool?
    public var tree: JSON?
    public var share: Double?
    public var index: Int?
    /// The window that made it, which has it already.
    public var by: String?
    /// The login it came with over the tailnet.
    public var who: String?
    /// In seconds since 1970.
    public var at: Double?
    /// The number of the first of those made together.
    public var batch: UInt64?
    /// The `batch` this takes back.
    public var undoes: UInt64?

    public init(_ kind: Kind, _ pane: String? = nil, other: String? = nil, axis: Cx.Axis? = nil, cwd: String? = nil, type: String? = nil, host: String? = nil,
                title: String? = nil, direction: Direction? = nil, step: Double? = nil, regroup: Cx.Regroup? = nil) {
        revision = 0
        self.kind = kind; self.pane = pane; self.other = other; self.axis = axis; self.cwd = cwd; self.type = type; self.host = host
        self.title = title; self.direction = direction; self.step = step; self.regroup = regroup
    }
    /// Of a kind that apps before 0.21 can't read.
    public var isNew: Bool { [.arrange, .divide, .title, .order, .name, .other].contains(kind) }
    init(_ kind: Kind, _ pane: String?, tree: JSON? = nil, share: Double? = nil, index: Int? = nil) {
        self.init(kind, pane, other: nil)
        self.tree = tree; self.share = share; self.index = index
    }

    /// From the words `cx` sends for a pane: `resize left 10`, `swap <pane>`,
    /// `move [<pane>] [down]`. Nil for what is no change of the layout.
    public init?(_ words: [String], of pane: String) {
        switch words.first {
        case "resize":
            guard words.count > 2, let d = Direction(rawValue: words[1]), let n = Double(words[2]), n > 0, n < 100 else { return nil }
            self.init(.resize, pane, direction: d, step: n / 100)
        case "swap":
            guard words.count > 1 else { return nil }
            self.init(.swap, pane, other: words[1])
        case "move":
            let down = words.count > 1 && words.last == "down"
            self.init(.move, pane, other: words.dropFirst().first { $0 != "down" }, axis: down ? .vertical : .horizontal)
        default: return nil
        }
    }

    public var placement: Cx.Placement? { pane.map { .init(pane: $0, beside: other, axis: axis, cwd: cwd, type: type, host: host, streams: streams) } }
}

extension Arrangement {
    /// Carries out a change. False when it changes nothing here.
    @discardableResult
    public mutating func apply(_ c: LayoutChange) -> Bool {
        let before = self
        switch c.kind {
        case .place:
            guard let id = c.pane, index(of: id) == nil else { return false }
            put(.pane(id, cwd: c.cwd, type: c.type, host: c.host), id, c)
        case .move:
            guard let id = c.pane, id != c.other, let i = index(of: id), let leaf = tabs[i].tree?.leaf(id) else { return false }
            if let other = c.other { guard index(of: other) != nil else { return false } } else if tabs[i].tree?.leaves.count == 1 { return false }
            take(id)
            put(leaf, id, c)
        case .swap:
            guard let a = c.pane, let b = c.other, a != b, let i = index(of: a), i == index(of: b),
                  let x = tabs[i].tree?.leaf(a), let y = tabs[i].tree?.leaf(b) else { return false }
            change(i) { $0.mapping { id, n in id == a ? y : id == b ? x : n } }
        case .resize:
            guard let id = c.pane, let d = c.direction, let step = c.step, let i = index(of: id),
                  let tree = tabs[i].tree?.resizing(id, d, by: step) else { return false }
            tabs[i].tree = tree
        case .remove:
            guard let id = c.pane, index(of: id) != nil else { return false }
            take(id)
        case .group:
            guard let r = c.regroup else { return false }
            regroup(r)
        case .arrange:
            guard let t = c.tree, let i = ([c.pane].compactMap { $0 } + Node.panes(outline: t)).compactMap({ index(of: $0) }).first else { return false }
            arrange(i, t)
        case .divide:
            guard let a = c.pane, let b = c.other, let f = c.share, let i = index(of: a), let tree = tabs[i].tree?.dividing(a, b, at: min(max(f, 0.02), 0.98)) else { return false }
            tabs[i].tree = tree
        case .title:
            guard let i = c.pane.flatMap(index) else { return false }
            if let t = c.title { tabs[i].title = t }
            tabs[i].rest["customTitle"] = .flag(c.title != nil)
        case .order:
            guard let i = c.pane.flatMap(index), let to = c.index else { return false }
            let used = tabs.indices.contains(selected) ? tabs[selected].panes.first : nil
            let t = tabs.remove(at: i)
            tabs.insert(t, at: min(max(to, 0), tabs.count))
            if let used, let s = index(of: used) { selected = s }
        case .name, .other: return false
        }
        return self != before
    }

    public func index(of pane: String) -> Int? { tabs.firstIndex { $0.tree?.has(pane) == true } }

    /// Changes the tree of a tab, with the same pane in use as before.
    private mutating func change(_ i: Int, _ body: (Node) -> Node?) {
        guard let old = tabs[i].tree else { return }
        let ids = old.leaves, active = tabs[i].active.flatMap { ids.indices.contains($0) ? ids[$0] : nil }
        guard let new = body(old) else {
            tabs.remove(at: i)
            if selected > i || selected >= tabs.count { selected = max(0, selected - 1) }
            return
        }
        tabs[i].tree = new
        if tabs[i].active != nil { tabs[i].active = active.flatMap { new.leaves.firstIndex(of: $0) } ?? 0 }
    }
    private mutating func take(_ id: String) {
        guard let i = index(of: id) else { return }
        change(i) { $0.mapping { $0 == id ? nil : $1 } }
    }
    mutating func drop(_ ids: Set<String>, from i: Int) { change(i) { $0.mapping { id, n in id.map(ids.contains) == true ? nil : n } } }
    private mutating func put(_ leaf: Node, _ id: String, _ c: LayoutChange) {
        if let other = c.other, let i = index(of: other) {
            return change(i) { $0.mapping { $0 == other ? .split(c.axis ?? .horizontal, fraction: 0.5, $1, leaf, rest: [:]) : $1 } }
        }
        let used = Set(tabs.compactMap { $0.rest["indexLabel"]?.text })
        let label = (1...).lazy.map { "Terminal \($0)" }.first { !used.contains($0) }!
        var rest: [String: JSON] = ["customTitle": .flag(false), "indexLabel": .text(label)]
        if case .leaf(_, let its) = leaf { rest["cwd"] = its["cwd"] }
        tabs.append(Tab(title: c.title ?? label, tree: leaf, group: nil, active: nil, rest: rest))
    }

    private mutating func regroup(_ r: Cx.Regroup) {
        if let id = r.group, let name = r.name {
            if let i = groups.firstIndex(where: { $0.id == id }) { if r.panes == nil { groups[i].name = name } }
            else if r.panes != nil { groups.append(.init(id: id, name: name)) }
        }
        if let panes = r.panes {
            for i in tabs.indices where tabs[i].panes.contains(where: panes.contains) { tabs[i].group = r.group }
        }
        groups.removeAll { g in !tabs.contains { $0.group == g.id } }
    }
}

// MARK: The record

extension Arrangement {
    /// Nil when it is no record of an arrangement.
    public init?(_ data: Data) {
        guard let v = try? JSONDecoder().decode(JSON.self, from: data), case .object(var o) = v, case .list(let all)? = o.removeValue(forKey: "tabs") else { return nil }
        for t in all {
            guard case .object(var t) = t else { return nil }
            var tree: Node?
            if let n = t.removeValue(forKey: "tree"), n != .null {
                guard let node = Node(n) else { return nil }
                tree = node
            }
            tabs.append(Tab(title: t.removeValue(forKey: "title")?.text ?? "", tree: tree, group: t.removeValue(forKey: "groupID")?.text,
                            active: t.removeValue(forKey: "activePaneIndex")?.integer, rest: t))
        }
        groups = (o.removeValue(forKey: "groups")?.items ?? []).compactMap { g in g["id"]?.text.map { .init(id: $0, name: g["name"]?.text ?? "") } }
        selected = o.removeValue(forKey: "selectedIndex")?.integer ?? 0
        rest = o
    }

    public var data: Data? {
        var o = rest
        // A moment of the history has no window's place, and the app reads no
        // layout without one.
        o["frame"] = o["frame"] ?? .text("")
        o["selectedIndex"] = .integer(selected)
        o["groups"] = groups.isEmpty ? nil : .list(groups.map { .object(["id": .text($0.id), "name": .text($0.name)]) })
        o["tabs"] = .list(tabs.map { t in
            var o = t.rest
            o["title"] = .text(t.title)
            o["tree"] = t.tree?.json
            o["groupID"] = t.group.map { .text($0) }
            o["activePaneIndex"] = t.active.map { .integer($0) }
            return .object(o)
        })
        return try? JSONEncoder().encode(JSON.object(o))
    }

    /// Only what is where, without histories and what belongs to a window.
    public var outline: JSON {
        .list(tabs.map { t in
            .object(some: ["title": .text(t.title), "tree": t.tree?.outline,
                           "group": t.group.flatMap { id in groups.first { $0.id == id } }.map { .text($0.name) }])
        })
    }
}

extension Arrangement.Node {
    fileprivate init?(_ v: JSON) {
        guard case .object(var o) = v, let kind = o.removeValue(forKey: "kind")?.text else { return nil }
        guard kind == "split" else {
            guard kind == "leaf" else { return nil }
            self = .leaf(o.removeValue(forKey: "paneID")?.text, rest: o)
            return
        }
        let share: Double? = switch o.removeValue(forKey: "fraction") { case .number(let d): d; case .integer(let i): Double(i); default: nil }
        guard let axis = o.removeValue(forKey: "axis")?.text.flatMap(Cx.Axis.init), let share,
              let a = o.removeValue(forKey: "first").flatMap(Self.init), let b = o.removeValue(forKey: "second").flatMap(Self.init) else { return nil }
        self = .split(axis, fraction: share, a, b, rest: o)
    }
    fileprivate var json: JSON {
        switch self {
        case .leaf(let id, var o):
            o["kind"] = .text("leaf")
            o["paneID"] = id.map { .text($0) }
            return .object(o)
        case .split(let axis, let f, let a, let b, var o):
            o["kind"] = .text("split"); o["axis"] = .text(axis.rawValue); o["fraction"] = .number(f)
            o["first"] = a.json; o["second"] = b.json
            return .object(o)
        }
    }
}
