import SwiftUI

/// Text with the sequences that colour it, for showing a screen without a
/// terminal. Everything but colour and weight is dropped.
enum ScreenText {
    static func styled(_ text: String, theme: ThemeCatalog.Theme?) -> AttributedString {
        var out = AttributedString(), run = "", style = Style()
        func flush() {
            guard !run.isEmpty else { return }
            var part = AttributedString(run)
            let (front, back) = style.isInverse ? (style.back ?? theme?.background ?? .black, style.front ?? theme?.foreground ?? .white)
                : (style.front ?? theme?.foreground ?? .primary, style.back)
            part.foregroundColor = style.isFaint ? front.opacity(0.6) : front
            part.backgroundColor = back
            if style.isBold { part.inlinePresentationIntent = .stronglyEmphasized }
            out.append(part)
            run = ""
        }
        var rest = Substring(text).unicodeScalars
        while let c = rest.popFirst() {
            switch c {
            case "\u{1b}":
                switch rest.popFirst() {
                case "[":
                    var body = "", end: Unicode.Scalar?
                    while let c = rest.popFirst() {
                        if (0x40...0x7e).contains(c.value) { end = c; break }
                        body.unicodeScalars.append(c)
                    }
                    guard end == "m" else { continue }
                    flush()
                    style.apply(body, theme: theme)
                // A title or a link, up to its end.
                case "]", "P", "_", "^":
                    while let c = rest.popFirst(), c != "\u{7}" {
                        if c == "\u{1b}" { _ = rest.popFirst(); break }
                    }
                case "(", ")": _ = rest.popFirst()
                default: break
                }
            case "\n":
                run.append("\n")
            case _ where c.value < 0x20 || c.value == 0x7f: break
            default: run.unicodeScalars.append(c)
            }
        }
        flush()
        return out
    }

    struct Style {
        var front: Color?, back: Color?
        var isBold = false, isFaint = false, isInverse = false

        mutating func apply(_ body: String, theme: ThemeCatalog.Theme?) {
            // `38:2::r:g:b` has an empty place for a colour space.
            let codes = body.split(separator: ";", omittingEmptySubsequences: false).flatMap { part -> [Int] in
                let sub = part.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
                return sub.count == 6 && sub[1] == 2 ? [sub[0] ?? 0, 2] + sub[3...].map { $0 ?? 0 } : sub.map { $0 ?? 0 }
            }
            var i = 0
            while i < codes.count {
                let c = codes[i]
                switch c {
                case 0: self = Style()
                case 1: isBold = true
                case 2: isFaint = true
                case 7: isInverse = true
                case 22: isBold = false; isFaint = false
                case 27: isInverse = false
                case 30...37: front = ScreenText.color(c - 30, theme)
                case 90...97: front = ScreenText.color(c - 82, theme)
                case 39: front = nil
                case 40...47: back = ScreenText.color(c - 40, theme)
                case 100...107: back = ScreenText.color(c - 92, theme)
                case 49: back = nil
                case 38, 48, 58:
                    var color: Color?
                    if i + 2 < codes.count, codes[i + 1] == 5 { color = ScreenText.color(codes[i + 2], theme); i += 2 }
                    else if i + 4 < codes.count, codes[i + 1] == 2 { color = ScreenText.rgb(codes[i + 2], codes[i + 3], codes[i + 4]); i += 4 }
                    else { return }
                    if c == 38 { front = color } else if c == 48 { back = color }
                default: break
                }
                i += 1
            }
        }
    }

    static func color(_ i: Int, _ theme: ThemeCatalog.Theme?) -> Color? {
        switch i {
        case 0..<16: theme?.palette[i] ?? basic[i]
        case 16..<232:
            { (n: Int) in
                func level(_ v: Int) -> Int { v == 0 ? 0 : 55 + v * 40 }
                return rgb(level(n / 36), level(n / 6 % 6), level(n % 6))
            }(i - 16)
        case 232..<256: rgb(8 + (i - 232) * 10, 8 + (i - 232) * 10, 8 + (i - 232) * 10)
        default: nil
        }
    }
    static func rgb(_ r: Int, _ g: Int, _ b: Int) -> Color {
        Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
    private static let basic: [Color] = [
        rgb(29, 31, 33), rgb(204, 102, 102), rgb(181, 189, 104), rgb(240, 198, 116),
        rgb(129, 162, 190), rgb(178, 148, 187), rgb(138, 190, 183), rgb(197, 200, 198),
        rgb(102, 102, 102), rgb(213, 78, 83), rgb(185, 202, 74), rgb(231, 197, 71),
        rgb(122, 166, 218), rgb(195, 151, 216), rgb(112, 192, 177), rgb(234, 234, 234),
    ]
}
