/// How text is laid into a terminal's cells, for programs that draw their own
/// screen. Nothing put in it can hold an escape sequence.
public enum TextCells {
    /// The cells a character takes: 0, 1 or 2.
    public static func width(_ c: Character) -> Int {
        if let a = c.asciiValue { return a < 0x20 || a == 0x7F ? 0 : 1 }
        var w = 0
        for s in c.unicodeScalars {
            // Asks for the picture of a character that has a plain form too.
            if s.value == 0xFE0F, w > 0, c.unicodeScalars.first!.properties.isEmoji { return 2 }
            w = max(w, width(s))
        }
        return w
    }

    private static func width(_ s: Unicode.Scalar) -> Int {
        switch s.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format, .control, .lineSeparator, .paragraphSeparator: return 0
        default: break
        }
        if s.properties.isEmojiPresentation { return 2 }
        switch s.value {
        case 0x1100...0x115F, 0x2329...0x232A, 0x2E80...0x303E, 0x3041...0x4DFF, 0x4E00...0xA4CF, 0xA960...0xA97C, 0xAC00...0xD7A3,
             0xF900...0xFAFF, 0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF01...0xFF60, 0xFFE0...0xFFE6, 0x16FE0...0x18DFF, 0x1AFF0...0x1B2FF,
             0x1F200...0x1F265, 0x20000...0x3FFFD: return 2
        case 0x1160...0x11FF: return 0
        default: return 1
        }
    }

    public static func width(_ s: some StringProtocol) -> Int { cells(of: s).reduce(0) { $0 + $1.width } }

    /// The characters to draw, with their widths. Control characters become
    /// the pictures of themselves, and what turns the direction of text around
    /// is shown to be there.
    /// Stops once `limit` cells are filled.
    public static func cells(of s: some StringProtocol, from column: Int = 0, limit: Int = .max) -> [(text: String, width: Int)] {
        var out: [(text: String, width: Int)] = [], at = column
        func add(_ t: String, _ w: Int) { out.append((t, w)); at += w }
        for c in s {
            if at - column > limit { break }
            if let a = c.asciiValue, a >= 0x20, a < 0x7F { add(String(c), 1); continue }
            if c == "\t" { for _ in 0..<(8 - at % 8) { add(" ", 1) }; continue }
            if c.unicodeScalars.contains(where: isUnsafe) {
                for u in c.unicodeScalars { add(picture(u), 1) }
                continue
            }
            let w = width(c)
            guard w > 0 else { continue }
            // A pile of marks on one letter would cost more than it says.
            add(c.unicodeScalars.count > 16 ? String(String.UnicodeScalarView(c.unicodeScalars.prefix(16))) : String(c), w)
        }
        return out
    }

    private static func isUnsafe(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0..<0x20, 0x7F..<0xA0, 0x2028...0x202E, 0x2066...0x2069: true
        default: false
        }
    }
    private static func picture(_ s: Unicode.Scalar) -> String {
        switch s.value {
        case 0..<0x20: String(UnicodeScalar(0x2400 + s.value)!)
        case 0x7F: "\u{2421}"
        case _ where isUnsafe(s): "\u{FFFD}"
        default: String(s)
        }
    }
}

public struct CellStyle: Equatable, Sendable {
    /// One of the terminal's sixteen colours; nil is its own.
    public var fg: UInt8?, bg: UInt8?
    public var bold = false, dim = false, italic = false, underline = false, reverse = false
    public init() {}

    /// `red`, `bright-red`; nil for a word that is no colour, and an inner nil
    /// for `default`.
    public static func color(_ name: String) -> UInt8?? {
        if name == "default" { return .some(nil) }
        let bright = name.hasPrefix("bright-")
        guard let i = names.firstIndex(of: bright ? String(name.dropFirst(7)) : name) else { return nil }
        return .some(UInt8(i + (bright ? 8 : 0)))
    }
    public static let names = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]

    var sequence: String {
        var p = ["0"]
        if bold { p.append("1") }
        if dim { p.append("2") }
        if italic { p.append("3") }
        if underline { p.append("4") }
        if reverse { p.append("7") }
        if let fg { p.append(String(Int(fg) + (fg < 8 ? 30 : 82))) }
        if let bg { p.append(String(Int(bg) + (bg < 8 ? 40 : 92))) }
        return "\u{1b}[" + p.joined(separator: ";") + "m"
    }
}

/// A screen being drawn, and what has to be written to get there from the one
/// before.
public struct Canvas: Sendable {
    struct Cell: Equatable, Sendable {
        /// Empty behind a wide character.
        var text = " ", width = 1
        var style = CellStyle()
    }
    public let cols: Int, rows: Int
    private(set) var cells: [Cell]

    public init(cols: Int, rows: Int) {
        self.cols = max(0, cols); self.rows = max(0, rows)
        cells = Array(repeating: Cell(), count: self.cols * self.rows)
    }

    /// Draws into `limit` cells and gives back how many it took. What doesn't
    /// fit is cut; half a wide character is never left.
    @discardableResult
    public mutating func put(_ s: some StringProtocol, x: Int, y: Int, limit: Int, from start: Int = 0, style: CellStyle) -> Int {
        guard y >= 0, y < rows, x >= 0 else { return 0 }
        let end = min(cols, x + max(0, limit))
        var at = x
        for (t, w) in TextCells.cells(of: s, from: start, limit: max(0, end - x)) {
            guard at + w <= end else { break }
            set(at, y, Cell(text: t, width: w, style: style))
            at += w
        }
        return at - x
    }

    private mutating func set(_ x: Int, _ y: Int, _ c: Cell) {
        let i = y * cols + x
        for k in i..<(i + c.width) {
            // The other half of what was there goes too.
            if cells[k].text.isEmpty, k > y * cols, k == i { cells[k - 1] = Cell(style: cells[k - 1].style) }
            if cells[k].width == 2, k + 1 < (y + 1) * cols { cells[k + 1] = Cell(style: cells[k + 1].style) }
        }
        cells[i] = c
        if c.width == 2 { cells[i + 1] = Cell(text: "", width: 0, style: c.style) }
    }

    /// The screen as text, for tests.
    public var lines: [String] {
        (0..<rows).map { y in cells[(y * cols)..<((y + 1) * cols)].map(\.text).joined() }
    }

    /// What turns `old` into this. Without one the screen is cleared first.
    public func changes(from old: Canvas?) -> String {
        let same = old.map { $0.cols == cols && $0.rows == rows } ?? false
        let before = same ? old!.cells : Array(repeating: Cell(), count: cells.count)
        var out = same ? "" : "\u{1b}[0m\u{1b}[2J"
        // Unknown until something is written.
        var pen: CellStyle?, cursor = -1
        for i in cells.indices where cells[i] != before[i] && !cells[i].text.isEmpty {
            let c = cells[i]
            if cursor != i { out += "\u{1b}[\(i / cols + 1);\(i % cols + 1)H" }
            if pen != c.style { out += c.style.sequence; pen = c.style }
            out += c.text
            // Terminals disagree on how wide some characters are, so after
            // one of those the place is said again.
            cursor = c.text.utf8.count == 1 && i % cols + 1 < cols ? i + 1 : -1
        }
        guard !out.isEmpty else { return "" }
        return "\u{1b}[?2026h" + out + "\u{1b}[0m\u{1b}[?2026l"
    }
}
