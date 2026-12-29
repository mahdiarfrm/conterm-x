import CBlood
import CxCore
import Foundation

/// A headless copy of one pane's terminal, kept by the engine written in Blood.
///
/// It exists for two moments: a client attaching, which is sent this screen
/// as VT, and a program asking the terminal a question while no client is
/// there to answer. The rest of the time it only listens.
final class Screen {
    /// A handle of the library, 0 for none.
    private var term: UInt64
    /// Answers to terminal queries. The owner decides whether they are sent:
    /// with a client attached, that client's terminal answers instead.
    var onReply: ((Data) -> Void)?

    enum Mark { case prompt, input, output(command: String?), finished(exit: Int32?) }
    /// The shell reported a step of a command (OSC 133).
    var onMark: ((Mark) -> Void)?
    /// A desktop notification (OSC 9), which is how agent hooks report.
    var onNotify: ((String) -> Void)?
    private var listens = false

    init(size: Cx.Size, history: Int = 10 << 20) {
        term = cvt_new(UInt32(size.cols), UInt32(size.rows), UInt64(history))
        guard term != 0 else { fatalError("cannot allocate a terminal") }
    }

    /// The screen a snapshot was taken of, or nil if this version can't read it.
    init?(snapshot: UnsafeRawBufferPointer) {
        term = cvt_from_snapshot(snapshot.bindMemory(to: UInt8.self).baseAddress, snapshot.count, 10 << 20)
        if term == 0 { return nil }
    }

    /// Set apart from `init`: a throwaway screen has no use for them.
    func listen() { listens = true }

    /// What the last call made. The library keeps it until it is taken.
    private static func made(_ t: UInt64, _ n: Int64) -> Data {
        guard n > 0 else { return Data() }
        var d = Data(count: Int(n))
        d.withUnsafeMutableBytes { _ = cvt_take(t, $0.bindMemory(to: UInt8.self).baseAddress, Int(n)) }
        return d
    }
    private static func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

    /// Whether the last write ended inside an escape sequence, where nothing
    /// may be inserted.
    var midSequence: Bool { info.unfinished != 0 }

    deinit { cvt_free(term) }

    func write(_ data: UnsafeRawBufferPointer) {
        guard cvt_feed(term, data.bindMemory(to: UInt8.self).baseAddress, data.count) > 0 else { return }
        report()
    }

    private func report() {
        var kind: Int32 = 0, value: Int32 = 0
        while case let n = cvt_event(term, &kind, &value), n >= 0 {
            let d = Self.made(term, n)
            switch kind {
            case CVT_EVENT_REPLY: onReply?(d)
            case CVT_EVENT_PROMPT where listens: onMark?(.prompt)
            case CVT_EVENT_INPUT where listens: onMark?(.input)
            case CVT_EVENT_OUTPUT where listens: onMark?(.output(command: d.isEmpty ? nil : Self.text(d)))
            case CVT_EVENT_FINISHED where listens: onMark?(.finished(exit: value == Int32.min ? nil : value))
            case CVT_EVENT_NOTIFICATION where listens && !d.isEmpty: onNotify?(Self.text(d))
            default: break
            }
        }
    }

    func resize(_ s: Cx.Size) {
        Self.resize(term, s, mayMove: !midSequence)
        report()
    }

