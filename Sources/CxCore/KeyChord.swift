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
