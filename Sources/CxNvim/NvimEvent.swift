import Foundation

/// How a piece of text looks. Colours are 0xRRGGBB; nil is the default one.
public struct NvimStyle: Sendable, Equatable, Hashable {
    public enum Line: Sendable { case single, double, curl, dots, dashes }
    public var foreground: Int?, background: Int?, special: Int?
    public var isBold = false, isItalic = false, isReversed = false, isStruck = false, isDim = false, isConcealed = false
    public var line: Line?
    /// How much of what is behind it shows through, from 0 to 100.
    public var blend = 0
    /// Where it leads when clicked.
    public var url: String?
    public init() {}

    public init(_ v: NvimValue) {
        func on(_ k: String) -> Bool { v[k]?.flag == true }
        foreground = v["foreground"]?.integer
        background = v["background"]?.integer
        special = v["special"]?.integer
        isBold = on("bold"); isItalic = on("italic"); isReversed = on("reverse"); isStruck = on("strikethrough")
        isDim = on("dim"); isConcealed = on("conceal")
        line = on("undercurl") ? .curl : on("underdouble") ? .double : on("underdotted") ? .dots : on("underdashed") ? .dashes : on("underline") ? .single : nil
        blend = min(max(v["blend"]?.integer ?? 0, 0), 100)
        url = v["url"]?.text
    }
}

/// What the cursor looks like in one of Neovim's modes.
public struct NvimCursorShape: Sendable, Equatable {
    public enum Shape: Sendable { case block, beam, underline }
    public var shape = Shape.block
    /// How much of the cell a beam or underline takes, from 0 to 1.
    public var part = 1.0
    /// In seconds. It doesn't blink if one of them is 0.
    public var wait = 0.0, on = 0.0, off = 0.0
    /// 0 has the colours of the text, reversed.
    public var style = 0
    public var mode = ""
    public var blinks: Bool { wait > 0 && on > 0 && off > 0 }
    public init() {}

    init(_ v: NvimValue) {
        shape = switch v["cursor_shape"]?.text { case "vertical": .beam; case "horizontal": .underline; default: .block }
        let percent = v["cell_percentage"]?.number ?? 0
        part = shape == .block || percent <= 0 ? 1 : min(percent, 100) / 100
        func seconds(_ k: String) -> Double { max(0, v[k]?.number ?? 0) / 1000 }
        wait = seconds("blinkwait"); on = seconds("blinkon"); off = seconds("blinkoff")
        style = v["attr_id"]?.integer ?? 0
        mode = v["short_name"]?.text ?? ""
    }
}

/// Text in pieces, each with the style it has.
public struct NvimText: Sendable, Equatable {
    public struct Piece: Sendable, Equatable { public var text: String, style: Int }
    public var pieces: [Piece]
    public var plain: String { pieces.map(\.text).joined() }
    public var isEmpty: Bool { pieces.allSatisfy(\.text.isEmpty) }
    public init(plain s: String) { pieces = [.init(text: s, style: 0)] }
    /// In bytes.
    var size: Int { pieces.reduce(0) { $0 + $1.text.utf8.count } }
    /// Drops its first lines until no more than so many bytes are left. Whether
    /// it had to.
    mutating func shorten(to most: Int) -> Bool {
        var over = size - most
        guard over > 0 else { return false }
        while let first = pieces.first, over > 0 {
            let n = first.text.utf8.count
            if n <= over { over -= n; pieces.removeFirst(); continue }
            let rest = first.text.utf8.dropFirst(over), end = rest.firstIndex(of: 10).map { rest.index(after: $0) }
            pieces[0].text = String(decoding: end.map { rest[$0...] } ?? rest, as: UTF8.self)
            over = 0
        }
        return true
    }
    /// What follows the last end of a line, taken off this.
    mutating func takeLastLine() -> String {
        var last = ""
        while let p = pieces.popLast() {
            guard let end = p.text.lastIndex(of: "\n") else { last = p.text + last; continue }
            last = p.text[p.text.index(after: end)...] + last
            pieces.append(.init(text: String(p.text[...end]), style: p.style))
            break
        }
        return last
    }
    init(_ v: NvimValue) {
        // [style, text], and in newer versions the highlight group after it.
        pieces = v.list.map { .init(text: $0[1].text ?? "", style: $0[0].integer ?? 0) }
    }
}

/// What Neovim tells a UI, as `:help ui-events` has it.
public enum NvimEvent: Sendable {
    public struct Run: Sendable { public var text: String, style: Int, count: Int }
    public enum Corner: String, Sendable { case topLeft = "NW", topRight = "NE", bottomLeft = "SW", bottomRight = "SE" }

    case option(String, NvimValue)
    case shapes([NvimCursorShape]), mode(Int, name: String)
    case mouse(Bool), busy(Bool), title(String), folder(String), bell
    case colors(foreground: Int?, background: Int?, special: Int?)
    case style(Int, NvimStyle), group(String, Int)