    /// A taller screen gets its first lines back from the history only with
    /// the cursor in the last row. An agent has a status line under its prompt,
    /// so its screen would keep an empty space below: the cursor goes down for
    /// the moment of the change. One cleared or never filled is left as it is.
    private static func resize(_ t: UInt64, _ s: Cx.Size, mayMove: Bool) {
        let px = (UInt32(s.xpix / s.cols), UInt32(s.ypix / s.rows))
        let was = info(t), rows = was.rows
        guard mayMove, was.pending_wrap == 0, UInt32(s.rows) > rows, was.alternate == 0 else {
            cvt_resize(t, UInt32(s.cols), UInt32(s.rows), px.0, px.1)
            return
        }
        // The width first: it changes how many rows the lines take.
        if UInt32(s.cols) != was.cols { cvt_resize(t, UInt32(s.cols), rows, px.0, px.1) }
        let from = info(t).cursor_y
        let end = text(made(t, cvt_rows(t, rows > 2 ? rows - 2 : 0, 2, true)))
        if !end.allSatisfy(\.isWhitespace), from < rows - 1 { write(t, "\u{1b}[\(rows - 1 - from)B") }
        let moved = info(t).cursor_y - from
        cvt_resize(t, UInt32(s.cols), UInt32(s.rows), px.0, px.1)
        if moved > 0 { write(t, "\u{1b}[\(moved)A") }
    }

    private var info: cvt_info { Self.info(term) }
    private static func info(_ t: UInt64) -> cvt_info {
        var i = cvt_info()
        cvt_get_info(t, &i)
        return i
    }
    private static func write(_ t: UInt64, _ s: String) {
        let b = Array(s.utf8)
        cvt_feed(t, b, b.count)
    }

    var title: String? { string(CVT_TITLE) }
    var pwd: String? { string(CVT_PWD) }
    private func string(_ which: UInt32) -> String? {
        let d = Self.made(term, cvt_string(term, which))
        return d.isEmpty ? nil : Self.text(d)
    }

    var onAlternate: Bool { info.alternate != 0 }

    /// The first `rows` of the active screen, or all, without the history:
    /// that can be megabytes.
    private func screenText(rows: Int? = nil, unwrap: Bool = true) -> String {
        Self.text(Self.made(term, cvt_rows(term, 0, UInt32(rows ?? Int(info.rows)), unwrap)))
    }
    private func styled(_ row: Int) -> Data { Self.made(term, cvt_row_styled(term, UInt32(row))) }

    /// The end of what is on the screen, at most so many lines.
    func visibleText(last: Int) -> String {
        var lines = screenText().components(separatedBy: "\n")
        while let l = lines.last, l.allSatisfy(\.isWhitespace) { lines.removeLast() }
        return lines.suffix(max(last, 0)).joined(separator: "\n")
    }

    /// The same with colours. Each line sets its own, so that any part of it
    /// can be shown.
    func coloredText(last: Int) -> String {
        let rows = screenText(unwrap: false).split(separator: "\n", omittingEmptySubsequences: false)
        guard last > 0, let end = rows.lastIndex(where: { !$0.allSatisfy(\.isWhitespace) }) else { return "" }
        return (max(0, end + 1 - last)...end).map { Self.text(styled($0)) }.joined(separator: "\n")
    }

