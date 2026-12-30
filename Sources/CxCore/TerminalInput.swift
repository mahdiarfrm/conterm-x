import Foundation

/// What a terminal sends a full-screen program: keys, clicks and pastes.
public struct TerminalInput: Sendable {
    public enum Event: Equatable, Sendable {
        /// Named as `cx key` names them: `a`, `enter`, `ctrl-r`, `shift-tab`.
        case key(String)
        case paste(String)
        /// The cell is counted from zero.
        case click(x: Int, y: Int, button: String)
        case wheel(x: Int, y: Int, up: Bool)
    }
    private var buffer: [UInt8] = []
    public init() {}

    /// An escape that may be a key of its own or the start of something.
    public var isWaiting: Bool { !buffer.isEmpty && !isPasting }
    private var isPasting: Bool { buffer.starts(with: Self.pasteStart) }
    private static let pasteStart = Array("\u{1b}[200~".utf8), pasteEnd = Array("\u{1b}[201~".utf8)
    /// Enough for any paste worth drawing.
    private static let limit = 8 << 20

    public mutating func push(_ bytes: some Sequence<UInt8>) -> [Event] {
        buffer += bytes
        return take(all: false)
    }

    /// Nothing followed: an escape was the key.
    public mutating func settle() -> [Event] { isPasting ? [] : take(all: true) }

    private mutating func take(all: Bool) -> [Event] {
        var out: [Event] = [], at = 0
        loop: while at < buffer.count {
            let b = buffer[at], left = buffer.count - at
            if b == 0x1B {
                guard left > 1 else {
                    if all { out.append(.key("esc")); at += 1 }
                    break
                }
                switch buffer[at + 1] {
                case UInt8(ascii: "["), UInt8(ascii: "O"):
                    if left == 2 {
                        if all { out.append(.key("alt-" + String(UnicodeScalar(buffer[at + 1])))); at += 2 }
                        break loop
                    }
                    if buffer[at...].starts(with: Self.pasteStart) {
                        let from = at + Self.pasteStart.count
                        guard let end = Self.find(Self.pasteEnd, in: buffer, from: from) else {
                            if left > Self.limit { at = buffer.count }
                            break loop
                        }
                        out.append(.paste(String(decoding: buffer[from..<end], as: UTF8.self)))
                        at = end + Self.pasteEnd.count
                        continue
                    }
                    guard let end = buffer[(at + 2)...].firstIndex(where: { (0x40...0x7E).contains($0) }) else {
                        if all || left > 64 { at = buffer.count }
                        break loop
                    }
                    if let e = Self.sequence(Array(buffer[(at + 2)..<end]), buffer[end]) { out.append(e) }
                    at = end + 1
                case 0x1B: out.append(.key("esc")); at += 1
                default:
                    guard let (k, n) = Self.key(buffer[(at + 1)...], all: all) else { break loop }
                    out.append(.key("alt-" + k)); at += 1 + n
                }
                continue
            }
            guard let (k, n) = Self.key(buffer[at...], all: all) else { break }
            out.append(.key(k)); at += n
        }
        buffer.removeFirst(at)
        return out
    }

    private static func find(_ needle: [UInt8], in all: [UInt8], from: Int) -> Int? {
        guard all.count - from >= needle.count else { return nil }
        return (from...(all.count - needle.count)).first { all[$0] == needle[0] && all[$0..<($0 + needle.count)].elementsEqual(needle) }
    }

    /// One typed character; nil while the rest of it is on its way.
    private static func key(_ b: ArraySlice<UInt8>, all: Bool) -> (String, Int)? {
        let c = b.first!
        switch c {
        case 0x00: return ("ctrl-space", 1)
        case 0x09: return ("tab", 1)
        case 0x0D: return ("enter", 1)
        case 0x20: return ("space", 1)
        case 0x7F: return ("backspace", 1)
        case 0x01...0x1A: return ("ctrl-" + String(UnicodeScalar(c + 0x60)), 1)
        case 0x1C...0x1F: return ("ctrl-" + String(UnicodeScalar(c + 0x40)), 1)
        case 0x21..<0x7F: return (String(UnicodeScalar(c)), 1)
        default:
            let n = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1
            if b.count < n { return all ? ("\u{FFFD}", b.count) : nil }
            return (String(decoding: b.prefix(n), as: UTF8.self), n)
        }
    }

    private static let letters: [UInt8: String] = [
        0x41: "up", 0x42: "down", 0x43: "right", 0x44: "left", 0x46: "end", 0x48: "home",
        0x50: "f1", 0x51: "f2", 0x52: "f3", 0x53: "f4",
    ]
    private static let numbers = [
        1: "home", 2: "insert", 3: "delete", 4: "end", 5: "pageup", 6: "pagedown", 7: "home", 8: "end", 11: "f1", 12: "f2", 13: "f3", 14: "f4",
        15: "f5", 17: "f6", 18: "f7", 19: "f8", 20: "f9", 21: "f10", 23: "f11", 24: "f12",
    ]

    private static func sequence(_ body: [UInt8], _ final: UInt8) -> Event? {
        let text = String(decoding: body, as: UTF8.self)
        if text.hasPrefix("<") {
            let n = text.dropFirst().split(separator: ";").compactMap { Int($0) }
            guard n.count == 3, n[1] > 0, n[2] > 0, final == UInt8(ascii: "M") else { return nil }
            let x = n[1] - 1, y = n[2] - 1
            if n[0] & 64 != 0 { return n[0] & 2 == 0 ? .wheel(x: x, y: y, up: n[0] & 1 == 0) : nil }
            guard n[0] & 32 == 0, n[0] & 3 < 3 else { return nil }
            return .click(x: x, y: y, button: ["left", "middle", "right"][n[0] & 3])
        }
        if final == UInt8(ascii: "Z") { return .key("shift-tab") }
        let n = text.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) }
        let held = max(0, (n.count > 1 ? n[1] ?? 1 : 1) - 1)
        let with = (held & 4 != 0 ? "ctrl-" : "") + (held & 2 != 0 ? "alt-" : "") + (held & 1 != 0 ? "shift-" : "")
        // As a program is told that asked for the keyboard protocol of Kitty.
        if final == UInt8(ascii: "u") {
            guard let code = n.first ?? nil, let c = UInt8(exactly: code), let (k, _) = key([c], all: true), !k.hasPrefix("ctrl-") || c == 0x1B else { return nil }
            return .key(with + (c == 0x1B ? "esc" : k))
        }
        guard let name = final == UInt8(ascii: "~") ? n.first.flatMap({ $0 }).flatMap({ numbers[$0] }) : letters[final] else { return nil }
        return .key(with + name)
    }
}
