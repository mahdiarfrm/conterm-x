import AppKit
import GhosttyKit

extension Ghostty.ScreenReader {
    func read() -> Screen {
        guard let c = view.controller, let h = c.handle else { return Screen() }
        let size = ghostty_surface_size(h), columns = Int(size.columns), rows = Int(size.rows)
        guard columns > 0, rows > 0 else { return Screen() }
        func point(_ x: Int, _ y: Int) -> ghostty_point_s {
            .init(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(x), y: UInt32(y))
        }
        func take(_ fetch: (inout ghostty_text_s) -> Bool) -> (text: String, at: ghostty_text_s)? {
            var t = ghostty_text_s()
            guard fetch(&t) else { return nil }
            defer { ghostty_surface_free_text(h, &t) }
            return (t.text.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: Int(t.text_len)), as: UTF8.self) } ?? "", t)
        }
        func text(_ from: Int, _ to: Int) -> (text: String, at: ghostty_text_s)? {
            take { ghostty_surface_read_text(h, .init(top_left: point(0, from), bottom_right: point(columns - 1, to), rectangle: false), &$0) }
        }
        guard let all = text(0, rows - 1) else { return Screen() }

        var s = Screen()
        let scale = view.window?.backingScaleFactor ?? 1
        let cell = CGSize(width: CGFloat(size.cell_width_px) / scale, height: CGFloat(size.cell_height_px) / scale)
        guard cell.width > 0, cell.height > 0 else { return Screen() }
        var x = 0.0, y = 0.0, w = 0.0, height = 0.0
        ghostty_surface_ime_point(h, &x, &y, &w, &height)
        // The text's own place is a few points off its row. The cursor's is
        // the lower edge of its row, and so tells where the first one is.
        let at = ScreenLines.Cell(row: Int(((y - all.at.tl_px_y) / cell.height).rounded()), column: Int((x - all.at.tl_px_x) / cell.width))
        s.first = CGRect(x: all.at.tl_px_x, y: y - CGFloat(at.row + 1) * cell.height, width: cell.width, height: cell.height)
        if !c.isScrolledBack, (0..<rows).contains(at.row), (0...columns).contains(at.column) { s.cursor = at }
        s.lines = ScreenLines(rows: (0..<rows).map { text($0, $0)?.text ?? "" }, flowing: all.text, cursor: s.cursor)
        if ghostty_surface_has_selection(h), let (text, at) = take({ ghostty_surface_read_selection(h, &$0) }) {
            s.selected = text
            // It may begin above what shows.
            if at.tl_px_x >= 0, at.tl_px_y >= 0 {
                let from = Int(at.offset_start), to = from + Int(at.offset_len) + 1
                let start = s.lines.index(at: .init(row: from / columns, column: from % columns))
                let end = s.lines.index(at: .init(row: (to - 1) / columns, column: (to - 1) % columns + 1))
                s.selection = NSRange(location: start, length: max(0, end - start))
            }
        }
        return s
    }
}
