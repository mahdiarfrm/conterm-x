import Foundation

/// A QR code of a short text (ISO/IEC 18004): bytes, error correction level M,
/// versions 1 to 10. Made here because Linux has no library for it that `cx`
/// could count on.
public struct QRCode: Sendable {
    public let size: Int
    private var dark: [Bool]
    /// Finder, timing, alignment and format modules, which no data goes into.
    private var fixed: [Bool]

    public subscript(x: Int, y: Int) -> Bool { x >= 0 && y >= 0 && x < size && y < size && dark[y * size + x] }

    private static let correction = [10, 16, 26, 18, 24, 16, 18, 22, 22, 26]
    private static let blocks = [1, 1, 1, 2, 2, 4, 4, 4, 5, 5]

    /// Nil when the text is too long, over 213 bytes.
    public init?(_ text: String) {
        let bytes = Array(text.utf8)
        guard let version = (1...10).first(where: { v in
            4 + (v < 10 ? 8 : 16) + bytes.count * 8 <= Self.dataBytes(v) * 8
        }) else { return nil }
        size = version * 4 + 17
        dark = Array(repeating: false, count: size * size)
        fixed = dark

        var bits: [Bool] = []
        func append(_ v: Int, _ n: Int) { for i in (0..<n).reversed() { bits.append(v >> i & 1 == 1) } }
        append(0b0100, 4)
        append(bytes.count, version < 10 ? 8 : 16)
        for b in bytes { append(Int(b), 8) }
        let room = Self.dataBytes(version) * 8
        append(0, min(4, room - bits.count))
        append(0, (8 - bits.count % 8) % 8)
        var pad = 0xEC
        while bits.count < room { append(pad, 8); pad ^= 0xEC ^ 0x11 }
        let data = stride(from: 0, to: bits.count, by: 8).map { i in bits[i..<i + 8].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) } }

        drawPatterns(version)
        place(Self.interleaved(data, version))
        let plain = dark
        var best = plain, least = Int.max
        for m in 0..<8 {
            dark = plain
            mask(m)
            drawFormat(m)
            let p = penalty
            if p < least { least = p; best = dark }
        }
        dark = best
    }

    // MARK: Data

    /// All bytes of a version, data and correction.
    private static func allBytes(_ v: Int) -> Int {
        var n = (16 * v + 128) * v + 64
        if v >= 2 {
            let a = v / 7 + 2
            n -= (25 * a - 10) * a - 55
            if v >= 7 { n -= 36 }
        }
        return n / 8
    }
    private static func dataBytes(_ v: Int) -> Int { allBytes(v) - correction[v - 1] * blocks[v - 1] }

    private static func times(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var z = 0
        for i in (0..<8).reversed() { z = z << 1 ^ (z >> 7) * 0x11D; z ^= Int(b >> UInt8(i) & 1) * Int(a) }
        return UInt8(z)
    }
    private static func remainder(_ data: ArraySlice<UInt8>, _ divisor: [UInt8]) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: divisor.count)
        for b in data {
            let f = b ^ r.removeFirst()
            r.append(0)
            for i in r.indices { r[i] ^= times(divisor[i], f) }
        }
        return r
    }
    private static func interleaved(_ data: [UInt8], _ v: Int) -> [UInt8] {
        let n = blocks[v - 1], ecc = correction[v - 1], all = allBytes(v)
        var divisor = [UInt8](repeating: 0, count: ecc - 1) + [1], root: UInt8 = 1
        for _ in 0..<ecc {
            for i in divisor.indices { divisor[i] = times(divisor[i], root) ^ (i + 1 < ecc ? divisor[i + 1] : 0) }
            root = times(root, 2)
        }
        // The first blocks are a byte shorter when it doesn't come out even.
        let short = n - all % n, length = all / n - ecc
        var parts: [ArraySlice<UInt8>] = [], at = 0
        for i in 0..<n { let l = length + (i < short ? 0 : 1); parts.append(data[at..<at + l]); at += l }
        let checks = parts.map { remainder($0, divisor) }
        var out: [UInt8] = []
        for i in 0...length { for p in parts where i < p.count { out.append(p[p.startIndex + i]) } }
        for i in 0..<ecc { for c in checks { out.append(c[i]) } }
        return out
    }

    // MARK: Modules

    private mutating func set(_ x: Int, _ y: Int, _ on: Bool) { dark[y * size + x] = on; fixed[y * size + x] = true }

    private mutating func drawPatterns(_ v: Int) {
        for i in 0..<size { set(6, i, i % 2 == 0); set(i, 6, i % 2 == 0) }
        for (cx, cy) in [(3, 3), (size - 4, 3), (3, size - 4)] {
            for dy in -4...4 { for dx in -4...4 {
                let d = max(abs(dx), abs(dy)), x = cx + dx, y = cy + dy
                if x >= 0, y >= 0, x < size, y < size { set(x, y, d != 2 && d != 4) }
            } }
        }
        let at = v == 1 ? [] : v < 7 ? [6, size - 7] : [6, (size - 1) / 2, size - 7]
        for (i, x) in at.enumerated() {
            for (j, y) in at.enumerated() where !(i == 0 && j == 0 || i == 0 && j == at.count - 1 || i == at.count - 1 && j == 0) {
                for dy in -2...2 { for dx in -2...2 { set(x + dx, y + dy, max(abs(dx), abs(dy)) != 1) } }
            }
        }
        // Keeps its place from the data; the real one depends on the mask.
        drawFormat(0)
        guard v >= 7 else { return }
        var r = v
        for _ in 0..<12 { r = r << 1 ^ (r >> 11) * 0x1F25 }
        let bits = v << 12 | r
        for i in 0..<18 {
            let on = bits >> i & 1 == 1, a = size - 11 + i % 3, b = i / 3
            set(a, b, on); set(b, a, on)
        }
    }

    private mutating func drawFormat(_ mask: Int) {
        // Level M is 0 in the two bits before the mask.
        var r = mask
        for _ in 0..<10 { r = r << 1 ^ (r >> 9) * 0x537 }
        let bits = (mask << 10 | r) ^ 0x5412
        func on(_ i: Int) -> Bool { bits >> i & 1 == 1 }
        for i in 0...5 { set(8, i, on(i)) }
        set(8, 7, on(6)); set(8, 8, on(7)); set(7, 8, on(8))
        for i in 9..<15 { set(14 - i, 8, on(i)) }
        for i in 0..<8 { set(size - 1 - i, 8, on(i)) }
        for i in 8..<15 { set(8, size - 15 + i, on(i)) }
        set(8, size - 8, true)
    }

    /// In columns of two from the right, up and down in turn.
    private mutating func place(_ bytes: [UInt8]) {
        var i = 0, right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for v in 0..<size {
                for x in [right, right - 1] {
                    let y = (right + 1) & 2 == 0 ? size - 1 - v : v
                    guard !fixed[y * size + x], i < bytes.count * 8 else { continue }
                    dark[y * size + x] = bytes[i / 8] >> UInt8(7 - i % 8) & 1 == 1
                    i += 1
                }
            }
            right -= 2
        }
    }

    private mutating func mask(_ m: Int) {
        for y in 0..<size { for x in 0..<size where !fixed[y * size + x] {
            let flip = switch m {
            case 0: (x + y) % 2 == 0
            case 1: y % 2 == 0
            case 2: x % 3 == 0
            case 3: (x + y) % 3 == 0
            case 4: (x / 3 + y / 2) % 2 == 0
            case 5: x * y % 2 + x * y % 3 == 0
            case 6: (x * y % 2 + x * y % 3) % 2 == 0
            default: ((x + y) % 2 + x * y % 3) % 2 == 0
            }
            if flip { dark[y * size + x].toggle() }
        } }
    }

    /// Lower is easier to read. Any mask is valid, so the rule about patterns
    /// that look like a finder is left out.
    private var penalty: Int {
        var p = 0
        for across in [true, false] {
            for a in 0..<size {
                var run = 0, last: Bool?
                for b in 0..<size {
                    let d = across ? self[b, a] : self[a, b]
                    run = d == last ? run + 1 : 1
                    last = d
                    if run == 5 { p += 3 } else if run > 5 { p += 1 }
                }
            }
        }
        for y in 0..<size - 1 { for x in 0..<size - 1 {
            let d = self[x, y]
            if d == self[x + 1, y], d == self[x, y + 1], d == self[x + 1, y + 1] { p += 3 }
        } }
        let share = dark.count { $0 } * 20 - dark.count * 10
        return p + (abs(share) + dark.count - 1) / dark.count * 10
    }

    // MARK: Text

    /// For a terminal: two rows to a line, black on white whatever its colours
    /// are, with the light margin a reader needs.
    public var terminal: String {
        stride(from: -3, to: size + 3, by: 2).map { y in
            "\u{1b}[38;5;16;48;5;231m" + (-3..<size + 3).map { x in
                switch (self[x, y], self[x, y + 1]) {
                case (true, true): "█"; case (true, false): "▀"; case (false, true): "▄"; case (false, false): " "
                }
            }.joined() + "\u{1b}[0m"
        }.joined(separator: "\n")
    }
}
