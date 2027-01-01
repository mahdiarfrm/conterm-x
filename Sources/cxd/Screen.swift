import CxCore
import Foundation
import GhosttyVT

/// A headless copy of one pane's terminal, kept by Ghostty's own parser.
///
/// It exists for two moments: a client attaching, which is sent this screen
/// as VT, and a program asking the terminal a question while no client is
/// there to answer. The rest of the time it only listens.
final class Screen {
    private var term: GhosttyTerminal?
    /// Answers to terminal queries. The owner decides whether they are sent:
    /// with a client attached, that client's terminal answers instead.
    var onReply: ((Data) -> Void)?

    enum Mark { case prompt, input, output(command: String?), finished(exit: Int32?) }
    /// The shell reported a step of a command (OSC 133).
    var onMark: ((Mark) -> Void)?
    /// A desktop notification (OSC 9), which is how agent hooks report.
    var onNotify: ((String) -> Void)?

    convenience init(size: Cx.Size, history: Int = 10 << 20) {
        var t: GhosttyTerminal?
        guard ghostty_terminal_new(nil, &t, size.cols, size.rows) == GHOSTTY_SUCCESS else {
            fatalError("cannot allocate a terminal")
        }
        self.init(t, history: history)
    }

    /// The screen a snapshot was taken of, or nil if this version can't read it.
    convenience init?(snapshot: UnsafeRawBufferPointer) {
        guard let t = Self.decode(snapshot) else { return nil }
        self.init(t, history: 10 << 20)
    }

