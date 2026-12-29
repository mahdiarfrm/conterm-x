import AppKit
import CxCore
import CxNvim

/// Text that Neovim leaves to its viewer, in the cells that its windows have.
enum EditorText {
    typealias Cell = NvimScreen.Cell

    static func cells(_ s: some StringProtocol, _ style: Int = 0, from column: Int = 0) -> [Cell] {
        TextCells.cells(of: s, from: column).flatMap { c in
            [Cell(c.text, style)] + (c.width == 2 ? [Cell("", style)] : [])
        }
    }

    /// Line by line, without those at its beginning and end that are empty.
    static func lines(_ t: NvimText) -> [[Cell]] {
        var out: [[Cell]] = [[]]
        for p in t.pieces {
            // "\r\n" is one character, and the "\r" of a program is no text.
            let s = p.text.replacingOccurrences(of: "\r", with: "")
            for (i, part) in s.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if i > 0 { out.append([]) }
                out[out.count - 1] += cells(part, p.style, from: out[out.count - 1].count)
            }
        }
        func isEmpty(_ l: [Cell]) -> Bool { l.allSatisfy { $0.text == " " } }
        while let f = out.first, isEmpty(f) { out.removeFirst() }
        while let l = out.last, isEmpty(l) { out.removeLast() }
        return out
    }

    /// In rows of so many cells. A character of two is never cut in half.
    static func wrap(_ line: [Cell], _ columns: Int) -> [[Cell]] {
        guard columns > 1, line.count > columns else { return [line] }
        var out: [[Cell]] = [], rest = line[...]
        while !rest.isEmpty {
            var n = min(columns, rest.count)
            if n < rest.count, rest[rest.startIndex + n].text.isEmpty { n -= 1 }
            out.append(Array(rest.prefix(n)))
            rest = rest.dropFirst(n)
        }
        return out
    }

    /// The cell before which so many bytes of the text are.
    static func column(ofByte n: Int, in s: String) -> Int {
        guard n < s.utf8.count else { return cells(s).count }
        return cells(String(decoding: s.utf8.prefix(max(0, n)), as: UTF8.self)).count
    }
}

/// What the cursor is drawn as, over the text of a window or in the command line.
@MainActor
struct EditorCursor: Equatable {
    /// One or two, and what is in them.
    var cells: [NvimScreen.Cell], shape: NvimCursorShape, style: NvimStyle, hasFocus: Bool, scale: CGFloat, size: CGSize

    init(over cells: [NvimScreen.Cell], _ screen: NvimScreen, _ painter: EditorPainter, hasFocus: Bool) {
        shape = screen.shape
        style = screen.style(shape.style)
        if shape.style == 0 || style.background == nil && style.foreground == nil && !style.isReversed {
            // The colours of the text, reversed.
            let under = painter.look(painter.styles(cells[0].style))
            style = .init()
            style.foreground = under.ground ?? painter.background
            style.background = under.text
        }
        let cell = painter.font.cellSize
        size = CGSize(width: cell.width * CGFloat(cells.count), height: cell.height)
        self.cells = cells; self.hasFocus = hasFocus
        scale = painter.font.choice.scale
    }

    func draw(in l: CALayer, _ painter: EditorPainter) {
        let colors = painter.look(style), color = painter.color(colors.ground ?? painter.foreground), cell = painter.font.cellSize
        l.contents = nil; l.backgroundColor = nil; l.borderWidth = 0
        l.contentsScale = scale
        l.contentsGravity = .topLeft
        var size = size
        if !hasFocus {
            l.borderWidth = 1; l.borderColor = color
        } else {
            l.backgroundColor = color
            switch shape.shape {
            case .block:
                var plain = style
                plain.background = nil; plain.isReversed = false; plain.foreground = colors.text
                l.contents = painter.picture(cells, in: plain)
            case .beam: size.width = max(1, (cell.width * shape.part * scale).rounded() / scale)
            case .underline: size.height = max(1, (cell.height * shape.part * scale).rounded() / scale)
            }
        }
        l.bounds = CGRect(origin: .zero, size: size)
    }

    /// Nothing runs for one that doesn't blink.
    static func blink(_ l: CALayer, _ s: NvimCursorShape, _ on: Bool) {
        l.removeAnimation(forKey: "blink")
        guard on, s.blinks, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CAKeyframeAnimation(keyPath: "opacity"), whole = s.on + s.off
        a.values = [1, 0]
        a.keyTimes = [0, NSNumber(value: s.on / whole), 1]
        a.calculationMode = .discrete
        a.duration = whole
        a.beginTime = CACurrentMediaTime() + max(0, s.wait - s.on)
        a.repeatCount = .infinity
        l.add(a, forKey: "blink")
    }
}

/// Rows of cells in a view of their own, as the command line has them.
final class EditorCellsView: NSView {
    struct Content: Equatable {
        var rows: [[NvimScreen.Cell]] = []
        var cursor: EditorCursor?, at = (row: 0, column: 0)
        /// Another number for another font or other colours.
        var look = 0
        static func == (a: Self, b: Self) -> Bool { a.rows == b.rows && a.cursor == b.cursor && a.at == b.at && a.look == b.look }
    }
    private var shown = Content(), rows: [CALayer] = []
    private let cursor = CALayer()
    var text: [String] { shown.rows.map { $0.map(\.text).joined() } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ c: Content, _ painter: EditorPainter) {
        guard c != shown else { return }
        wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cell = painter.font.cellSize, isAnew = c.look != shown.look
        while rows.count > c.rows.count { rows.removeLast().removeFromSuperlayer() }
        for (i, r) in c.rows.enumerated() {
            if i == rows.count { let l = CALayer(); l.anchorPoint = .zero; l.contentsGravity = .topLeft; layer?.addSublayer(l); rows.append(l) }
            guard isAnew || !shown.rows.indices.contains(i) || shown.rows[i] != r else { continue }
            rows[i].contentsScale = painter.font.choice.scale
            rows[i].contents = painter.picture(r)
            rows[i].frame = CGRect(x: 0, y: CGFloat(i) * cell.height, width: CGFloat(r.count) * cell.width, height: cell.height)
        }
        cursor.isHidden = c.cursor == nil
        if let now = c.cursor {
            cursor.anchorPoint = .zero
            cursor.zPosition = 1
            if cursor.superlayer == nil { layer?.addSublayer(cursor) }
            now.draw(in: cursor, painter)
            let low = now.hasFocus && now.shape.shape == .underline ? cell.height - cursor.bounds.height : 0
            cursor.position = CGPoint(x: CGFloat(c.at.column) * cell.width, y: CGFloat(c.at.row) * cell.height + low)
            EditorCursor.blink(cursor, now.shape, now.hasFocus)
        }
        CATransaction.commit()
        shown = c
    }
}
