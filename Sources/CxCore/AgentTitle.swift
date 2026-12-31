import Foundation

/// How an agent stands, by the mark at the start of its terminal title. Claude Code
/// changes it the moment it goes to work or stops, also when a question is
/// answered or a turn broken off, of which its hooks say nothing.
public enum AgentTitle {
    public enum Mark: Sendable { case works, rests }

    /// Nil for a title that tells nothing of it.
    public static func mark(_ title: String) -> Mark? {
        guard let first = title.unicodeScalars.first else { return nil }
        if first == "\u{2733}" { return .rests }
        return isSpinner(first) ? .works : nil
    }

    /// The longest name of a chat worth keeping; a tab shows less.
    static let limit = 80

    /// The chat it names: `✳ Fix the login`, with a mark that turns while the
    /// agent works. Nil when the title isn't an agent's, and `.some(nil)` when that
    /// has no name for the chat yet.
    public static func chat(in title: String) -> String?? {
        guard let first = title.unicodeScalars.first,
              (0x2720...0x274B).contains(first.value) || isSpinner(first) || first == "·" || first == "✢" else { return nil }
        let name = title.dropFirst().trimmingCharacters(in: .whitespaces)
        return .some(name.isEmpty || isUnnamed(name) ? nil : clipped(name))
    }
    public static func isUnnamed(_ name: String) -> Bool { ["claude", "claude code"].contains(name.lowercased()) }
    public static func clipped(_ s: String) -> String {
        let s = s.withoutControls.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.count > limit ? s.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    /// The cells of braille and the parts of a circle that turn.
    public static func isSpinner(_ s: Unicode.Scalar) -> Bool {
        (0x2800...0x28FF).contains(s.value) || (0x25D0...0x25D7).contains(s.value) || (0x25F4...0x25F7).contains(s.value)
    }
}
