import Foundation

/// Keys in the notation that `nvim_input` takes: `a`, `<CR>`, `<C-S-Left>`.
public enum NvimKeys {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let shift = Modifiers(rawValue: 1), control = Modifiers(rawValue: 2), option = Modifiers(rawValue: 4), command = Modifiers(rawValue: 8)
        /// As in front of a key's name, or a mouse event's.
        public var prefix: String {
            (contains(.command) ? "D-" : "") + (contains(.control) ? "C-" : "") + (contains(.option) ? "M-" : "") + (contains(.shift) ? "S-" : "")
        }
        /// The letters alone, as `nvim_input_mouse` wants them.
        public var letters: String { prefix.filter { $0 != "-" } }
    }

    /// Text that stands for itself.
    public static func text(_ s: String) -> String { s.replacingOccurrences(of: "<", with: "<lt>") }

    /// A key with a name of its own.
    public static func named(_ name: String, _ m: Modifiers = []) -> String { "<\(m.prefix)\(name)>" }

    /// A key that types `character`, which Shift is already part of.
    public static func typed(_ character: String, _ m: Modifiers) -> String {
        if character == " ", m == .shift { return "<S-Space>" }
        let m = m.subtracting(character.lowercased() == character.uppercased() ? .shift : [])
        guard !m.subtracting(.shift).isEmpty else { return text(character) }
        let name = switch character { case "<": "lt"; case " ": "Space"; case "|": "Bar"; case "\\": "Bslash"; default: character }
        return "<\(m.prefix)\(name)>"
    }
}
