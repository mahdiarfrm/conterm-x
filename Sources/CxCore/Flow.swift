import Foundation

/// Follows what a terminal is sent, to know when something may be said in
/// between. Inside an escape sequence or a letter it would end that, and the
/// terminal would show what is left of it as text: of a picture, whole pages.
public struct Flow: Sendable {
    private enum State { case text, escape, control, string(endsWithBell: Bool), stringEscape }
    private var state = State.text
    /// The last three bytes, in which a letter may have begun.
    private var tail: [UInt8] = []
    public init() {}

    /// Nothing has begun that isn't over.
    public var isWhole: Bool {
        guard case .text = state else { return false }
        for (i, b) in tail.reversed().enumerated() where b & 0xC0 != 0x80 {
            return (b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1) <= i + 1
        }
        return true
    }

    public mutating func push(_ data: Data) { data.withUnsafeBytes { push($0) } }
    public mutating func push(_ bytes: UnsafeRawBufferPointer) {
        tail = Array((tail + bytes.suffix(3)).suffix(3))
        var i = 0
        while i < bytes.count {
            // Nearly all output is text; get past it at memory speed.
            if case .text = state {
                guard let p = memchr(bytes.baseAddress! + i, 0x1B, bytes.count - i) else { return }
                i = UnsafeRawPointer(p) - bytes.baseAddress! + 1
                state = .escape
                continue
            }
            let b = bytes[i]
            i += 1
            switch (state, b) {
            case (_, 0x18), (_, 0x1A): state = .text
            case (.string, 0x1B): state = .stringEscape
            case (.string(endsWithBell: true), 0x07): state = .text
            case (.string, _): break
            case (_, 0x1B): state = .escape
            case (.escape, _), (.stringEscape, _): state = Self.after(b)
            case (.control, 0x40...0x7E): state = .text
            case (.control, _), (.text, _): break
            }
        }
    }

    /// What the byte after an escape begins.
    private static func after(_ b: UInt8) -> State {
        switch b {
        case 0x5B: .control
        case 0x5D: .string(endsWithBell: true)
        case 0x50, 0x58, 0x5E, 0x5F: .string(endsWithBell: false)
        // One more is to come, as in `ESC ( B`.
        case 0x20...0x2F: .escape
        default: .text
        }
    }
}
