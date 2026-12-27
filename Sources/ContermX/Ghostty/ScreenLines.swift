import CxCore
import Foundation

/// What a terminal shows, as one text with a line for each row, the way a text
/// area is read: by line, by word and by character. Ranges count UTF-16.
struct ScreenLines: Equatable {
    struct Cell: Equatable { var row: Int, column: Int }

    private(set) var text = ""
    /// Of each row, with the end of the line where there is one.
    private(set) var ranges: [NSRange] = []

    /// `rows`: each by itself. `flowing`: the same with the wrapped ones joined,
    /// which tells where a line really ends, so that a word that goes over the
    /// edge stays one. If the two don't agree, since the screen changed between
    /// them, every row ends a line.
    init(rows: [String], flowing: String, cursor: Cell? = nil) {
        var rows = rows
        while let last = rows.last, last.isEmpty, rows.count - 1 > cursor?.row ?? -1 { rows.removeLast() }
        let wraps = Self.wraps(rows, flowing) ?? Array(repeating: false, count: rows.count)
        // The cursor may stand past the last letter, where the text has nothing.
        if let cursor, cursor.row >= 0 {
            while rows.count <= cursor.row { rows.append("") }
            let short = cursor.column - TextCells.width(rows[cursor.row])
            if short > 0 { rows[cursor.row] += String(repeating: " ", count: short) }
        }
        var at = 0
        for (i, row) in rows.enumerated() {
            let line = row + (i == rows.count - 1 || (i < wraps.count && wraps[i]) ? "" : "\n")
            ranges.append(NSRange(location: at, length: line.utf16.count))
            at += line.utf16.count
            text += line
        }
    }

    /// Whether each row goes on in the next. A space at the edge is only in the
    /// joined text.
    private static func wraps(_ rows: [String], _ flowing: String) -> [Bool]? {
        var rest = flowing[...], out: [Bool] = []
        for (i, row) in rows.enumerated() {
            guard rest.hasPrefix(row) else { return nil }
            rest = rest.dropFirst(row.count)
            let spaces = rest.prefix { $0 == " " }
            let after = rest.dropFirst(spaces.count)
            if after.first == "\n" { rest = after.dropFirst(); out.append(false) }
            else if after.isEmpty { rest = after; out.append(false) }
            // Those that begin the next row are its own.
            else if i + 1 < rows.count { rest = rest.dropFirst(max(0, spaces.count - rows[i + 1].prefix { $0 == " " }.count)); out.append(true) }
            else { return nil }
        }
        return out
    }

    var length: Int { ranges.last.map { $0.location + $0.length } ?? 0 }

    func string(in range: NSRange) -> String? {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0, range.location + range.length <= length else { return nil }
        return (text as NSString).substring(with: range)
    }

    /// The end of the text belongs to the last row.
    func line(at index: Int) -> Int {
        ranges.lastIndex { $0.location <= index } ?? 0
    }

    func range(ofLine n: Int) -> NSRange {
        ranges.indices.contains(n) ? ranges[n] : NSRange(location: NSNotFound, length: 0)
    }

    private func row(_ n: Int) -> String {
        var s = string(in: ranges[n]) ?? ""
        if s.last == "\n" { s.removeLast() }
        return s
    }

    /// Where the character at a cell begins; past the end of a row, its end.
    func index(at cell: Cell) -> Int {
        guard !ranges.isEmpty else { return 0 }
        guard cell.row < ranges.count else { return length }
        let n = max(0, cell.row)
        var column = 0, at = ranges[n].location
        for c in row(n) {
            let w = TextCells.width(c)
            if column + w > cell.column { break }
            column += w
            at += c.utf16.count
        }
        return at
    }

    func cell(at index: Int) -> Cell {
        guard !ranges.isEmpty else { return Cell(row: 0, column: 0) }
        let n = line(at: index)
        var column = 0, at = ranges[n].location
        for c in row(n) where at < index {
            column += TextCells.width(c)
            at += c.utf16.count
        }
        return Cell(row: n, column: column)
    }
}
