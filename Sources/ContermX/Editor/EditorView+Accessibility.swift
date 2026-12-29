import AppKit
import CxNvim

/// What is read aloud of an editor: the window that has the cursor, or the
/// command line while something is typed there.
struct EditorReading {
    var lines = ScreenLines(rows: [], flowing: "")
    var cursor = ScreenLines.Cell(row: 0, column: 0)
    /// The top left cell, in the view.
    var first = CGRect.zero

    init(_ rows: [[NvimScreen.Cell]], row: Int, column: Int, first: CGRect) {
        let text = rows.map { r in
            var s = r.map(\.text).joined()
            while s.last == " " { s.removeLast() }
            return s
        }
        cursor = .init(row: row, column: column)
        lines = ScreenLines(rows: text, flowing: text.joined(separator: "\n"), cursor: cursor)
        self.first = first
    }
    var at: NSRange { NSRange(location: lines.index(at: cursor), length: 0) }

    /// The whole of the rows if there are several.
    func rect(of range: NSRange, width: CGFloat) -> CGRect {
        guard range.location != NSNotFound, range.location <= lines.length else { return .zero }
        let from = lines.cell(at: range.location), last = lines.cell(at: max(range.location, min(range.location + range.length, lines.length) - 1))
        let y = first.minY + CGFloat(from.row) * first.height, height = CGFloat(last.row - from.row + 1) * first.height
        if last.row > from.row { return CGRect(x: first.minX, y: y, width: width, height: height) }
        let end = lines.cell(at: range.location + range.length)
        let columns = range.length == 0 ? 0 : (end.row == from.row ? end.column : last.column + 1) - from.column
        return CGRect(x: first.minX + CGFloat(from.column) * first.width, y: y, width: max(1, CGFloat(columns) * first.width), height: height)
    }
    func index(at p: CGPoint) -> Int {
        guard first.width > 0 else { return 0 }
        return lines.index(at: .init(row: Int(((p.y - first.minY) / first.height).rounded(.down)), column: Int(max(0, p.x - first.minX) / first.width)))
    }
}

extension EditorView {
    var reading: EditorReading {
        let cell = painter.font.cellSize, screen = model.screen
        if let b = panels.bar, let c = barCursor {
            let at = b.content.at
            return .init(b.content.rows, row: at.row, column: at.column,
                         first: CGRect(origin: CGPoint(x: c.minX - CGFloat(at.column) * cell.width, y: c.minY - CGFloat(at.row) * cell.height), size: cell))
        }
        guard model.isShown, let g = screen.grids[screen.cursor.grid] else { return .init([], row: 0, column: 0, first: .zero) }
        let o = screen.origin(of: screen.cursor.grid)
        return .init(g.rows.map(\.cells), row: screen.cursor.row, column: screen.cursor.column,
                     first: CGRect(origin: CGPoint(x: Self.inset.left + CGFloat(o.column) * cell.width, y: top + CGFloat(o.row) * cell.height), size: cell))
    }

    /// VoiceOver is told at most four times a second, and only of what is
    /// different.
    func tellReaders() {
        guard VoiceOver.shared.isOn, !isTelling, hasFocus else { return }
        isTelling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            isTelling = false
            guard hasFocus else { return }
            // Neovim says what is selected only when it is asked.
            guard model.screen.mode.name.hasPrefix("visual"), panels.bar == nil else { selected = ""; return tell() }
            model.run("selected") { [weak self] r in
                guard let self else { return }
                selected = (try? r.get())?.text ?? ""
                tell()
            }
        }
    }
    private func tell() {
        let now = reading, before = told
        told = (now.lines.text, now.cursor, selected)
        if before?.text != now.lines.text { NSAccessibility.post(element: self, notification: .valueChanged) }
        if before?.cursor != now.cursor || before?.selected != selected { NSAccessibility.post(element: self, notification: .selectedTextChanged) }
    }
    /// Where the selection is in what is read; only the cursor if it goes out of
    /// sight, or has more between its lines than the text has.
    private var selectedPlace: NSRange {
        let r = reading, all = r.lines.text as NSString, n = (selected as NSString).length
        guard n > 0 else { return r.at }
        // The cursor is at one of its ends.
        for start in [r.at.location, r.at.location + 1 - n] where start >= 0 && start + n <= all.length {
            let range = NSRange(location: start, length: n)
            if all.substring(with: range) == selected { return range }
        }
        return r.at
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityRoleDescription() -> String? { "editor" }
    override func accessibilityLabel() -> String? {
        let title = model.screen.title
        return panels.bar != nil ? "Command line" : title.isEmpty ? "Neovim" : "Neovim, \(title)"
    }
    override func accessibilityValue() -> Any? { reading.lines.text }
    override func accessibilityNumberOfCharacters() -> Int { reading.lines.length }
    override func accessibilityVisibleCharacterRange() -> NSRange { NSRange(location: 0, length: reading.lines.length) }
    override func accessibilitySelectedText() -> String? { selected }
    override func accessibilitySelectedTextRange() -> NSRange { selectedPlace }
    override func accessibilitySelectedTextRanges() -> [NSValue]? { [NSValue(range: selectedPlace)] }
    override func accessibilityInsertionPointLineNumber() -> Int { reading.cursor.row }
    override func accessibilityLine(for index: Int) -> Int { reading.lines.line(at: index) }
    override func accessibilityRange(forLine line: Int) -> NSRange { reading.lines.range(ofLine: line) }
    override func accessibilityString(for range: NSRange) -> String? { reading.lines.string(in: range) }
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        accessibilityString(for: range).map { NSAttributedString(string: $0) }
    }
    override func accessibilityRange(for index: Int) -> NSRange {
        let s = reading.lines.text as NSString
        return (0..<s.length).contains(index) ? s.rangeOfComposedCharacterSequence(at: index) : NSRange(location: NSNotFound, length: 0)
    }
    override func accessibilityRange(for point: NSPoint) -> NSRange {
        guard let window else { return NSRange(location: NSNotFound, length: 0) }
        return accessibilityRange(for: reading.index(at: convert(window.convertPoint(fromScreen: point), from: nil)))
    }
    override func accessibilityFrame(for range: NSRange) -> NSRect {
        window.map { $0.convertToScreen(convert(reading.rect(of: range, width: bounds.width - Self.inset.left), to: nil)) } ?? .zero
    }
    override func isAccessibilityFocused() -> Bool { hasFocus }
    override func setAccessibilityFocused(_ focused: Bool) {
        guard focused, let window else { return }
        // Not under a panel, where what is typed next would go to Neovim.
        let state = (NSApp.delegate as? AppDelegate)?.allWindows.first { $0.window === window }?.state
        guard state?.isCovered != true else { return }
        window.makeFirstResponder(self)
    }
}