    private init(_ t: GhosttyTerminal?, history: Int) {
        term = t
        // A snapshot has none of these.
        var scrollback = history
        var continuation = 1 << 20
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &scrollback)
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_CONTINUATION_MAX_BYTES, &continuation)
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(self).toOpaque())
        let reply: GhosttyTerminalWritePtyFn = { _, ud, data, len in
            guard let ud, let data else { return }
            Unmanaged<Screen>.fromOpaque(ud).takeUnretainedValue().onReply?(Data(bytes: data, count: len))
        }
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(reply, to: UnsafeRawPointer.self))
        // fish and others block at startup until DA1 is answered.
        let attrs: GhosttyTerminalDeviceAttributesFn = { _, _, out in
            guard let out else { return false }
            out.pointee = GhosttyDeviceAttributes()
            out.pointee.primary.conformance_level = 62
            out.pointee.primary.features.0 = 22
            out.pointee.primary.num_features = 1
            out.pointee.secondary.device_type = 1
            out.pointee.secondary.firmware_version = 10
            return true
        }
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES, unsafeBitCast(attrs, to: UnsafeRawPointer.self))
    }

    /// Set apart from `init`: a throwaway screen has no use for them.
    func listen() {
        let mark: GhosttyTerminalSemanticPromptFn = { _, ud, e in
            guard let ud, let e = e?.pointee else { return }
            let me = Unmanaged<Screen>.fromOpaque(ud).takeUnretainedValue()
            switch e.kind {
            case GHOSTTY_SEMANTIC_PROMPT_PROMPT_START:
                if e.prompt_kind == GHOSTTY_SEMANTIC_PROMPT_PROMPT_PRIMARY { me.onMark?(.prompt) }
            case GHOSTTY_SEMANTIC_PROMPT_INPUT_START: me.onMark?(.input)
            case GHOSTTY_SEMANTIC_PROMPT_OUTPUT_START: me.onMark?(.output(command: Screen.text(e.command)))
            case GHOSTTY_SEMANTIC_PROMPT_COMMAND_END: me.onMark?(.finished(exit: e.has_exit_code ? e.exit_code : nil))
            default: break
            }
        }
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, unsafeBitCast(mark, to: UnsafeRawPointer.self))
        let notify: GhosttyTerminalDesktopNotificationFn = { _, ud, n in
            guard let ud, let n = n?.pointee, let body = Screen.text(n.body) else { return }
            Unmanaged<Screen>.fromOpaque(ud).takeUnretainedValue().onNotify?(body)
        }
        ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, unsafeBitCast(notify, to: UnsafeRawPointer.self))
    }

    private static func text(_ s: GhosttyString) -> String? {
        guard let p = s.ptr, s.len > 0 else { return nil }
        return String(decoding: UnsafeBufferPointer(start: p, count: s.len), as: UTF8.self)
    }

    /// Whether the last write ended inside an escape sequence, where nothing
    /// may be inserted.
    var midSequence: Bool {
        var p: UnsafeMutablePointer<UInt8>?
        var n = 0
        guard ghostty_terminal_continuation_alloc(term, nil, &p, &n) == GHOSTTY_SUCCESS, let p else { return false }
        ghostty_free(nil, p, n)
        return n > 0
    }

    deinit { ghostty_terminal_free(term) }

    func write(_ data: UnsafeRawBufferPointer) {
        ghostty_terminal_vt_write(term, data.bindMemory(to: UInt8.self).baseAddress, data.count)
    }

    func resize(_ s: Cx.Size) { Self.resize(term, s, mayMove: !midSequence) }

    /// A taller screen gets its first lines back from the history only with
    /// the cursor in the last row. An agent has a status line under its prompt,
    /// so its screen would keep an empty space below: the cursor goes down for
    /// the moment of the change. One cleared or never filled is left as it is.
    private static func resize(_ t: GhosttyTerminal?, _ s: Cx.Size, mayMove: Bool) {
        let px = (UInt32(s.xpix / s.cols), UInt32(s.ypix / s.rows))
        func cursor() -> Int { Int(number(t, GHOSTTY_TERMINAL_DATA_CURSOR_Y)) }
        let rows = number(t, GHOSTTY_TERMINAL_DATA_ROWS)
        var wraps = false
        ghostty_terminal_get(t, GHOSTTY_TERMINAL_DATA_CURSOR_PENDING_WRAP, &wraps)
        guard mayMove, !wraps, s.rows > rows, !onAlternate(t) else {
            ghostty_terminal_resize(t, s.cols, s.rows, px.0, px.1)
            return
        }
        // The width first: it changes how many rows the lines take.
        if s.cols != number(t, GHOSTTY_TERMINAL_DATA_COLS) { ghostty_terminal_resize(t, s.cols, rows, px.0, px.1) }
        let from = cursor()
        let end = screenText(t, from: max(0, Int(rows) - 2), rows: 2) ?? ""
        if !end.allSatisfy(\.isWhitespace), from < Int(rows) - 1 { write(t, "\u{1b}[\(Int(rows) - 1 - from)B") }
        let moved = cursor() - from
        ghostty_terminal_resize(t, s.cols, s.rows, px.0, px.1)
        if moved > 0 { write(t, "\u{1b}[\(moved)A") }
    }

    private static func number(_ t: GhosttyTerminal?, _ key: GhosttyTerminalData) -> UInt16 {
        var n: UInt16 = 0
        ghostty_terminal_get(t, key, &n)
        return n
    }
    private static func write(_ t: GhosttyTerminal?, _ s: String) {
        let b = Array(s.utf8)
        ghostty_terminal_vt_write(t, b, b.count)
    }

    var title: String? { string(GHOSTTY_TERMINAL_DATA_TITLE) }
    var pwd: String? { string(GHOSTTY_TERMINAL_DATA_PWD) }

    private func string(_ key: GhosttyTerminalData) -> String? {
        var s = GhosttyString()
        guard ghostty_terminal_get(term, key, &s) == GHOSTTY_SUCCESS else { return nil }
        return Self.text(s)
    }

    var onAlternate: Bool { Self.onAlternate(term) }
    private static func onAlternate(_ t: GhosttyTerminal?) -> Bool {
        var s = GHOSTTY_TERMINAL_SCREEN_PRIMARY
        ghostty_terminal_get(t, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &s)
        return s == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    /// The first `rows` of the active screen, or all, without the history:
    /// that can be megabytes.
    private func screenText(rows: Int? = nil) -> String? { Self.screenText(term, from: 0, rows: rows) }
    private static func screenText(_ t: GhosttyTerminal?, from top: Int, rows: Int?) -> String? {
        part(t, from: top, rows: rows, as: GHOSTTY_FORMATTER_FORMAT_PLAIN).map { String(decoding: $0, as: UTF8.self) }
    }
    private static func part(_ term: GhosttyTerminal?, from top: Int, rows wanted: Int?, columns: UInt16? = nil, as emit: GhosttyFormatterFormat, unwrap: Bool? = nil) -> Data? {
        let cols = number(term, GHOSTTY_TERMINAL_DATA_COLS), rows = Int(number(term, GHOSTTY_TERMINAL_DATA_ROWS))
        let below = min(top + (wanted ?? rows), rows)
        guard cols > 0, below > top else { return nil }
        func ref(_ x: UInt16, _ y: Int) -> GhosttyGridRef? {
            var p = GhosttyPoint(), r = GhosttyGridRef()
            p.tag = GHOSTTY_POINT_TAG_ACTIVE
            p.value.coordinate = GhosttyPointCoordinate(x: x, y: UInt32(y))
            r.size = MemoryLayout<GhosttyGridRef>.size
            return ghostty_terminal_grid_ref(term, p, &r) == GHOSTTY_SUCCESS ? r : nil
        }
        guard let from = ref(0, top), let to = ref(min(columns ?? cols, cols) - 1, below - 1) else { return nil }
        var s = GhosttySelection()
        s.size = MemoryLayout<GhosttySelection>.size
        s.start = from
        s.end = to
        let plain = emit == GHOSTTY_FORMATTER_FORMAT_PLAIN
        return Self.format(term, emit, modes: plain, state: plain, unwrap: unwrap ?? plain, selection: s)
    }

    /// The end of what is on the screen, at most so many lines.
    func visibleText(last: Int) -> String {
        var lines = (screenText() ?? "").components(separatedBy: "\n")
        while let l = lines.last, l.allSatisfy(\.isWhitespace) { lines.removeLast() }
        return lines.suffix(max(last, 0)).joined(separator: "\n")
    }

    /// The same with colours. Each line sets its own, so that any part of it
    /// can be shown.
    func coloredText(last: Int) -> String {
        let rows = (Self.part(term, from: 0, rows: nil, as: GHOSTTY_FORMATTER_FORMAT_PLAIN, unwrap: false).map { String(decoding: $0, as: UTF8.self) } ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
        guard last > 0, let end = rows.lastIndex(where: { !$0.allSatisfy(\.isWhitespace) }) else { return "" }
        return (max(0, end + 1 - last)...end).map { row in
            Self.part(term, from: row, rows: 1, as: GHOSTTY_FORMATTER_FORMAT_VT).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }.joined(separator: "\n")
    }

    /// The last line with text on the active screen, reading only that screen.
    /// `prompt` says that the cursor's row is a prompt, which is left out.
    func lastLine(prompt: Bool) -> String? {
        var y: UInt16 = 0
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y)
        return screenText(rows: prompt ? Int(y) : nil)?.split(whereSeparator: \.isNewline).lazy.reversed()
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }.map { String($0.prefix(120)) }
    }

    /// The cursor's row up to the cursor.
    var beforeCursor: String {
        let x = Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_X), y = Int(Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_Y))
        guard x > 0 else { return "" }
        return Self.part(term, from: y, rows: 1, columns: x, as: GHOSTTY_FORMATTER_FORMAT_PLAIN).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// The line the cursor is in, with all the rows it takes.
    var cursorLine: String {
        let rows = Int(Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_Y)) + 1
        return screenText(rows: rows)?.components(separatedBy: "\n").last ?? ""
    }

    /// A picture of at most so many rows of the screen, for a terminal that is
    /// too low for all of it: down to the last line or the cursor.
    func picture(rows: Int) -> Data {
        let all = Int(Self.number(term, GHOSTTY_TERMINAL_DATA_ROWS)), x = Int(Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_X))
        let y = Int(Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_Y))
        var visible = true
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, &visible)
        let lines = (Self.part(term, from: 0, rows: nil, as: GHOSTTY_FORMATTER_FORMAT_PLAIN, unwrap: false).map { String(decoding: $0, as: UTF8.self) } ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
        let last = max(lines.lastIndex { !$0.allSatisfy(\.isWhitespace) } ?? 0, visible ? y : 0)
        var top = min(max(0, last + 1 - rows), max(0, all - rows))
        if visible { top = min(top, y) }
        // In one go, so that nobody sees it half drawn.
        var out = Data("\u{1b}[?2026h\u{1b}[?25l\u{1b}[0m\u{1b}[H\u{1b}[J".utf8)
        for row in 0..<min(rows, all - top) {
            out.append(Data("\u{1b}[\(row + 1)H".utf8))
            if let d = Self.part(term, from: top + row, rows: 1, as: GHOSTTY_FORMATTER_FORMAT_VT) { out.append(d) }
            out.append(Data("\u{1b}[0m".utf8))
        }
        if visible { out.append(Data("\u{1b}[\(y - top + 1);\(x + 1)H\u{1b}[?25h".utf8)) }
        out.append(Data("\u{1b}[?2026l".utf8))
        return out
    }

    /// Without the history.
    var shown: String { screenText() ?? "" }
    var plainText: String { String(decoding: Self.format(term, GHOSTTY_FORMATTER_FORMAT_PLAIN), as: UTF8.self) }

    // MARK: Prompts

    /// Which command each prompt is for.
    struct Prompts {
        /// By the row in which the command's output begins, right below its prompt.
        var above: [UInt32: UInt64] = [:]
        /// The one that will be typed at the last prompt, unless one runs now.
        var next: UInt64?
    }

    /// Says to a terminal that the cursor is where a prompt begins, and for which
    /// command. The letter is none of the protocol's: one that doesn't know it takes
    /// no notice. The protocol's own would leave it in the middle of a prompt, which it
    /// erases when its window is resized, and only the marks of a command's beginning
    /// and end, which are news to an app, would bring it out of that again.
    static func promptMark(_ command: UInt64?) -> Data { Data("\u{1b}]133;R\(command.map { ";aid=\($0)" } ?? "")\u{07}".utf8) }

    /// Puts a mark before each prompt in what was formatted. That has a line break
    /// for each row which doesn't go on in the next, and none elsewhere.
    private static func mark(_ text: Data, of t: GhosttyTerminal?, _ prompts: Prompts?) -> Data {
        guard let prompts else { return text }
        var rows = 0, line = 0, isInPrompt = false, found: [(line: Int, command: UInt64?)] = []
        ghostty_terminal_get(t, GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, &rows)
        for y in 0..<UInt32(clamping: rows) {
            var row = GhosttyRow(), kind = GHOSTTY_ROW_SEMANTIC_NONE, goesOn = false, isRest = false
            guard var r = ref(t, Point(x: 0, y: y)), ghostty_grid_ref_row(&r, &row) == GHOSTTY_SUCCESS else { return text }
            ghostty_row_get(row, GHOSTTY_ROW_DATA_SEMANTIC_PROMPT, &kind)
            ghostty_row_get(row, GHOSTTY_ROW_DATA_WRAP, &goesOn)
            ghostty_row_get(row, GHOSTTY_ROW_DATA_WRAP_CONTINUATION, &isRest)
            // A long line that was wrapped more often for a while is left with only the
            // kind of its rest. Below another prompt that could also be its second line,
            // unless a command's output ended that one.
            let begins = !isRest && (kind == GHOSTTY_ROW_SEMANTIC_PROMPT
                || kind == GHOSTTY_ROW_SEMANTIC_PROMPT_CONTINUATION && (!isInPrompt || prompts.above[y] != nil))
            if isInPrompt, begins || kind == GHOSTTY_ROW_SEMANTIC_NONE && !isRest {
                found[found.count - 1].command = prompts.above[y]
                isInPrompt = false
            }
            if begins {
                found.append((line, nil))
                isInPrompt = true
            }
            if !goesOn { line += 1 }
        }
        if let last = found.last, last.command == nil { found[found.count - 1].command = prompts.next }
        var out = Data(capacity: text.count + found.count * 24), at = text.startIndex, now = 0
        for p in found {
            let from = at
            while now < p.line, let end = text[at...].firstIndex(of: 0x0A) { (at, now) = (end + 1, now + 1) }
            out.append(text[from..<at])
            // The empty lines at the end aren't there.
            guard now == p.line else { break }
            out.append(promptMark(p.command))
        }
        out.append(text[at...])
        return out
    }

    // MARK: Places

    /// A cell by its column and its row, counted from the first of the history.
    struct Point: Codable, Equatable { var x: UInt16, y: UInt32 }

    /// A cell that is found again wherever it goes: into the history, or to
    /// another row when the width changes.
    final class Anchor {
        private let ref: GhosttyTrackedGridRef
        fileprivate init(_ r: GhosttyTrackedGridRef) { ref = r }
        deinit { ghostty_tracked_grid_ref_free(ref) }
        /// Nil once its row was dropped at the far end of the history. Of a history
        /// that was erased it is the first row there is.
        var point: Point? {
            var c = GhosttyPointCoordinate()
            return ghostty_tracked_grid_ref_point(ref, GHOSTTY_POINT_TAG_SCREEN, &c) == GHOSTTY_SUCCESS ? Point(x: c.x, y: c.y) : nil
        }
    }

    /// Nil on the alternate screen, which is gone with the program that uses it.
    func anchor(_ at: Point) -> Anchor? {
        var r: GhosttyTrackedGridRef?
        guard !onAlternate, ghostty_terminal_grid_ref_track(term, Self.screenPoint(at), &r) == GHOSTTY_SUCCESS, let r else { return nil }
        return Anchor(r)
    }
    private static func screenPoint(_ at: Point) -> GhosttyPoint {
        var p = GhosttyPoint()
        p.tag = GHOSTTY_POINT_TAG_SCREEN
        p.value.coordinate = GhosttyPointCoordinate(x: at.x, y: at.y)
        return p
    }

    var columns: UInt16 { Self.number(term, GHOSTTY_TERMINAL_DATA_COLS) }
    /// The first row that isn't history.
    var top: UInt32 {
        var n = 0
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_SCROLLBACK_ROWS, &n)
        return UInt32(clamping: n)
    }
    var cursor: Point {
        Point(x: Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_X), y: top + UInt32(Self.number(term, GHOSTTY_TERMINAL_DATA_CURSOR_Y)))
    }
    /// Where the next character goes, also when that is past the last column.
    var end: Point {
        var wraps = false, p = cursor
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_CURSOR_PENDING_WRAP, &wraps)
        if wraps { p.x += 1 }
        return p
    }

    /// What stands from one place up to another on the screen of the shell, also
    /// behind a full-screen program. Lines that were too long for a row are whole.
    /// `lines`: of its end, without the empty ones there.
    func text(from a: Point, to b: Point, lines: Int? = nil, colors: Bool = false) -> String {
        guard b.y > a.y || b.y == a.y && b.x > a.x, lines ?? 1 > 0 else { return "" }
        let behind = onAlternate ? cloneWithoutAlternate() : nil
        defer { if let behind { ghostty_terminal_free(behind) } }
        let t = behind ?? term, last = b.x > 0 ? Point(x: b.x - 1, y: b.y) : Point(x: columns - 1, y: b.y - 1)
        func text(_ from: Point, _ to: Point, _ format: GhosttyFormatterFormat) -> String {
            var s = GhosttySelection()
            s.size = MemoryLayout<GhosttySelection>.size
            guard let from = Self.ref(t, from), let to = Self.ref(t, to) else { return "" }
            s.start = from
            s.end = to
            return String(decoding: Self.format(t, format, modes: false, state: false, selection: s).filter { $0 != 0x0D }, as: UTF8.self)
        }
        var start = a
        if var left = lines {
            // Found here and not in the text: a line cut out of that would be without
            // the colours that began above it.
            var y = last.y
            while y > a.y, text(Point(x: 0, y: y), Point(x: columns - 1, y: y), GHOSTTY_FORMATTER_FORMAT_PLAIN).allSatisfy(\.isWhitespace) { y -= 1 }
            while y > a.y {
                if !Self.row(t, y, GHOSTTY_ROW_DATA_WRAP_CONTINUATION, false) { left -= 1 }
                if left == 0 { start = Point(x: 0, y: y); break }
                y -= 1
            }
        }
        return text(start, last, colors ? GHOSTTY_FORMATTER_FORMAT_VT : GHOSTTY_FORMATTER_FORMAT_PLAIN)
    }
    private static func ref(_ t: GhosttyTerminal?, _ at: Point) -> GhosttyGridRef? {
        var r = GhosttyGridRef()
        r.size = MemoryLayout<GhosttyGridRef>.size
        return ghostty_terminal_grid_ref(t, screenPoint(at), &r) == GHOSTTY_SUCCESS ? r : nil
    }

    private static func row<T>(_ t: GhosttyTerminal?, _ y: UInt32, _ key: GhosttyRowData, _ value: T) -> T {
        var row = GhosttyRow(), value = value
        guard var r = ref(t, Point(x: 0, y: y)), ghostty_grid_ref_row(&r, &row) == GHOSTTY_SUCCESS else { return value }
        withUnsafeMutablePointer(to: &value) { _ = ghostty_row_get(row, key, $0) }
        return value
    }

    /// What was typed at the prompt above the cursor, by the cells that the shell
    /// says hold it: for one that doesn't tell what it runs.
    func typedLine() -> String? {
        let end = cursor.y, first = end > top + 100 ? end - 100 : top
        var rows: [(from: Point, to: Point)] = []
        for y in (first..<max(end, first)).reversed() {
            let kind = Self.row(term, y, GHOSTTY_ROW_DATA_SEMANTIC_PROMPT, GHOSTTY_ROW_SEMANTIC_NONE)
            guard kind != GHOSTTY_ROW_SEMANTIC_NONE else { break }
            let typed = (0..<columns).filter { isTyped(Point(x: $0, y: y)) }
            if let a = typed.first, let b = typed.last { rows.append((Point(x: a, y: y), Point(x: b + 1, y: y))) }
            if kind == GHOSTTY_ROW_SEMANTIC_PROMPT { break }
        }
        var lines: [(from: Point, to: Point)] = []
        for r in rows.reversed() {
            if !lines.isEmpty, Self.row(term, r.from.y, GHOSTTY_ROW_DATA_WRAP_CONTINUATION, false) { lines[lines.count - 1].to = r.to } else { lines.append(r) }
        }
        let text = lines.map { self.text(from: $0.from, to: $0.to) }.joined(separator: "\n")
        return text.allSatisfy(\.isWhitespace) ? nil : text
    }
    private func isTyped(_ p: Point) -> Bool {
        var cell = GhosttyCell(), kind = GHOSTTY_CELL_SEMANTIC_OUTPUT, isText = false
        guard var r = Self.ref(term, p), ghostty_grid_ref_cell(&r, &cell) == GHOSTTY_SUCCESS else { return false }
        ghostty_cell_get(cell, GHOSTTY_CELL_DATA_SEMANTIC_CONTENT, &kind)
        ghostty_cell_get(cell, GHOSTTY_CELL_DATA_HAS_TEXT, &isText)
        return kind == GHOSTTY_CELL_SEMANTIC_INPUT && isText
    }

    /// Where the output before the cursor ends. After output without a line break
    /// zsh writes a `%` in reverse and then spaces until the row is full, before it
    /// says that the command is over.
    var endOfOutput: Point {
        let end = end
        guard end.x == 0, end.y > 0, Self.row(term, end.y - 1, GHOSTTY_ROW_DATA_WRAP, false) else { return end }
        for x in (0..<columns).reversed() {
            let p = Point(x: x, y: end.y - 1)
            var cell = GhosttyCell(), code: UInt32 = 0, style = GhosttyStyle()
            style.size = MemoryLayout<GhosttyStyle>.size
            guard var r = Self.ref(term, p), ghostty_grid_ref_cell(&r, &cell) == GHOSTTY_SUCCESS else { return end }
            ghostty_cell_get(cell, GHOSTTY_CELL_DATA_CODEPOINT, &code)
            if code == 0 || code == 0x20 { continue }
            let isMark = code == 0x25 || code == 0x23
            return isMark && ghostty_grid_ref_style(&r, &style) == GHOSTTY_SUCCESS && style.inverse && style.bold ? p : end
        }
        return end
    }

    /// The shell's history, coloured, and nothing of the terminal's state: for
    /// showing above a new shell. What a full-screen program drew is left out.
    func history() -> Data {
        guard onAlternate else { return Self.format(term, GHOSTTY_FORMATTER_FORMAT_VT, modes: false, state: false) }
        guard let clone = cloneWithoutAlternate() else { return Data() }
        defer { ghostty_terminal_free(clone) }
        return Self.format(clone, GHOSTTY_FORMATTER_FORMAT_VT, modes: false, state: false)
    }

    /// Bytes that turn a fresh terminal into this one. Shared with a shorter
    /// one, a terminal has more rows than this screen: it is sent the screen as
    /// it would be with those, or the cursor would end up in another line.
    /// `away`: the `ssh` that has the terminal, and the folder it was started in.
    /// Its command line was a title once, which is all that tells an app of it,
    /// and has long been replaced.
    func replay(rows wanted: UInt16? = nil, away: (dial: SSHDial, folder: String?)? = nil, prompts: Prompts? = nil) -> Data {
        let size = Cx.Size(cols: Self.number(term, GHOSTTY_TERMINAL_DATA_COLS), rows: wanted ?? 0)
        let isTaller = size.rows > Self.number(term, GHOSTTY_TERMINAL_DATA_ROWS)
        var out = Data("\u{1b}[H\u{1b}[2J\u{1b}[3J".utf8)
        let dialled = Data((away.map { "\u{1b}]2;\($0.dial.line)\u{1b}\\" } ?? "").utf8)
        // All of it in the order it was said in: the folder here, the `ssh`, and
        // the folder over there if that shell reports one.
        let isFolderHere = pwd.map { Pane.localPath($0) != nil } ?? true
        if !isFolderHere, let folder = away?.folder, !folder.unicodeScalars.contains(where: { $0.value < 32 }) {
            out.append(Data("\u{1b}]7;kitty-shell-cwd://\(ThisMachine.name)\(folder)\u{1b}\\".utf8))
        }
        if !isFolderHere { out.append(dialled) }
        // The formatter writes only the active screen. With vim open that
        // would lose the shell's history behind it, so a clone leaves the
        // alternate screen and supplies the primary one first.
        if onAlternate, let clone = cloneWithoutAlternate() {
            if isTaller { Self.resize(clone, size, mayMove: true) }
            // Modes belong to the live screen and follow with it.
            out.append(Self.mark(Self.format(clone, GHOSTTY_FORMATTER_FORMAT_VT, modes: false), of: clone, prompts))
            ghostty_terminal_free(clone)
        }
        if isTaller, !onAlternate, !midSequence, let clone = clone() {
            Self.resize(clone, size, mayMove: true)
            out.append(Self.mark(Self.format(clone, GHOSTTY_FORMATTER_FORMAT_VT), of: clone, prompts))
            ghostty_terminal_free(clone)
        } else {
            out.append(Self.mark(Self.format(term, GHOSTTY_FORMATTER_FORMAT_VT), of: term, onAlternate ? nil : prompts))
        }
        if isFolderHere { out.append(dialled) }
        if let title { out.append(Data("\u{1b}]2;\(title)\u{1b}\\".utf8)) }
        // A sequence cut in half at this moment finishes in the next output.
        var p: UnsafeMutablePointer<UInt8>?
        var n = 0
        if ghostty_terminal_continuation_alloc(term, nil, &p, &n) == GHOSTTY_SUCCESS, let p {
            out.append(p, count: n)
            ghostty_free(nil, p, n)
        }
        return out
    }

    private func clone() -> GhosttyTerminal? {
        var p: UnsafeMutablePointer<UInt8>?
        var n = 0
        guard ghostty_snapshot_encode_alloc(term, nil, &p, &n) == GHOSTTY_SUCCESS, let p else { return nil }
        defer { ghostty_free(nil, p, n) }
        return Self.decode(UnsafeRawBufferPointer(start: p, count: n))
    }

    /// As the screen will be once the full-screen program has left.
    private func cloneWithoutAlternate() -> GhosttyTerminal? {
        let t = clone()
        if t != nil { for seq in ["\u{1b}\\", "\u{1b}[?1049l"] { Self.write(t, seq) } }
        return t
    }

    /// Everything about it, for `init(snapshot:)`, only during the call.
    func withSnapshot<R>(_ body: (UnsafeRawBufferPointer) -> R) -> R? {
        var p: UnsafeMutablePointer<UInt8>?
        var n = 0
        guard ghostty_snapshot_encode_alloc(term, nil, &p, &n) == GHOSTTY_SUCCESS, let p else { return nil }
        defer { ghostty_free(nil, p, n) }
        return body(UnsafeRawBufferPointer(start: p, count: n))
    }

    private static func decode(_ snapshot: UnsafeRawBufferPointer) -> GhosttyTerminal? {
        var dec: GhosttySnapshotDecoder?
        let bytes = snapshot.bindMemory(to: UInt8.self)
        guard ghostty_snapshot_decoder_new_buf(nil, &dec, bytes.baseAddress, bytes.count) == GHOSTTY_SUCCESS else { return nil }
        defer { ghostty_snapshot_decoder_free(dec) }
        var t: GhosttyTerminal?
        guard ghostty_snapshot_decoder_decode(dec, &t) == GHOSTTY_SUCCESS else { return nil }
        return t
    }

    private static func format(_ t: GhosttyTerminal?, _ emit: GhosttyFormatterFormat, modes: Bool = true,
                               state: Bool = true, unwrap: Bool = true, selection: GhosttySelection? = nil) -> Data {
        var o = GhosttyFormatterTerminalOptions()
        o.size = MemoryLayout<GhosttyFormatterTerminalOptions>.size
        o.emit = emit
        o.trim = emit == GHOSTTY_FORMATTER_FORMAT_PLAIN
        o.unwrap = unwrap  // soft wraps stay soft, so the copy still reflows
        o.extra.size = MemoryLayout<GhosttyFormatterTerminalExtra>.size
        // Not the palette: it would pin the server's colours over the theme.
        o.extra.modes = modes
        o.extra.scrolling_region = modes
        o.extra.tabstops = modes
        o.extra.keyboard = modes
        o.extra.pwd = state
        o.extra.screen.size = MemoryLayout<GhosttyFormatterScreenExtra>.size
        o.extra.screen.cursor = state
        o.extra.screen.style = state
        o.extra.screen.hyperlink = state
        o.extra.screen.protection = state
        o.extra.screen.kitty_keyboard = state
        o.extra.screen.charsets = state
        var f: GhosttyFormatter?
        let made = withUnsafePointer(to: selection ?? GhosttySelection()) { p in
            o.selection = selection == nil ? nil : p
            return ghostty_formatter_terminal_new(nil, &f, t, o)
        }
        guard made == GHOSTTY_SUCCESS else { return Data() }
        defer { ghostty_formatter_free(f) }
        var p: UnsafeMutablePointer<UInt8>?
        var n = 0
        guard ghostty_formatter_format_alloc(f, nil, &p, &n) == GHOSTTY_SUCCESS, let p else { return Data() }
        defer { ghostty_free(nil, p, n) }
        return Data(bytes: p, count: n)
    }
}