    case resize(grid: Int, columns: Int, rows: Int), clear(grid: Int), destroy(grid: Int)
    case line(grid: Int, row: Int, column: Int, [Run])
    case scroll(grid: Int, top: Int, bottom: Int, left: Int, right: Int, rows: Int)
    case cursor(grid: Int, row: Int, column: Int)

    case window(grid: Int, id: Int, row: Int, column: Int, columns: Int, rows: Int)
    case float(grid: Int, id: Int, Corner, on: Int, row: Double, column: Double, takesMouse: Bool, level: Int, screen: (row: Int, column: Int)?)
    case messages(grid: Int, row: Int, isOver: Bool, level: Int)
    case hide(grid: Int), close(grid: Int)
    case viewport(grid: Int, top: Int, bottom: Int, line: Int, lines: Int, moved: Int?)
    case margins(grid: Int, top: Int, bottom: Int)

    case commandLine(NvimCommandLine), commandCursor(Int, level: Int), commandKey(String, shifts: Bool, level: Int), commandEnd(level: Int)
    case commandBlock([NvimText]), commandBlockLine(NvimText), commandBlockEnd
    case menu(NvimMenu), menuChoice(Int), menuEnd
    case message(NvimMessage), messagesGone, modeText(NvimText), keysText(NvimText), ruler(NvimText), history([NvimMessage])
    case tabs(current: Int, [(id: Int, name: String)])
    /// It has drawn everything there is; only now may it be shown.
    case flush

    /// Those of one entry of a `redraw`: a name and a list of arguments for each.
    static func read(_ entry: NvimValue, _ then: (NvimEvent) -> Void) {
        let all = entry.list
        guard let name = all.first?.text else { return }
        for a in all.dropFirst() { if let e = one(name, a) { then(e) } }
    }

    /// More than any screen has.
    private static let most = 10_000
    private static func cell(_ n: Int) -> Int { min(max(n, -most), most) }

    private static func one(_ name: String, _ a: NvimValue) -> NvimEvent? {
        // It may be a broken or a hostile one that speaks. Nothing it says may be
        // so large that reckoning with it overflows.
        func n(_ i: Int) -> Int { min(max(a[i].integer ?? 0, -1 << 40), 1 << 40) }
        /// A row or column, or how many.
        func c(_ i: Int) -> Int { cell(a[i].integer ?? 0) }
        func part(_ i: Int) -> Double { a[i].number.map { $0.isFinite ? min(max($0, -Double(most)), Double(most)) : 0 } ?? 0 }
        func color(_ i: Int) -> Int? { a[i].integer.flatMap { $0 < 0 ? nil : $0 } }
        switch name {
        case "flush": return .flush
        case "grid_line":
            var style = 0
            return .line(grid: n(0), row: c(1), column: c(2), a[3].list.map { r in
                // Left out, it is that of the cell before.
                if let s = r[1].integer { style = s }
                return Run(text: r[0].text ?? "", style: style, count: max(0, cell(r[2].integer ?? 1)))
            })
        case "grid_scroll": return .scroll(grid: n(0), top: c(1), bottom: c(2), left: c(3), right: c(4), rows: c(5))
        case "grid_cursor_goto": return .cursor(grid: n(0), row: c(1), column: c(2))
        case "grid_resize": return .resize(grid: n(0), columns: c(1), rows: c(2))
        case "grid_clear": return .clear(grid: n(0))
        case "grid_destroy": return .destroy(grid: n(0))
        case "hl_attr_define": return .style(n(0), NvimStyle(a[1]))
        case "hl_group_set": return .group(a[0].text ?? "", n(1))
        case "default_colors_set": return .colors(foreground: color(0), background: color(1), special: color(2))
        case "win_viewport": return .viewport(grid: n(0), top: n(2), bottom: n(3), line: n(4), lines: n(6), moved: a[7].integer.map(cell))
        case "win_viewport_margins": return .margins(grid: n(0), top: c(2), bottom: c(3))
        case "win_pos": return .window(grid: n(0), id: n(1), row: c(2), column: c(3), columns: c(4), rows: c(5))
        case "win_float_pos":
            return .float(grid: n(0), id: n(1), Corner(rawValue: a[2].text ?? "") ?? .topLeft, on: n(3), row: part(4), column: part(5),
                          takesMouse: a[6].flag ?? true, level: a[7].integer ?? 50, screen: a[9].integer.flatMap { r in a[10].integer.map { (cell(r), cell($0)) } })
        case "msg_set_pos": return .messages(grid: n(0), row: c(1), isOver: a[2].flag ?? false, level: a[4].integer ?? 200)
        case "win_hide": return .hide(grid: n(0))
        case "win_close": return .close(grid: n(0))
        case "mode_info_set": return .shapes(a[1].list.map(NvimCursorShape.init))
        case "mode_change": return .mode(n(1), name: a[0].text ?? "")
        case "mouse_on": return .mouse(true)
        case "mouse_off": return .mouse(false)
        case "busy_start": return .busy(true)
        case "busy_stop": return .busy(false)
        case "bell", "visual_bell": return .bell
        case "set_title": return .title(a[0].text ?? "")
        case "chdir": return .folder(a[0].text ?? "")
        case "option_set": return .option(a[0].text ?? "", a[1])
        case "cmdline_show": return .commandLine(NvimCommandLine(a))
        case "cmdline_pos": return .commandCursor(n(0), level: n(1))
        case "cmdline_special_char": return .commandKey(a[0].text ?? "", shifts: a[1].flag ?? false, level: n(2))
        case "cmdline_hide": return .commandEnd(level: n(0))
        case "cmdline_block_show": return .commandBlock(a[0].list.map(NvimText.init))
        case "cmdline_block_append": return .commandBlockLine(NvimText(a[0]))
        case "cmdline_block_hide": return .commandBlockEnd
        case "popupmenu_show": return .menu(NvimMenu(a))
        case "popupmenu_select": return .menuChoice(n(0))
        case "popupmenu_hide": return .menuEnd
        case "msg_show": return .message(NvimMessage(a))
        case "msg_clear": return .messagesGone
        case "msg_showmode": return .modeText(NvimText(a[0]))
        case "msg_showcmd": return .keysText(NvimText(a[0]))
        case "msg_ruler": return .ruler(NvimText(a[0]))
        case "msg_history_show": return .history(a[0].list.map { NvimMessage(kind: $0[0].text ?? "", text: NvimText($0[1])) })
        case "tabline_update": return .tabs(current: n(0), a[1].list.map { ($0["tab"]?.integer ?? 0, $0["name"]?.text ?? "") })
        default: return nil
        }
    }
}

