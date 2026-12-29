import CoreGraphics

/// The lines, blocks and dots that programs build frames and bars from. A font
/// has them for its own height of a line; drawn here, they meet at the edges of
/// the cells whatever those are.
enum EditorBoxes {
    static func has(_ s: String) -> Bool {
        guard let c = s.unicodeScalars.first?.value, s.unicodeScalars.count == 1 else { return false }
        return has(c)
    }
    private static func has(_ c: UInt32) -> Bool {
        (0x2500...0x259F).contains(c) || (0x2800...0x28FF).contains(c) || (0xE0B0...0xE0BF).contains(c)
    }

    /// Left, right, up and down of each from U+2500: nothing, light, heavy or
    /// double.
    private static let arms = Array(("11002200001100221100220000110022110022000011002201010201010202021001200110022002011002100120022010102010102020200111021101210112"
        + "01220221021202221011201110211012102220212012202211012101120122011102210212022202111021101210221011202120122022201111211112112211"
        + "11211112112221211221211212122221221221221222222211002200001100223300003303010103030330011003300303100130033030101030303003110133"
        + "03333011103330333301110333033310113033303311113333330101100110100110000000000000100000100100000120000020020000021200001221000021").utf8)
        .map { Int($0) - 48 }

    /// In a cell with its lower left corner at `x` and 0, in the colour that is
    /// set. `line` is how thick a light line is.
    static func draw(_ s: String, _ g: CGContext, x: CGFloat, width w: CGFloat, height h: CGFloat, line t: CGFloat) {
        guard let c = s.unicodeScalars.first?.value else { return }
        g.saveGState()
        defer { g.restoreGState() }
        g.translateBy(x: x, y: 0)
        switch c {
        case 0x256D...0x2570: arc(c, g, w, h, t)
        case 0x2571...0x2573:
            g.setLineWidth(t)
            g.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
            if c != 0x2572 { g.move(to: .zero); g.addLine(to: .init(x: w, y: h)) }
            if c != 0x2571 { g.move(to: .init(x: 0, y: h)); g.addLine(to: .init(x: w, y: 0)) }
            g.strokePath()
        case 0x2504...0x250B, 0x254C...0x254F: dashes(c, g, w, h, t)
        case 0x2500...0x257F: lines(Array(arms[Int(c - 0x2500) * 4..<Int(c - 0x2500) * 4 + 4]), g, w, h, t)
        case 0x2580...0x259F: block(c, g, w, h)
        case 0x2800...0x28FF: braille(c - 0x2800, g, w, h)
        default: corner(c, g, w, h, t)
        }
    }

