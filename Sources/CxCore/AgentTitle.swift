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

    /// The cells of braille and the parts of a circle that turn.
    public static func isSpinner(_ s: Unicode.Scalar) -> Bool {
        (0x2800...0x28FF).contains(s.value) || (0x25D0...0x25D7).contains(s.value) || (0x25F4...0x25F7).contains(s.value)
    }
}
