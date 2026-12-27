import AppKit
import CxCore
import GhosttyKit

/// Whether VoiceOver runs, kept so that a terminal can ask with every frame.
@MainActor
final class VoiceOver {
    static let shared = VoiceOver()
    private(set) var isOn = NSWorkspace.shared.isVoiceOverEnabled
    private var watch: NSKeyValueObservation?

    private init() {
        watch = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { _, _ in
            Task { @MainActor in VoiceOver.shared.isOn = NSWorkspace.shared.isVoiceOverEnabled }
        }
    }
}

extension Ghostty {
    /// Reads a terminal's screen for those who ask through accessibility.
    /// Nothing is read until somebody does.
    @MainActor
    final class ScreenReader {
        struct Screen {
            var lines = ScreenLines(rows: [], flowing: "")
            /// Without one while an older part of the terminal shows.
            var cursor: ScreenLines.Cell?
            var selection: NSRange?
            var selected = ""
            /// The top left cell, in the view.
            var first = CGRect.zero
        }

        private unowned let view: SurfaceView
        private var last: (at: CFTimeInterval, screen: Screen)?
        private var said: (text: String, cursor: ScreenLines.Cell?)?
        private var isWaiting = false
        init(_ view: SurfaceView) { self.view = view }

        /// One question of VoiceOver's is many calls, and they have to be about
        /// the same screen: a range from one is what the next is given.
        var screen: Screen {
            let now = CACurrentMediaTime()
            if let last, now - last.at < 0.2 { return last.screen }
            let s = read()
            last = (now, s)
            return s
        }

        private func read() -> Screen {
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

        /// What is selected, or where the cursor is.
        var range: NSRange {
            let s = screen
            if let r = s.selection { return r }
            return NSRange(location: s.cursor.map(s.lines.index) ?? s.lines.length, length: 0)
        }

        /// In the view; the whole width for more than a row.
        func rect(of range: NSRange) -> CGRect {
            let s = screen, lines = s.lines
            guard range.location != NSNotFound, range.location <= lines.length else { return .zero }
            let from = lines.cell(at: range.location), to = lines.cell(at: max(range.location, min(range.location + range.length, lines.length) - 1))
            let top = s.first.minY + CGFloat(from.row) * s.first.height, height = CGFloat(to.row - from.row + 1) * s.first.height
            if to.row > from.row { return CGRect(x: s.first.minX, y: top, width: view.bounds.width - 2 * s.first.minX, height: height) }
            let end = range.length == 0 ? from.column : lines.cell(at: range.location + range.length).row == from.row
                ? lines.cell(at: range.location + range.length).column : to.column + 1
            return CGRect(x: s.first.minX + CGFloat(from.column) * s.first.width, y: top,
                          width: max(1, CGFloat(end - from.column) * s.first.width), height: height)
        }

        func index(at p: CGPoint) -> Int {
            let s = screen
            guard s.first.width > 0 else { return 0 }
            return s.lines.index(at: .init(row: Int(((p.y - s.first.minY) / s.first.height).rounded(.down)),
                                           column: Int(max(0, p.x - s.first.minX) / s.first.width)))
        }

        /// A frame was drawn while VoiceOver runs. It is told at most four times
        /// a second, of the terminal it is on, and only of what is different: a
        /// frame can also be the cursor blinking.
        func screenChanged() {
            guard !isWaiting, view.window?.firstResponder === view else { return }
            isWaiting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.tell() }
        }

        private func tell() {
            isWaiting = false
            guard VoiceOver.shared.isOn, view.window?.firstResponder === view else { return }
            last = nil
            let s = screen, before = said
            said = (s.lines.text, s.cursor)
            if before?.text != s.lines.text { NSAccessibility.post(element: view, notification: .valueChanged) }
            if before?.cursor != s.cursor { NSAccessibility.post(element: view, notification: .selectedTextChanged) }
        }
    }
}

// MARK: - A terminal as a text area

extension Ghostty.SurfaceView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityRoleDescription() -> String? { "terminal" }

    /// The folder, and what the program there calls itself.
    override func accessibilityLabel() -> String? {
        guard let c = controller else { return "Terminal" }
        let folder = c.pwd.isEmpty ? nil : friendlyDirLabel(for: c.pwd).split(separator: "/").last.map(String.init)
        // Many shells put the folder there too.
        let title = folder.map { c.title.hasSuffix($0) } == true ? nil : c.title
        return ["Terminal", folder, title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func accessibilityValue() -> Any? { screenReader.screen.lines.text }
    override func accessibilityNumberOfCharacters() -> Int { screenReader.screen.lines.length }
    override func accessibilityVisibleCharacterRange() -> NSRange { NSRange(location: 0, length: screenReader.screen.lines.length) }

    override func accessibilitySelectedText() -> String? { screenReader.screen.selected }
    override func accessibilitySelectedTextRange() -> NSRange { screenReader.range }
    override func accessibilitySelectedTextRanges() -> [NSValue]? { [NSValue(range: screenReader.range)] }
    override func accessibilityInsertionPointLineNumber() -> Int {
        let s = screenReader.screen
        return s.cursor?.row ?? s.lines.line(at: s.lines.length)
    }

    override func accessibilityLine(for index: Int) -> Int { screenReader.screen.lines.line(at: index) }
    override func accessibilityRange(forLine line: Int) -> NSRange { screenReader.screen.lines.range(ofLine: line) }
    override func accessibilityString(for range: NSRange) -> String? { screenReader.screen.lines.string(in: range) }
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        accessibilityString(for: range).map { NSAttributedString(string: $0) }
    }
    override func accessibilityRange(for index: Int) -> NSRange {
        let s = screenReader.screen.lines.text as NSString
        return (0..<s.length).contains(index) ? s.rangeOfComposedCharacterSequence(at: index) : NSRange(location: NSNotFound, length: 0)
    }
    override func accessibilityRange(for point: NSPoint) -> NSRange {
        guard let window else { return NSRange(location: NSNotFound, length: 0) }
        return accessibilityRange(for: screenReader.index(at: convert(window.convertPoint(fromScreen: point), from: nil)))
    }
    override func accessibilityFrame(for range: NSRange) -> NSRect {
        window.map { $0.convertToScreen(convert(screenReader.rect(of: range), to: nil)) } ?? .zero
    }

    override func isAccessibilityFocused() -> Bool { window?.firstResponder === self }
    /// Not under a panel, where what is typed next would go to the shell. Beside
    /// the search field the terminal can be used, as with a click.
    override func setAccessibilityFocused(_ focused: Bool) {
        guard focused, let window else { return }
        let state = (NSApp.delegate as? AppDelegate)?.allWindows.first { $0.window === window }?.state
        guard state?.isCovered != true || state?.searchOpen == true else { return }
        window.makeFirstResponder(self)
    }
}
