import Foundation

/// A value as Neovim sends and takes it.
public enum NvimValue: Sendable, Equatable {
    case null, flag(Bool), integer(Int), number(Double), text(String), list([NvimValue]), map([String: NvimValue])
    /// A buffer, window or tab page, by its number.
    case handle(Int)

    public var integer: Int? {
        switch self {
        case .integer(let i), .handle(let i): i
        case .number(let d): Int(exactly: d.rounded(.down))
        default: nil
        }
    }
    public var number: Double? { if case .number(let d) = self { d } else { integer.map(Double.init) } }
    public var text: String? { if case .text(let s) = self { s } else { nil } }
    public var flag: Bool? { if case .flag(let b) = self { b } else { nil } }
    public var list: [NvimValue] { if case .list(let l) = self { l } else { [] } }
    public var map: [String: NvimValue] { if case .map(let m) = self { m } else { [:] } }
    public subscript(_ i: Int) -> NvimValue { if case .list(let l) = self, l.indices.contains(i) { l[i] } else { .null } }
    public subscript(_ k: String) -> NvimValue? { if case .map(let m) = self { m[k] } else { nil } }
}

extension NvimValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral s: String) { self = .text(s) }
    public init(integerLiteral i: Int) { self = .integer(i) }
    public init(booleanLiteral b: Bool) { self = .flag(b) }
    public init(floatLiteral d: Double) { self = .number(d) }
    public init(arrayLiteral l: NvimValue...) { self = .list(l) }
    public init(dictionaryLiteral m: (String, NvimValue)...) { self = .map(Dictionary(m) { $1 }) }
}

/// MessagePack, as much of it as Neovim speaks.
enum MessagePack {
    struct Malformed: Error {}
    /// Deeper than anything Neovim says; a stream that isn't its would otherwise
    /// use up the stack.
    static let deepest = 64

    static func encode(_ v: NvimValue, into d: inout Data) {
        func big<T: FixedWidthInteger>(_ tag: UInt8, _ n: T) {
            d.append(tag)
            withUnsafeBytes(of: n.bigEndian) { d.append(contentsOf: $0) }
        }
        func count(_ n: Int, short: UInt8, most: Int, _ medium: UInt8, _ long: UInt8) {
            if n <= most { d.append(short | UInt8(n)) } else if n <= 0xFFFF { big(medium, UInt16(n)) } else { big(long, UInt32(n)) }
        }
        switch v {
        case .null: d.append(0xC0)
        case .flag(let b): d.append(b ? 0xC3 : 0xC2)
        case .integer(let i), .handle(let i):
            if (0..<128).contains(i) { d.append(UInt8(i)) } else if (-32..<0).contains(i) { d.append(UInt8(bitPattern: Int8(i))) } else { big(0xD3, Int64(i)) }
        case .number(let n): big(0xCB, n.bitPattern)
        case .text(let s):
            let n = s.utf8.count
            if n > 31, n < 256 { big(0xD9, UInt8(n)) } else { count(n, short: 0xA0, most: 31, 0xDA, 0xDB) }
            d.append(contentsOf: s.utf8)
        case .list(let l):
            count(l.count, short: 0x90, most: 15, 0xDC, 0xDD)
            for x in l { encode(x, into: &d) }
        case .map(let m):
            count(m.count, short: 0x80, most: 15, 0xDE, 0xDF)
            for (k, x) in m { encode(.text(k), into: &d); encode(x, into: &d) }
        }
    }

    /// Takes a stream apart. Pieces come as the socket has them, and a screen
    /// can take many; what was looked at once isn't looked at again.
    struct Parser {
        private var buffer: [UInt8] = []
        /// Where the next value starts, and how far it is known to be whole.
        private var start = 0, looked = 0
        /// How many values are missing before it is whole.
        private var missing = 1

        /// In bytes. Far more than a screen or an answer takes; without an end to
        /// it, who speaks could fill the memory.
        private static let longest = 1 << 27

        init() {}
        mutating func push(_ d: Data) {
            if start > 1 << 16, start > buffer.count / 2 {
                buffer.removeFirst(start)
                looked -= start
                start = 0
            }
            buffer.append(contentsOf: d)
        }

        /// The next whole value; nil until there is one.
        mutating func next() throws -> NvimValue? {
            let whole = try buffer.withUnsafeBufferPointer { b -> Bool in
                while missing > 0 {
                    guard looked < b.count else { return false }
                    let h = try Head(b, looked)
                    guard let h, h.end <= b.count else { return false }
                    looked = h.end
                    missing += h.holds - 1
                }
                return true
            }
            guard whole else {
                if buffer.count - start > Self.longest { throw Malformed() }
                return nil
            }
            let v = try buffer.withUnsafeBufferPointer { b in
                var at = start
                return try Self.read(b, &at, depth: 0)
            }
            start = looked
            missing = 1
            if start == buffer.count { buffer.removeAll(keepingCapacity: true); start = 0; looked = 0 }
            return v
        }

