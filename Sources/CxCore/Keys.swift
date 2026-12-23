import Foundation

/// A key with its modifiers, as `cmd+shift+y` in init.lua.
public struct KeyChord: Hashable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let ctrl = Modifiers(rawValue: 1), opt = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4), cmd = Modifiers(rawValue: 8)
    }
    public var modifiers: Modifiers
    /// What the key types on its own, in lower case, or its name.
    public var key: String
    public static let esc = KeyChord([], "esc")
    public init(_ modifiers: Modifiers, _ key: String) { self.modifiers = modifiers; self.key = key }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ d: String) { description = d }
    }

    private static let words: [String: Modifiers] = [
        "ctrl": .ctrl, "control": .ctrl, "opt": .opt, "option": .opt, "alt": .opt,
        "shift": .shift, "cmd": .cmd, "command": .cmd, "super": .cmd,
    ]
    private static let names: [String: String] = [
        "enter": "enter", "return": "enter", "esc": "esc", "escape": "esc", "tab": "tab", "space": "space",
        "backspace": "backspace", "delete": "delete", "up": "up", "down": "down", "left": "left", "right": "right",
        "home": "home", "end": "end", "pageup": "pageup", "pagedown": "pagedown", "plus": "+",
    ]
    public static let functionKeys = Set((1...20).map { "f\($0)" })

    public init(parsing text: String) throws {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        modifiers = []
        for p in parts.dropLast() {
            guard let m = Self.words[p] else {
                throw Problem(p.isEmpty ? "“\(text)” is not a key; for + write plus" : "“\(p)” is not a modifier (cmd, ctrl, opt, shift)")
            }
            modifiers.insert(m)
        }
        let k = parts.last ?? ""
        if let n = Self.names[k] { key = n } else if k.count == 1 || Self.functionKeys.contains(k) { key = k } else {
            throw Problem(k.isEmpty ? "“\(text)” is not a key; for + write plus" : "“\(k)” is not a key")
        }
    }

    /// `ctrl+a > n`: one key after another.
    public static func sequence(_ text: String) throws -> [KeyChord] {
        try text.split(separator: ">", omittingEmptySubsequences: false).map {
            guard $0.contains(where: { !$0.isWhitespace }) else { throw Problem("“\(text)” has a key missing; for > write shift+.") }
            return try KeyChord(parsing: String($0))
        }
    }

    /// Whether it could be someone typing. Such a key never starts anything.
    public var isTyping: Bool {
        modifiers.isDisjoint(with: [.cmd, .ctrl]) && !Self.functionKeys.contains(key)
            // ⌥ writes letters of its own, but not with these.
            && !(modifiers.contains(.opt) && ["up", "down", "left", "right", "home", "end", "pageup", "pagedown"].contains(key))
    }

    public var description: String {
        written(["ctrl+", "opt+", "shift+", "cmd+"]) + (key == "+" ? "plus" : key)
    }

    /// As menus write it: ⇧⌘Y.
    public var symbols: String {
        let glyphs = ["enter": "↩", "esc": "⎋", "tab": "⇥", "space": "␣", "backspace": "⌫", "delete": "⌦", "up": "↑",
                      "down": "↓", "left": "←", "right": "→", "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟"]
        return written(["⌃", "⌥", "⇧", "⌘"]) + (glyphs[key] ?? key.uppercased())
    }

    private func written(_ names: [String]) -> String {
        let order: [Modifiers] = [.ctrl, .opt, .shift, .cmd]
        return zip(order, names).filter { modifiers.contains($0.0) }.map(\.1).joined()
    }
}

/// Decides what a key press means under the bindings of init.lua. Anything
/// that isn't theirs is passed on; only a mode, or a sequence that has begun,
/// keeps keys to itself.
public struct KeyMachine: Sendable {
    public enum Outcome: Equatable, Sendable { case pass, swallow, run(String), entered(String), left }
    /// How long a begun sequence waits for its next key.
    public static let patience: TimeInterval = 1.5

