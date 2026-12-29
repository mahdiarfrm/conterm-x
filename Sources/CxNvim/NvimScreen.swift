import Foundation

/// What is on Neovim's screen, built up from its events. It knows nothing of how
/// it is drawn.
///
/// Each window of Neovim is a grid of its own, so that it can be scrolled and
/// moved by itself. Grid 1 is what lies behind them: status lines, separators,
/// the tab line. While a terminal shows the same Neovim, everything is in it.
public final class NvimScreen {
    public struct Cell: Sendable, Equatable {
        /// Empty after a character that is two cells wide.
        public var text: String
        public var style: Int
        public init(_ text: String = " ", _ style: Int = 0) { self.text = text; self.style = style }
    }
    public struct Row: Sendable {
        public fileprivate(set) var cells: [Cell]
        /// Another one whenever the cells are others, and never given twice: who
        /// has drawn a row can tell where it is now, or that it has changed.
        public fileprivate(set) var stamp: Int
    }
    public enum Place: Sendable {
        case window(row: Int, column: Int)
        case float(NvimEvent.Corner, on: Int, row: Double, column: Double, level: Int, screen: (row: Int, column: Int)?)
        /// `isOver`: it has grown over the windows.
        case messages(row: Int, level: Int, isOver: Bool)
    }
    public struct Grid: Sendable {
        public fileprivate(set) var columns = 0
        public fileprivate(set) var rows: [Row] = []
        /// Nil while it isn't shown.
        public fileprivate(set) var place: Place?
        public fileprivate(set) var takesMouse = true
        /// Neovim's number of the window.
        public fileprivate(set) var window: Int?
        /// Rows at its top and bottom that don't scroll: a window bar, a border.
        public fileprivate(set) var top = 0, bottom = 0
        /// How far it has been scrolled since it is there. A row that was only
        /// scrolled keeps its distance from this.
        public fileprivate(set) var scrolled = 0
        /// The lines of the file at its top and its end, from 0, and how many
        /// there are.
        public fileprivate(set) var lines: (first: Int, end: Int, cursor: Int, count: Int)?
        /// What scrolls of it.
        public var body: Range<Int> { min(top, rows.count)..<max(min(top, rows.count), rows.count - bottom) }
        fileprivate var scrolledNow = 0
        fileprivate var movedNow: Int?

        public var text: [String] { rows.map { $0.cells.map(\.text).joined() } }
    }
    public struct Cursor: Sendable, Equatable { public var grid = 1, row = 0, column = 0 }
    public struct Colors: Sendable, Equatable {
        public var foreground: Int?, background: Int?, special: Int?
        public init(foreground: Int? = nil, background: Int? = nil, special: Int? = nil) {
            self.foreground = foreground; self.background = background; self.special = special
        }
    }
    /// A message until it is taken away, by its number.
    public struct Note: Sendable, Identifiable { public var id: Int, message: NvimMessage }