        /// A value without what is in it.
        private struct Head {
            var tag: UInt8
            /// Of a text its bytes, of others the bytes of the number.
            var body: Range<Int>
            var end: Int { body.upperBound }
            /// How many values come after it that belong to it.
            var holds = 0

            /// Nil when not even its length is there.
            init?(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) throws {
                tag = b[i]
                func length(_ bytes: Int) -> Int? {
                    guard i + bytes < b.count else { return nil }
                    return (1...bytes).reduce(0) { $0 << 8 | Int(b[i + $1]) }
                }
                body = i + 1..<i + 1
                switch tag {
                case 0x00...0x7F, 0xE0...0xFF, 0xC0, 0xC2, 0xC3: break
                case 0x80...0x8F: holds = Int(tag & 15) * 2
                case 0x90...0x9F: holds = Int(tag & 15)
                case 0xA0...0xBF: body = i + 1..<i + 1 + Int(tag & 31)
                case 0xCC, 0xD0: body = i + 1..<i + 2
                case 0xCD, 0xD1: body = i + 1..<i + 3
                case 0xCA, 0xCE, 0xD2: body = i + 1..<i + 5
                case 0xCB, 0xCF, 0xD3: body = i + 1..<i + 9
                // Its bytes include the type that comes before them.
                case 0xD4...0xD8: body = i + 1..<i + 2 + 1 << Int(tag - 0xD4)
                case 0xC4, 0xC5, 0xC6, 0xD9, 0xDA, 0xDB, 0xC7, 0xC8, 0xC9:
                    let wide = 1 << Int(tag >= 0xD9 ? tag - 0xD9 : (tag - 0xC4) % 3)
                    guard let n = length(wide) else { return nil }
                    body = i + 1 + wide..<i + 1 + wide + n + ((0xC7...0xC9).contains(tag) ? 1 : 0)
                case 0xDC, 0xDD, 0xDE, 0xDF:
                    let wide = tag & 1 == 0 ? 2 : 4
                    guard let n = length(wide) else { return nil }
                    body = i + 1 + wide..<i + 1 + wide
                    holds = tag >= 0xDE ? n * 2 : n
                default: throw Malformed()
                }
            }
        }

        private static func read(_ b: UnsafeBufferPointer<UInt8>, _ at: inout Int, depth: Int) throws -> NvimValue {
            guard depth < deepest, let h = try Head(b, at), h.end <= b.count else { throw Malformed() }
            at = h.end
            let bytes = UnsafeBufferPointer(rebasing: b[h.body])
            func unsigned() -> UInt64 { bytes.reduce(0) { $0 << 8 | UInt64($1) } }
            switch h.tag {
            case 0x00...0x7F: return .integer(Int(h.tag))
            case 0xE0...0xFF: return .integer(Int(Int8(bitPattern: h.tag)))
            case 0xC2: return .flag(false)
            case 0xC3: return .flag(true)
            case 0xCC...0xCF: return .integer(Int(clamping: unsigned()))
            case 0xD0: return .integer(Int(Int8(bitPattern: UInt8(unsigned()))))
            case 0xD1: return .integer(Int(Int16(bitPattern: UInt16(unsigned()))))
            case 0xD2: return .integer(Int(Int32(bitPattern: UInt32(unsigned()))))
            case 0xD3: return .integer(Int(Int64(bitPattern: unsigned())))
            case 0xCA: return .number(Double(Float(bitPattern: UInt32(unsigned()))))
            case 0xCB: return .number(Double(bitPattern: unsigned()))
            case 0xA0...0xBF, 0xD9...0xDB, 0xC4...0xC6: return .text(String(decoding: bytes, as: UTF8.self))
            case 0xD4...0xD8, 0xC7...0xC9:
                // Its number, packed as a value of its own.
                var from = 0
                let number = UnsafeBufferPointer(rebasing: bytes.dropFirst())
                guard !number.isEmpty, case .integer(let i) = try read(number, &from, depth: depth + 1) else { return .null }
                return .handle(i)
            case 0x90...0x9F, 0xDC, 0xDD:
                var l: [NvimValue] = []
                // No more than there can be: each takes a byte at least.
                l.reserveCapacity(min(h.holds, b.count - at))
                for _ in 0..<h.holds { l.append(try read(b, &at, depth: depth + 1)) }
                return .list(l)
            case 0x80...0x8F, 0xDE, 0xDF:
                var m: [String: NvimValue] = [:]
                for _ in 0..<h.holds / 2 {
                    let k = try read(b, &at, depth: depth + 1), v = try read(b, &at, depth: depth + 1)
                    m[k.text ?? k.integer.map(String.init) ?? ""] = v
                }
                return .map(m)
            default: return .null
            }
        }
    }
}