/// The line one types a command or a search in, or answers a question.
public struct NvimCommandLine: Sendable, Equatable {
    public var text: NvimText
    /// Where the cursor is, in bytes of the text.
    public var cursor: Int
    /// What it began with: `:`, `/`, `?` or `=`; empty for a question.
    public var kind: String
    /// The question.
    public var prompt: String
    public var indent: Int
    /// Counts from 1; a line can be opened while another is.
    public var level: Int
    init(question: String) { text = NvimText(plain: ""); cursor = 0; kind = ""; prompt = question; indent = 0; level = 1 }
    init(_ a: NvimValue) {
        text = NvimText(a[0]); cursor = a[1].integer ?? 0; kind = a[2].text ?? ""; prompt = a[3].text ?? ""
        indent = max(0, a[4].integer ?? 0); level = a[5].integer ?? 1
    }
}

/// What can be chosen to complete a word or a command.
public struct NvimMenu: Sendable, Equatable {
    public struct Item: Sendable, Equatable { public var word: String, kind: String, menu: String, info: String }
    public var items: [Item]
    /// Nil if none is.
    public var chosen: Int?
    public var grid: Int, row: Int, column: Int
    /// Whether it belongs to the command line, and `column` counts its bytes.
    public var isForCommandLine: Bool { grid == -1 }
    init(_ a: NvimValue) {
        items = a[0].list.map { .init(word: $0[0].text ?? "", kind: $0[1].text ?? "", menu: $0[2].text ?? "", info: $0[3].text ?? "") }
        chosen = a[1].integer.flatMap { $0 < 0 ? nil : $0 }
        row = min(max(a[2].integer ?? 0, 0), 10_000); column = min(max(a[3].integer ?? 0, 0), 10_000); grid = a[4].integer ?? 1
    }
}

public struct NvimMessage: Sendable, Equatable {
    public var kind: String, text: NvimText
    /// Takes the place of the one before.
    public var replaces = false
    /// Goes on in the line of the one before.
    public var continues = false
    /// A later one with the same takes the place of this one. Versions before
    /// 0.12 give none.
    public var id: NvimValue = .null
    public var isError: Bool { ["emsg", "echoerr", "lua_error", "rpc_error", "shell_err"].contains(kind) }
    public var isWarning: Bool { kind == "wmsg" }
    /// Belongs to a question, whose answer is typed in the command line.
    public var isQuestion: Bool { ["confirm", "confirm_sub", "number_prompt"].contains(kind) }
    /// Its last line are the answers. Versions after 0.10, which say more of a
    /// message, open a command line for them instead.
    public private(set) var hasAnswers = false
    /// What a program that Neovim runs writes, bit by bit.
    public var isOutput: Bool { kind.hasPrefix("shell") }
    public init(kind: String, text: NvimText) { self.kind = kind; self.text = text }
    init(_ a: NvimValue) {
        kind = a[0].text ?? ""; text = NvimText(a[1]); replaces = a[2].flag ?? false; continues = a[4].flag ?? false; id = a[5]
        hasAnswers = kind.hasPrefix("confirm") && a.list.count <= 3
    }
}