    private static func fill(_ g: CGContext, _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
        if x1 > x0, y1 > y0 { g.fill(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)) }
    }

    private static func lines(_ a: [Int], _ g: CGContext, _ w: CGFloat, _ h: CGFloat, _ t: CGFloat) {
        // Where a light line of the other direction begins and ends.
        let x = ((w - t) / 2).rounded(.down), y = ((h - t) / 2).rounded(.down)
        let gap = max(t, (t * 1.0).rounded())
        /// One arm, drawn as if it went right: `along` from the middle to the
        /// edge. `up` and `down` are the arms across it.
        func thick(_ n: Int) -> CGFloat { n == 2 ? t * 2 : t }
        let isAcrossDouble = (h: a[2] == 3 || a[3] == 3, v: a[0] == 3 || a[1] == 3)
        // Across.
        for (i, n) in [(0, a[0]), (1, a[1])] where n > 0 {
            let isRight = i == 1
            if n == 3 {
                for (offset, near, far) in [(gap + t, a[2], a[3]), (-(gap), a[3], a[2])] {
                    // Its upper line and its lower one, each up to the line it
                    // meets.
                    let y0 = offset > 0 ? y + gap : y - gap
                    var end: CGFloat = isRight ? x : x + t
                    if near == 3 { end = isRight ? x + gap : x + t - gap } else if far == 3 { end = isRight ? x - gap : x + t + gap }
                    else if near == 0, far == 0 { end = isRight ? x : x + t }
                    isRight ? fill(g, end, y0, w, y0 + t) : fill(g, 0, y0, end, y0 + t)
                }
            } else {
                let k = thick(n), y0 = y - ((k - t) / 2).rounded(.down)
                // A corner is closed: the line reaches to the far side of what
                // it meets. Between two double lines it stops at the nearer.
                let across = max(thick(a[2]) * (a[2] > 0 ? 1 : 0), thick(a[3]) * (a[3] > 0 ? 1 : 0), t)
                var end = isRight ? x - ((across - t) / 2).rounded(.down) : x + t + ((across - t) / 2).rounded(.up)
                if isAcrossDouble.h {
                    let passes = a[0] > 0 && a[1] > 0
                    let isT = a[2] > 0 && a[3] > 0
                    if isT && !passes { end = isRight ? x + gap : x + t - gap } else if !passes { end = isRight ? x - gap : x + t + gap }
                }
                isRight ? fill(g, end, y0, w, y0 + k) : fill(g, 0, y0, end, y0 + k)
            }
        }
        // Down and up.
        for (i, n) in [(2, a[2]), (3, a[3])] where n > 0 {
            let isUp = i == 2
            if n == 3 {
                for (offset, near, far) in [(gap, a[1], a[0]), (-gap, a[0], a[1])] {
                    let x0 = x + offset
                    var end: CGFloat = isUp ? y : y + t
                    if near == 3 { end = isUp ? y + gap : y + t - gap } else if far == 3 { end = isUp ? y - gap : y + t + gap }
                    isUp ? fill(g, x0, end, x0 + t, h) : fill(g, x0, 0, x0 + t, end)
                }
            } else {
                let k = thick(n), x0 = x - ((k - t) / 2).rounded(.down)
                let across = max(thick(a[0]) * (a[0] > 0 ? 1 : 0), thick(a[1]) * (a[1] > 0 ? 1 : 0), t)
                var end = isUp ? y - ((across - t) / 2).rounded(.down) : y + t + ((across - t) / 2).rounded(.up)
                if isAcrossDouble.v {
                    let passes = a[2] > 0 && a[3] > 0, isT = a[0] > 0 && a[1] > 0
                    if isT && !passes { end = isUp ? y + gap : y + t - gap } else if !passes { end = isUp ? y - gap : y + t + gap }
                }
                isUp ? fill(g, x0, end, x0 + k, h) : fill(g, x0, 0, x0 + k, end)
            }
        }
    }

    private static func dashes(_ c: UInt32, _ g: CGContext, _ w: CGFloat, _ h: CGFloat, _ t: CGFloat) {
        let n: CGFloat = c >= 0x254C ? 2 : c >= 0x2508 ? 4 : 3
        let isHeavy = c & 1 == 1, isUp = c >= 0x254C ? c >= 0x254E : (c - 0x2504) & 2 == 2, k = isHeavy ? t * 2 : t
        let whole = isUp ? h : w, step = whole / n, on = max(1, (step * 0.6).rounded())
        for i in 0..<Int(n) {
            let from = (CGFloat(i) * step + (step - on) / 2).rounded()
            if isUp { let x = ((w - k) / 2).rounded(.down); fill(g, x, from, x + k, from + on) } else { let y = ((h - k) / 2).rounded(.down); fill(g, from, y, from + on, y + k) }
        }
    }

    /// Round corners meet the straight lines of their neighbours.
    private static func arc(_ c: UInt32, _ g: CGContext, _ w: CGFloat, _ h: CGFloat, _ t: CGFloat) {
        let x = ((w - t) / 2).rounded(.down) + t / 2, y = ((h - t) / 2).rounded(.down) + t / 2
        let toRight = c == 0x256D || c == 0x2570, down = c == 0x256D || c == 0x256E
        let ex = toRight ? w : 0, ey = down ? 0 : h, r = min(abs(ex - x), abs(ey - y))
        g.setLineWidth(t)
        g.move(to: .init(x: x, y: ey))
        g.addArc(tangent1End: .init(x: x, y: y), tangent2End: .init(x: ex, y: y), radius: r)
        g.addLine(to: .init(x: ex, y: y))
        g.strokePath()
    }

    private static func block(_ c: UInt32, _ g: CGContext, _ w: CGFloat, _ h: CGFloat) {
        func part(_ n: UInt32, _ of: CGFloat) -> CGFloat { (of * CGFloat(n) / 8).rounded() }
        switch c {
        case 0x2580: fill(g, 0, h - part(4, h), w, h)
        case 0x2581...0x2588: fill(g, 0, 0, w, part(c - 0x2580, h))
        case 0x2589...0x258F: fill(g, 0, 0, part(0x2590 - c, w), h)
        case 0x2590: fill(g, part(4, w), 0, w, h)
        case 0x2591...0x2593:
            g.setAlpha(CGFloat(c - 0x2590) / 4)
            fill(g, 0, 0, w, h)
        case 0x2594: fill(g, 0, h - part(1, h), w, h)
        case 0x2595: fill(g, w - part(1, w), 0, w, h)
        default:
            // Quarters: upper left, upper right, lower left, lower right.
            let q = [0b0010, 0b0001, 0b1000, 0b1011, 0b1001, 0b1110, 0b1101, 0b0100, 0b0110, 0b0111][Int(c - 0x2596)]
            let x = part(4, w), y = part(4, h)
            if q & 8 != 0 { fill(g, 0, y, x, h) }
            if q & 4 != 0 { fill(g, x, y, w, h) }
            if q & 2 != 0 { fill(g, 0, 0, x, y) }
            if q & 1 != 0 { fill(g, x, 0, w, y) }
        }
    }

    private static func braille(_ bits: UInt32, _ g: CGContext, _ w: CGFloat, _ h: CGFloat) {
        let d = max(1, (min(w / 4, h / 8)).rounded())
        for (i, at) in [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)].enumerated() where bits & 1 << UInt32(i) != 0 {
            let x = (w * (CGFloat(at.0) * 2 + 1) / 4 - d / 2).rounded(), y = (h * (7 - CGFloat(at.1) * 2) / 8 - d / 2).rounded()
            fill(g, x, y, x + d, y + d)
        }
    }

    /// Ends of a part of a status line: arrows, rounds and slants, each filled
    /// or as a line.
    private static func corner(_ c: UInt32, _ g: CGContext, _ w: CGFloat, _ h: CGFloat, _ t: CGFloat) {
        g.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
        g.setLineWidth(t)
        let isLine = c & 1 == 1
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x * w, y: y * h) }
        switch c {
        case 0xE0B0, 0xE0B1: g.addLines(between: [p(0, 1), p(1, 0.5), p(0, 0)])
        case 0xE0B2, 0xE0B3: g.addLines(between: [p(1, 1), p(0, 0.5), p(1, 0)])
        case 0xE0B4...0xE0B7:
            // Half an ellipse as wide as the cell.
            let isLeft = c >= 0xE0B6, k: CGFloat = 0.5523
            func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { p(isLeft ? 1 - x : x, y) }
            g.move(to: q(0, 1))
            g.addCurve(to: q(1, 0.5), control1: q(k, 1), control2: q(1, 0.5 + k / 2))
            g.addCurve(to: q(0, 0), control1: q(1, 0.5 - k / 2), control2: q(k, 0))
        case 0xE0B8: g.addLines(between: [p(0, 1), p(1, 0), p(0, 0)])
        case 0xE0BA: g.addLines(between: [p(1, 1), p(0, 0), p(1, 0)])
        case 0xE0BC: g.addLines(between: [p(0, 0), p(1, 1), p(0, 1)])
        case 0xE0BE: g.addLines(between: [p(1, 0), p(0, 1), p(1, 1)])
        case 0xE0B9, 0xE0BF: g.addLines(between: [p(0, 1), p(1, 0)])
        default: g.addLines(between: [p(0, 0), p(1, 1)])
        }
        isLine ? g.strokePath() : g.fillPath()
    }
}