    /// What is different since the last look.
    public struct Changes: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let rows = Changes(rawValue: 1), places = Changes(rawValue: 2), cursor = Changes(rawValue: 4), styles = Changes(rawValue: 8),
                          commandLine = Changes(rawValue: 16), menu = Changes(rawValue: 32), notes = Changes(rawValue: 64), tabs = Changes(rawValue: 128),
                          options = Changes(rawValue: 256), title = Changes(rawValue: 512), lines = Changes(rawValue: 1024), bell = Changes(rawValue: 2048),
                          /// It waits for a key to go on, though nothing is asked.
                          held = Changes(rawValue: 4096),
                          /// It has asked something, and won't say when that is
                          /// answered: `answered` is to be told once it goes on.
                          asked = Changes(rawValue: 8192)
    }

    public private(set) var grids: [Int: Grid] = [:]
    public private(set) var cursor = Cursor()
    public private(set) var styles: [Int: NvimStyle] = [:]
    public private(set) var groups: [String: Int] = [:]
    public private(set) var colors = Colors()
    public private(set) var shapes: [NvimCursorShape] = []
    public private(set) var mode = (number: 0, name: "normal")
    public private(set) var isBusy = false, takesMouse = false
    public private(set) var options: [String: NvimValue] = [:]
    public private(set) var title = "", folder = ""
    /// The one opened last is the one in use.
    public private(set) var commandLines: [NvimCommandLine] = []
    /// The lines typed so far of a command of several.
    public private(set) var commandBlock: [NvimText] = []
    /// A key that is waited for in the command line, as after Ctrl-V.
    public private(set) var commandKey: String?
    public private(set) var menu: NvimMenu?
    /// The messages that are to be seen now: those of one command, or that came
    /// at about the same time.
    public private(set) var notes: [Note] = [] { didSet { noteStamp += 1 } }
    /// Another one whenever `notes` are others.
    public private(set) var noteStamp = 0
    /// There was more than is kept: these are the last of them.
    public private(set) var hasMoreNotes = false
    /// A key has been pressed since they came. The next one begins anew.
    public private(set) var isRead = false
    public private(set) var modeText: NvimText?, keysText: NvimText?, ruler: NvimText?
    public private(set) var tabs: (current: Int, all: [(id: Int, name: String)]) = (0, [])

    private var stamps = 0, noteNumbers = 0
    private var changes = Changes()
    private var hasFlushed = false
    /// In seconds, and when the last message came.
    private let clock: () -> Double
    private var lastNote = 0.0
    /// It waits for a key before it goes on, and then says that the messages are
    /// gone.
    private var isHeld = false

    public init(clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) { self.clock = clock }

    public var shape: NvimCursorShape { shapes.indices.contains(mode.number) ? shapes[mode.number] : .init() }
    public func style(_ id: Int) -> NvimStyle { styles[id] ?? .init() }
    public func style(of group: String) -> NvimStyle? { groups[group].flatMap { styles[$0] } }

    /// What has changed, once Neovim has drawn all of it; nil in between.
    public func take() -> Changes? {
        guard hasFlushed else { return nil }
        defer { changes = []; hasFlushed = false }
        return changes
    }

    /// The top left corner of a grid, in cells of the whole screen.
    public func origin(of id: Int) -> (row: Double, column: Double) { origin(of: id, depth: 0) }
    private func origin(of id: Int, depth: Int) -> (row: Double, column: Double) {
        guard let g = grids[id], let place = g.place, depth < 8 else { return (0, 0) }
        switch place {
        case .window(let r, let c): return (Double(r), Double(c))
        case .messages(let r, _, _): return (Double(r), 0)
        case .float(let corner, let on, let r, let c, _, let screen):
            if let screen { return (Double(screen.row), Double(screen.column)) }
            let base = on == id ? (0, 0) : origin(of: on, depth: depth + 1)
            var row = base.0 + r, column = base.1 + c
            if corner == .bottomLeft || corner == .bottomRight { row -= Double(g.rows.count) }
            if corner == .topRight || corner == .bottomRight { column -= Double(g.columns) }
            // As Neovim does in a terminal: one that would hang over the edge is
            // moved back in.
            guard let all = grids[1] else { return (row, column) }
            row = max(0, min(row, Double(all.rows.count - g.rows.count)))
            column = max(0, min(column, Double(all.columns - g.columns)))
            return (row.rounded(.down), column.rounded(.down))
        }
    }
    /// The grids that are shown, the ones behind first.
    public var stack: [Int] {
        func level(_ id: Int) -> (Int, Int) {
            switch grids[id]?.place {
            case .window: (0, id)
            case .float(_, _, _, _, let z, _): (z, id)
            case .messages(_, let z, _): (z, id)
            case nil: (-1, id)
            }
        }
        return grids.keys.filter { grids[$0]?.place != nil && grids[$0]?.rows.isEmpty == false }.sorted { level($0) < level($1) }
    }
    /// All that is shown, as a terminal would have it, in lines.
    public var text: String {
        guard let all = grids[1] else { return "" }
        var rows = all.rows.map { $0.cells.map(\.text) }
        for id in stack where id != 1 {
            let o = origin(of: id), from = (row: Int(o.row), column: Int(o.column))
            for (r, row) in grids[id]!.rows.enumerated() where rows.indices.contains(from.row + r) {
                for (c, cell) in row.cells.enumerated() where rows[from.row + r].indices.contains(from.column + c) { rows[from.row + r][from.column + c] = cell.text }
            }
        }
        return rows.map { r in
            var s = r.joined()
            while s.last == " " { s.removeLast() }
            return s
        }.joined(separator: "\n")
    }
    /// The grid at a cell of the screen that takes the mouse, and the cell of it.
    public func hit(row: Int, column: Int) -> (grid: Int, row: Int, column: Int)? {
        for id in stack.reversed() {
            guard let g = grids[id], g.takesMouse else { continue }
            let o = origin(of: id), r = row - Int(o.row), c = column - Int(o.column)
            if g.rows.indices.contains(r), (0..<g.columns).contains(c) { return (id, r, c) }
        }
        return nil
    }

    // MARK: What happens

    /// Neovim leaves it to its viewer when a message has been seen: once
    /// something else is typed, as in a terminal.
    public func read() { isRead = true }
    public func forgetNotes() { notes = [] }
    /// Everything it was; the next Neovim, or the same one anew, tells all of it.
    public func reset() {
        let new = NvimScreen()
        grids = [:]; styles = [:]; groups = [:]; commandLines = []; commandBlock = []; commandKey = nil; menu = nil; notes = []; isRead = false; isHeld = false
        modeText = nil; keysText = nil; ruler = nil; tabs = (0, []); options = [:]; isBusy = false
        cursor = new.cursor; colors = new.colors
        changes = []
        hasFlushed = false
    }

    private func stamp() -> Int { stamps += 1; return stamps }
    private func blank(_ columns: Int) -> Row { Row(cells: .init(repeating: Cell(), count: columns), stamp: stamp()) }

    public func apply(_ e: NvimEvent) {
        switch e {
        case .flush: settle(); hasFlushed = true

        case .resize(let id, let columns, let rows):
            guard (0...4096).contains(columns), (0...4096).contains(rows), mayHave(id),
                  grids.reduce(columns * rows, { $0 + ($1.key == id ? 0 : $1.value.columns * $1.value.rows.count) }) <= Self.mostCells else { return }
            var g = grids[id] ?? Grid()
            // What was there stays until it is drawn anew.
            if columns != g.columns {
                for i in g.rows.indices {
                    let n = g.rows[i].cells.count
                    if n > columns { g.rows[i].cells.removeLast(n - columns) } else { g.rows[i].cells += Array(repeating: Cell(), count: columns - n) }
                    g.rows[i].stamp = stamp()
                }
            }
            if rows < g.rows.count { g.rows.removeLast(g.rows.count - rows) }
            while g.rows.count < rows { g.rows.append(blank(columns)) }
            g.columns = columns
            if id == 1, g.place == nil { g.place = .window(row: 0, column: 0) }
            grids[id] = g
            changes.formUnion([.rows, .places])
        case .clear(let id):
            guard var g = grids[id] else { return }
            for i in g.rows.indices { g.rows[i] = blank(g.columns) }
            grids[id] = g
            changes.insert(.rows)
        case .destroy(let id), .close(let id):
            // The first one is only ever resized.
            if id == 1 { return }
            grids[id] = nil
            changes.insert(.places)
        case .hide(let id):
            grids[id]?.place = nil
            changes.insert(.places)
        case .line(let id, let row, let column, let runs):
            guard var g = grids[id], g.rows.indices.contains(row), column >= 0 else { return }
            var at = column
            grids[id] = nil   // Or changing the row would copy the grid.
            for r in runs {
                for _ in 0..<min(r.count, g.columns) where at < g.columns { g.rows[row].cells[at] = Cell(r.text, r.style); at += 1 }
            }
            g.rows[row].stamp = stamp()
            grids[id] = g
            changes.insert(.rows)
        case .scroll(let id, let top, let bottom, let left, let right, let rows): scroll(id, top, bottom, left, right, rows)
        case .cursor(let id, let row, let column):
            let new = Cursor(grid: id, row: row, column: column)
            if new != cursor { cursor = new; changes.insert(.cursor) }

        case .window(let id, _, _, _, _, _) where !mayHave(id), .float(let id, _, _, _, _, _, _, _, _) where !mayHave(id),
             .messages(let id, _, _, _) where !mayHave(id), .margins(let id, _, _) where !mayHave(id): return
        case .window(let id, let window, let row, let column, _, _):
            grids[id, default: Grid()].place = .window(row: row, column: column)
            grids[id]?.window = window
            changes.insert(.places)
        case .float(let id, let window, let corner, let on, let row, let column, let mouse, let level, let screen):
            grids[id, default: Grid()].place = .float(corner, on: on, row: row, column: column, level: level, screen: screen)
            grids[id]?.window = window
            grids[id]?.takesMouse = mouse
            changes.insert(.places)
        case .messages(let id, let row, let isOver, let level):
            grids[id, default: Grid()].place = .messages(row: row, level: level, isOver: isOver)
            changes.insert(.places)
        case .margins(let id, let top, let bottom):
            // Told of before the size, for one that is new.
            grids[id, default: Grid()].top = max(0, top)
            grids[id]?.bottom = max(0, bottom)
            changes.insert(.places)
        case .viewport(let id, let first, let end, let line, let count, let moved):
            guard var g = grids[id] else { return }
            // Another file, or a change that moved the rest: nothing was scrolled.
            if g.lines?.count == count { g.movedNow = min(max((g.movedNow ?? 0) + (moved ?? 0), -1 << 40), 1 << 40) }
            g.lines = (first, end, line, count)
            grids[id] = g
            changes.insert(.lines)

        case .colors(let f, let b, let s):
            colors = Colors(foreground: f, background: b, special: s)
            restyle()
        case .style(let id, let s):
            guard styles[id] != s else { return }
            // One that is new is used only in lines that are yet to come.
            let isNew = styles[id] == nil
            styles[id] = s
            if !isNew { restyle() }
        case .group(let name, let id):
            guard groups[name] != id else { return }
            groups[name] = id
            changes.insert(.styles)
        case .shapes(let all): shapes = all; changes.insert(.cursor)
        case .mode(let n, let name): mode = (n, name); changes.insert(.cursor)
        case .busy(let on): isBusy = on; changes.insert(.cursor)
        case .mouse(let on): takesMouse = on
        case .option(let name, let v): options[name] = v; changes.insert(.options)
        case .title(let s): title = s; changes.insert(.title)
        case .folder(let s): folder = s; changes.insert(.title)
        case .bell: changes.insert(.bell)

        case .commandLine(let c):
            commandLines.removeAll { $0.level >= c.level }
            commandLines.append(c)
            commandKey = nil
            changes.insert(.commandLine)
        case .commandCursor(let at, let level):
            guard let i = commandLines.firstIndex(where: { $0.level == level }) else { return }
            commandLines[i].cursor = at
            commandKey = nil
            changes.insert(.commandLine)
        case .commandKey(let c, _, _): commandKey = c; changes.insert(.commandLine)
        case .commandEnd(let level):
            // A question that was answered, or given up.
            if commandLines.last?.kind.isEmpty == true { notes.removeAll(where: \.message.isQuestion); changes.insert(.notes) }
            commandLines.removeAll { level <= 0 || $0.level >= level }
            commandKey = nil
            changes.insert(.commandLine)
        case .commandBlock(let all): commandBlock = all; changes.insert(.commandLine)
        case .commandBlockLine(let l): commandBlock.append(l); changes.insert(.commandLine)
        case .commandBlockEnd: commandBlock = []; changes.insert(.commandLine)
        case .menu(let m): menu = m; changes.insert(.menu)
        case .menuChoice(let i): menu?.chosen = i < 0 ? nil : i; changes.insert(.menu)
        case .menuEnd: menu = nil; changes.insert(.menu)

        case .message(let m): show(m)
        case .messagesGone:
            // A key that was typed ahead has let it go on.
            if isHeld { isHeld = false; changes.remove(.held); return }
            notes = []
            changes.insert(.notes)
        case .modeText(let t): modeText = t.isEmpty ? nil : t; changes.insert(.notes)
        case .keysText(let t): keysText = t.isEmpty ? nil : t; changes.insert(.notes)
        case .ruler(let t): ruler = t.isEmpty ? nil : t; changes.insert(.notes)
        case .history(let all):
            notes = []; isRead = false; hasMoreNotes = false
            for m in all { add(m) }
            changes.insert(.notes)
        case .tabs(let current, let all): tabs = (current, all); changes.insert(.tabs)
        }
    }

    /// Every row looks different, though none has other text.
    private func restyle() {
        for id in Array(grids.keys) { for i in grids[id]!.rows.indices { grids[id]!.rows[i].stamp = stamp() } }
        changes.formUnion([.rows, .styles])
    }

    /// The question of a version that doesn't say so has been answered.
    public func answered() {
        guard commandLines.last?.kind.isEmpty == true else { return }
        apply(.commandEnd(level: 0))
    }

    private func show(_ m: NvimMessage) {
        var m = m
        // "Press ENTER", from versions before 0.12.
        if m.kind == "return_prompt" { isHeld = true; changes.insert(.held); return }
        changes.insert(.notes)
        let now = clock()
        // What a timer says every few seconds is not one long text.
        if isRead || !m.continues && !m.isOutput && now - lastNote > 1 { notes = [] }
        if notes.isEmpty { hasMoreNotes = false }
        isRead = false
        lastNote = now
        if m.kind == "empty" { notes = []; return }
        if m.hasAnswers {
            commandLines = [NvimCommandLine(question: m.text.takeLastLine())]
            changes.formUnion([.commandLine, .asked])
        }
        if m.id != .null, let i = notes.suffix(200).lastIndex(where: { $0.message.id == m.id }) { notes[i].message = m; return }
        if m.replaces { _ = notes.popLast() }
        if m.continues, var last = notes.last {
            last.message.text.pieces += m.text.pieces
            if last.message.text.shorten(to: Self.mostText) { hasMoreNotes = true }
            notes[notes.count - 1] = last
            return shorten(m.text.size)
        }
        add(m)
    }
    private func add(_ m: NvimMessage) {
        guard !m.text.isEmpty else { return }
        noteNumbers += 1
        var m = m
        if m.text.shorten(to: Self.mostText) { hasMoreNotes = true }
        notes.append(Note(id: noteNumbers, message: m))
        shorten(m.text.size)
    }
    /// In bytes. A script that prints without end is still only that, and all of
    /// it is made into a picture at once.
    private static let mostText = 1 << 18
    /// What there is now, or was at some time since they were last counted.
    private var noteSize = 0
    /// Half of them go at once: to count them is too much work for every line.
    private func shorten(_ added: Int) {
        noteSize += added
        guard noteSize > Self.mostText else { return }
        noteSize = 0
        let i = notes.lastIndex { noteSize += $0.message.text.size; return noteSize > Self.mostText / 2 }
        guard let i, i < notes.count - 1 else { return }
        noteSize -= notes[i].message.text.size
        notes.removeFirst(i + 1)
        hasMoreNotes = true
    }

    private static let mostCells = 4_000_000, mostGrids = 2000
    private func mayHave(_ id: Int) -> Bool { grids[id] != nil || grids.count < Self.mostGrids }

    private func scroll(_ id: Int, _ top: Int, _ bottom: Int, _ left: Int, _ right: Int, _ by: Int) {
        guard var g = grids[id], top >= 0, bottom <= g.rows.count, top < bottom, left >= 0, right <= g.columns, left < right, by != 0 else { return }
        changes.insert(.rows)
        let isWhole = left == 0 && right == g.columns, rows = top..<bottom, old = g.rows
        for i in rows {
            let from = i + by
            if isWhole {
                // What comes in is drawn by the lines that follow.
                g.rows[i] = rows.contains(from) ? old[from] : blank(g.columns)
            } else if rows.contains(from) {
                g.rows[i].cells.replaceSubrange(left..<right, with: old[from].cells[left..<right])
                g.rows[i].stamp = stamp()
            }
        }
        if isWhole, rows == g.body { g.scrolled += by; g.scrolledNow += by }
        grids[id] = g
    }

    /// Neovim draws a window anew when it goes far rather than scroll it. For who
    /// looks on, it has gone the same way.
    private func settle() {
        for (id, g) in grids where g.movedNow != nil || g.scrolledNow != 0 {
            let rest = (g.movedNow ?? g.scrolledNow) - g.scrolledNow
            if rest != 0 {
                grids[id]!.scrolled += min(max(rest, -g.body.count), g.body.count)
                for i in g.body { grids[id]!.rows[i].stamp = stamp() }
                changes.insert(.rows)
            }
            grids[id]!.scrolledNow = 0
            grids[id]!.movedNow = nil
        }
    }
}