    private indirect enum Node: Sendable { case action(String), more([KeyChord: Node]) }
    private var root: [KeyChord: Node] = [:]
    private var modes: [String: [KeyChord: Node]] = [:]
    private var begun: (at: [KeyChord: Node], first: KeyChord, until: TimeInterval)?
    public private(set) var mode: String?

    public init() {}

    /// Whether the next key is ours whatever it is.
    public func isWaiting(at now: TimeInterval) -> Bool { mode != nil || (begun.map { $0.until > now } ?? false) }

    /// `action` is a name; `mode:x` enters the mode x.
    public mutating func bind(_ keys: [KeyChord], to action: String, in mode: String? = nil) throws {
        guard let first = keys.first else { throw KeyChord.Problem("no key") }
        if let mode {
            guard keys.count == 1 else { throw KeyChord.Problem("a mode takes single keys, not sequences") }
            guard first != KeyChord.esc else { throw KeyChord.Problem("esc leaves the mode") }
            modes[mode, default: [:]][first] = .action(action)
            return
        }
        guard !first.isTyping else {
            throw KeyChord.Problem("\(first) alone would get in the way of typing; start with cmd, ctrl or a function key")
        }
        guard !keys.dropFirst().contains(KeyChord.esc) else { throw KeyChord.Problem("esc gives up a sequence") }
        try Self.insert(keys[...], action, into: &root, path: [])
    }

    private static func insert(_ keys: ArraySlice<KeyChord>, _ action: String, into tree: inout [KeyChord: Node],
                               path: [KeyChord]) throws {
        let k = keys.first!, here = path + [k], name = here.map(\.description).joined(separator: " > ")
        if keys.count == 1 {
            if case .more = tree[k] { throw KeyChord.Problem("\(name) already begins a longer sequence") }
            tree[k] = .action(action)
            return
        }
        var next: [KeyChord: Node] = [:]
        switch tree[k] {
        case .more(let m): next = m
        case .action: throw KeyChord.Problem("\(name) is already bound, so nothing can follow it")
        case nil: break
        }
        try insert(keys.dropFirst(), action, into: &next, path: here)
        tree[k] = .more(next)
    }

    public mutating func define(mode: String) { modes[mode] = modes[mode] ?? [:] }

    /// `chords`: the ways to read the one key that was pressed, best first.
    public mutating func press(_ chords: [KeyChord], at now: TimeInterval) -> Outcome {
        guard let first = chords.first else { return .pass }
        let commanded = first.modifiers.contains(.cmd)
        if let b = begun {
            begun = nil
            if b.until > now {
                if first == KeyChord.esc { return .swallow }
                if let hit = Self.find(chords, in: b.at) { return follow(hit.node, first: b.first, now) }
                // Twice is once for the terminal: ctrl+a ctrl+a types ctrl+a.
                if chords.contains(b.first) || commanded { return .pass }
                return .swallow
            }
        }
        if let m = mode {
            if first == KeyChord.esc { mode = nil; return .left }
            if let hit = Self.find(chords, in: modes[m] ?? [:]) { return follow(hit.node, first: hit.chord, now) }
            if !commanded, Self.find(chords, in: root) == nil { return .swallow }
        }
        guard let hit = Self.find(chords, in: root) else { return .pass }
        return follow(hit.node, first: hit.chord, now)
    }

    private static func find(_ chords: [KeyChord], in tree: [KeyChord: Node]) -> (chord: KeyChord, node: Node)? {
        for c in chords { if let n = tree[c] { return (c, n) } }
        return nil
    }

    private mutating func follow(_ node: Node, first: KeyChord, _ now: TimeInterval) -> Outcome {
        switch node {
        case .more(let m):
            begun = (m, first, now + Self.patience)
            return .swallow
        case .action(let a):
            guard a.hasPrefix(CxActions.modePrefix) else { return .run(a) }
            mode = String(a.dropFirst(CxActions.modePrefix.count))
            return .entered(mode!)
        }
    }
}
