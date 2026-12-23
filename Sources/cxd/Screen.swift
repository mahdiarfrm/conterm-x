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

    init(size: Cx.Size, history: Int = 10 << 20) {
        guard ghostty_terminal_new(nil, &term, size.cols, size.rows) == GHOSTTY_SUCCESS else {
            fatalError("cannot allocate a terminal")
        }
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

    func resize(_ s: Cx.Size) {
        ghostty_terminal_resize(term, s.cols, s.rows, UInt32(s.xpix / s.cols), UInt32(s.ypix / s.rows))
    }

    var title: String? { string(GHOSTTY_TERMINAL_DATA_TITLE) }
    var pwd: String? { string(GHOSTTY_TERMINAL_DATA_PWD) }

    private func string(_ key: GhosttyTerminalData) -> String? {
        var s = GhosttyString()
        guard ghostty_terminal_get(term, key, &s) == GHOSTTY_SUCCESS else { return nil }
        return Self.text(s)
    }

    private var onAlternate: Bool {
        var s = GHOSTTY_TERMINAL_SCREEN_PRIMARY
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &s)
        return s == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    /// The first `rows` of the active screen, or all, without the history:
    /// that can be megabytes.
    private func screenText(rows wanted: Int? = nil) -> String? {
        var cols: UInt16 = 0, rows: UInt16 = 0
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_COLS, &cols)
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_ROWS, &rows)
        let below = min(wanted ?? Int(rows), Int(rows))
        guard cols > 0, below > 0 else { return nil }
        func ref(_ x: UInt16, _ y: Int) -> GhosttyGridRef? {
            var p = GhosttyPoint(), r = GhosttyGridRef()
            p.tag = GHOSTTY_POINT_TAG_ACTIVE
            p.value.coordinate = GhosttyPointCoordinate(x: x, y: UInt32(y))
            r.size = MemoryLayout<GhosttyGridRef>.size
            return ghostty_terminal_grid_ref(term, p, &r) == GHOSTTY_SUCCESS ? r : nil
        }
        guard let from = ref(0, 0), let to = ref(cols - 1, below - 1) else { return nil }
        var s = GhosttySelection()
        s.size = MemoryLayout<GhosttySelection>.size
        s.start = from
        s.end = to
        return String(decoding: Self.format(term, GHOSTTY_FORMATTER_FORMAT_PLAIN, selection: s), as: UTF8.self)
    }

    /// The end of what is on the screen, at most so many lines.
    func visibleText(last: Int) -> String {
        var lines = (screenText() ?? "").components(separatedBy: "\n")
        while let l = lines.last, l.allSatisfy(\.isWhitespace) { lines.removeLast() }
        return lines.suffix(max(last, 0)).joined(separator: "\n")
    }

    /// The last line with text on the active screen, reading only that screen.
    /// `prompt` says that the cursor's row is a prompt, which is left out.
    func lastLine(prompt: Bool) -> String? {
        var y: UInt16 = 0
        ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y)
        return screenText(rows: prompt ? Int(y) : nil)?.split(whereSeparator: \.isNewline).lazy.reversed()
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }.map { String($0.prefix(120)) }
    }

    var plainText: String { String(decoding: Self.format(term, GHOSTTY_FORMATTER_FORMAT_PLAIN), as: UTF8.self) }

    /// The shell's history, coloured, and nothing of the terminal's state: for
    /// showing above a new shell. What a full-screen program drew is left out.
    func history() -> Data {
        guard onAlternate else { return Self.format(term, GHOSTTY_FORMATTER_FORMAT_VT, modes: false, state: false) }
        guard let clone = clone() else { return Data() }
        defer { ghostty_terminal_free(clone) }
        for seq in ["\u{1b}\\", "\u{1b}[?1049l"] {
            let b = Array(seq.utf8)
            ghostty_terminal_vt_write(clone, b, b.count)
        }
        return Self.format(clone, GHOSTTY_FORMATTER_FORMAT_VT, modes: false, state: false)
    }

    /// Bytes that turn a fresh terminal of the same size into this one.
    func replay() -> Data {
        var out = Data("\u{1b}[H\u{1b}[2J\u{1b}[3J".utf8)
        // The formatter writes only the active screen. With vim open that
        // would lose the shell's history behind it, so a clone leaves the
        // alternate screen and supplies the primary one first.
        if onAlternate, let clone = clone() {
            for seq in ["\u{1b}\\", "\u{1b}[?1049l"] {
                let b = Array(seq.utf8)
                ghostty_terminal_vt_write(clone, b, b.count)
            }
            // Modes belong to the live screen and follow with it.
            out.append(Self.format(clone, GHOSTTY_FORMATTER_FORMAT_VT, modes: false))
            ghostty_terminal_free(clone)
        }
        out.append(Self.format(term, GHOSTTY_FORMATTER_FORMAT_VT))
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
        var dec: GhosttySnapshotDecoder?
        guard ghostty_snapshot_decoder_new_buf(nil, &dec, p, n) == GHOSTTY_SUCCESS else { return nil }
        defer { ghostty_snapshot_decoder_free(dec) }
        var t: GhosttyTerminal?
        guard ghostty_snapshot_decoder_decode(dec, &t) == GHOSTTY_SUCCESS else { return nil }
        return t
    }

    private static func format(_ t: GhosttyTerminal?, _ emit: GhosttyFormatterFormat, modes: Bool = true,
                               state: Bool = true, selection: GhosttySelection? = nil) -> Data {
        var o = GhosttyFormatterTerminalOptions()
        o.size = MemoryLayout<GhosttyFormatterTerminalOptions>.size
        o.emit = emit
        o.trim = emit == GHOSTTY_FORMATTER_FORMAT_PLAIN
        o.unwrap = true  // soft wraps stay soft, so the copy still reflows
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
