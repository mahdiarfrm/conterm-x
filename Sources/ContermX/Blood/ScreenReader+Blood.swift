import AppKit
import CBloodPane

extension Ghostty.ScreenReader {
    func read() -> Screen {
        guard let c = view.controller, let i = c.info, i.cols > 0, i.rows > 0, i.cell_width > 0, i.cell_height > 0 else { return Screen() }
        let top = i.history - min(i.offset, i.history), rows = Int(i.rows), columns = Int(i.cols)
        var s = Screen()
        s.first = CGRect(x: CGFloat(i.pad_x), y: CGFloat(i.pad_y), width: CGFloat(i.cell_width), height: CGFloat(i.cell_height))
        let at = ScreenLines.Cell(row: Int(i.cursor_y), column: Int(i.cursor_x))
        if i.offset == 0, (0..<rows).contains(at.row), (0...columns).contains(at.column) { s.cursor = at }
        s.lines = ScreenLines(rows: (0..<rows).map { c.text(from: top + UInt64($0), rows: 1, joins: false) },
                              flowing: c.text(from: top, rows: UInt64(rows), joins: true), cursor: s.cursor)
        s.selected = c.selectedText
        if !s.selected.isEmpty, let span = c.selectedCells {
            // It may begin above what shows, or end below it.
            func index(_ p: (row: Int64, column: Int)) -> Int {
                let row = p.row - Int64(top)
                if row < 0 { return 0 }
                if row >= rows { return s.lines.length }
                return s.lines.index(at: .init(row: Int(row), column: p.column))
            }
            let start = index(span.from), end = index((span.to.row, span.to.column + 1))
            s.selection = NSRange(location: start, length: max(0, end - start))
        }
        return s
    }
}