    /// The last line with text on the active screen, reading only that screen.
    /// `prompt` says that the cursor's row is a prompt, which is left out.
    func lastLine(prompt: Bool) -> String? {
        screenText(rows: prompt ? Int(info.cursor_y) : nil).split(whereSeparator: \.isNewline).lazy.reversed()
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }.map { String($0.prefix(120)) }
    }

    /// The cursor's row up to the cursor.
    var beforeCursor: String {
        let i = info
        var x = 0
        let row = Self.text(Self.made(term, cvt_rows(term, i.cursor_y, 1, false))).prefix {
            x += TextCells.width(String($0))
            return x <= i.cursor_x
        }
        // Blanks at the end aren't part of a row, also not of one that is cut.
        return String(row.reversed().drop { $0 == " " }.reversed())
    }
    /// The line the cursor is in, with all the rows it takes.
    var cursorLine: String {
        screenText(rows: Int(info.cursor_y) + 1).components(separatedBy: "\n").last ?? ""
    }

    /// A picture of at most so many rows of the screen, for a terminal that is
    /// too low for all of it: down to the last line or the cursor.
    func picture(rows: Int) -> Data {
        let i = info, all = Int(i.rows), x = Int(i.cursor_x), y = Int(i.cursor_y), visible = i.cursor_visible != 0
        let lines = screenText(unwrap: false).split(separator: "\n", omittingEmptySubsequences: false)
        let last = max(lines.lastIndex { !$0.allSatisfy(\.isWhitespace) } ?? 0, visible ? y : 0)
        var top = min(max(0, last + 1 - rows), max(0, all - rows))
        if visible { top = min(top, y) }
        // In one go, so that nobody sees it half drawn.
        var out = Data("\u{1b}[?2026h\u{1b}[?25l\u{1b}[0m\u{1b}[H\u{1b}[J".utf8)
        for row in 0..<min(rows, all - top) {
            out.append(Data("\u{1b}[\(row + 1)H".utf8))
            out.append(styled(top + row))
            out.append(Data("\u{1b}[0m".utf8))
        }
        if visible { out.append(Data("\u{1b}[\(y - top + 1);\(x + 1)H\u{1b}[?25h".utf8)) }
        out.append(Data("\u{1b}[?2026l".utf8))
        return out
    }

    /// Without the history.
    var shown: String { screenText() }
    var plainText: String { Self.text(Self.made(term, cvt_text(term))) }

    /// The shell's history, coloured, and nothing of the terminal's state: for
    /// showing above a new shell. What a full-screen program drew is left out.
    func history() -> Data {
        guard onAlternate else { return Self.made(term, cvt_replay(term, 0)) }
        guard let clone = primary() else { return Data() }
        defer { cvt_free(clone) }
        return Self.made(clone, cvt_replay(clone, 0))
    }

    /// A copy that has left the alternate screen.
    private func primary() -> UInt64? {
        let c = cvt_clone(term)
        guard c != 0 else { return nil }
        for seq in ["\u{1b}\\", "\u{1b}[?1049l"] { Self.write(c, seq) }
        return c
    }

    /// Bytes that turn a fresh terminal into this one. Shared with a shorter
    /// one, a terminal has more rows than this screen: it is sent the screen as
    /// it would be with those, or the cursor would end up in another line.
    func replay(rows wanted: UInt16? = nil) -> Data {
        let i = info, all = CVT_STATE | CVT_MODES
        let size = Cx.Size(cols: UInt16(i.cols), rows: wanted ?? 0)
        let isTaller = UInt32(size.rows) > i.rows
        var out = Data("\u{1b}[H\u{1b}[2J\u{1b}[3J".utf8)
        // Only the active screen is written. With vim open that would lose the
        // shell's history behind it, so a clone supplies the primary one first.
        if onAlternate, let clone = primary() {
            if isTaller { Self.resize(clone, size, mayMove: true) }
            // Modes belong to the live screen and follow with it.
            out.append(Self.made(clone, cvt_replay(clone, UInt32(CVT_STATE))))
            cvt_free(clone)
        }
        if isTaller, !onAlternate, !midSequence, case let clone = cvt_clone(term), clone != 0 {
            Self.resize(clone, size, mayMove: true)
            out.append(Self.made(clone, cvt_replay(clone, UInt32(all))))
            cvt_free(clone)
        } else {
            out.append(Self.made(term, cvt_replay(term, UInt32(all))))
        }
        if let pwd { out.append(Data("\u{1b}]7;\(pwd)\u{1b}\\".utf8)) }
        if let title { out.append(Data("\u{1b}]2;\(title)\u{1b}\\".utf8)) }
        // A sequence cut in half at this moment finishes in the next output.
        out.append(Self.made(term, cvt_unfinished(term)))
        return out
    }

    /// Everything about it, for `init(snapshot:)`, only during the call.
    func withSnapshot<R>(_ body: (UnsafeRawBufferPointer) -> R) -> R? {
        let d = Self.made(term, cvt_snapshot(term))
        return d.isEmpty ? nil : d.withUnsafeBytes(body)
    }
}
