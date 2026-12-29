import AppKit
@testable import ContermX
@testable import CxNvim
import CxCore
import Testing

/// A Neovim of its own, spoken to without a server in between.
@MainActor final class OwnNeovim: EditorWire {
    let process = Process(), folder: URL
    private var fd: Int32 = -1
    nonisolated static var program: String? { ProcessInfo.processInfo.environment["CX_TEST_NVIM"] }

    init(_ model: EditorModel, file: String? = nil, viewers: Int = 0) throws {
        folder = URL(fileURLWithPath: "/tmp/cxe.\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let socket = folder.path + "/s"
        process.executableURL = URL(fileURLWithPath: Self.program!)
        process.arguments = ["--clean", "--headless", "--listen", socket] + (file.map { [$0] } ?? [])
        process.environment = ["HOME": folder.path, "XDG_STATE_HOME": folder.path, "XDG_DATA_HOME": folder.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        let end = Date() + 5
        while Date() < end { if let f = try? CxSocket.connect(socket) { fd = f; break }; usleep(10_000) }
        try #require(fd >= 0)
        model.link = self
        let fd = fd
        Thread { [weak model] in
            var words = NvimWire.Reader(), buffer = [UInt8](repeating: 0, count: 1 << 16)
            while true {
                let n = read(fd, &buffer, buffer.count)
                guard n > 0, let said = try? words.push(Data(buffer[0..<n])) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { model?.hear(.said(said)) } }
            }
        }.start()
        model.hear(.joined)
        model.hear(.viewers(viewers))
    }
    nonisolated func send(_ d: Data) { MainActor.assumeIsolated { _ = CxSocket.writeAll(fd, d) } }
    nonisolated func typed() {}
    nonisolated func resize(_ s: Cx.Size) {}
    nonisolated func stop() { MainActor.assumeIsolated { process.terminate(); shutdown(fd, SHUT_RDWR); try? FileManager.default.removeItem(at: folder) } }
}

@MainActor @Suite(.serialized, .enabled(if: OwnNeovim.program != nil)) struct EditorViewTests {
    /// A window that is never on screen, with an editor in it.
    private func editor(_ text: [String] = [], viewers: Int = 0, isAway: Bool = false, size: CGSize = CGSize(width: 700, height: 420)) async throws -> (EditorView, NSWindow, OwnNeovim) {
        let model = EditorModel(), view = EditorView(model: model)
        model.isAway = isAway
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = view
        w.makeFirstResponder(view)
        view.layoutSubtreeIfNeeded()
        let n = try OwnNeovim(model, viewers: viewers)
        try await until { model.isShown }
        if !text.isEmpty { model.call("nvim_buf_set_lines", 0, 0, -1, false, .list(text.map { .text($0) })); try await drawn(model) }
        return (view, w, n)
    }
    private func until(_ what: String = "", _ f: () -> Bool) async throws {
        let end = Date() + 5
        while !f() { try #require(Date() < end, "waited in vain: \(what)"); try await Task.sleep(for: .milliseconds(5)) }
    }
    /// All that was said before is on the screen.
    private func drawn(_ m: EditorModel) async throws {
        var isDone = false
        // Keys may wait for what was asked before them.
        m.act("nothing") { _ in m.call("nvim_command", "redraw") { _ in isDone = true } }
        try await until("redraw") { isDone }
    }
    private func ask(_ m: EditorModel, _ code: String) async throws -> NvimValue {
        var out: Result<NvimValue, NvimFailure>?
        m.lua(code) { out = $0 }
        try await until(code) { out != nil }
        return try out!.get()
    }
    private func key(_ v: EditorView, _ c: String, _ code: UInt16 = 0, _ f: NSEvent.ModifierFlags = [], plain: String? = nil) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: v.window!.windowNumber, context: nil,
                                 characters: c, charactersIgnoringModifiers: plain ?? c, isARepeat: false, keyCode: code)!
        if !v.performKeyEquivalent(with: e) { v.keyDown(with: e) }
    }
    private func picture(_ v: EditorView, _ name: String) throws {
        guard let to = ProcessInfo.processInfo.environment["CX_TEST_PICTURES"] else { return }
        try NSBitmapImageRep(cgImage: #require(v.picture(scale: 2))).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: to + "/\(name).png"))
    }

    @Test func typingAndTheMacsKeys() async throws {
        let (v, w, n) = try await editor()
        defer { n.stop(); w.close() }
        let m = v.model
        key(v, "i", 34); key(v, "a", 0); key(v, "<", 43); key(v, "\r", 36); key(v, "b", 11); key(v, "\u{1B}", 53)
        try await drawn(m)
        #expect(try await ask(m, "return vim.api.nvim_buf_get_lines(0, 0, -1, false)").list.map(\.text) == ["a<", "b"])
        // A key that nobody has a use for writes nothing.
        key(v, "i", 34); key(v, "p", 35, .command); key(v, "\u{F700}", 126, .command); key(v, "x", 7)
        try await drawn(m)
        #expect(try await ask(m, "return vim.api.nvim_buf_get_lines(0, 0, -1, false)").list.map(\.text) == ["xa<", "b"])
        key(v, "a", 0, .command)
        try await drawn(m)
        #expect(try await ask(m, "return vim.api.nvim_get_mode().mode").text == "V")
        #expect(try await ask(m, EditorScript.call("selected", m.channel)).text == "xa<\nb\n")
        // The user's own mapping of a key goes first.
        _ = try await ask(m, "vim.keymap.set('x', '<D-a>', '<Esc>gg')")
        key(v, "a", 0, .command)
        try await drawn(m)
        #expect(try await ask(m, "return vim.api.nvim_get_mode().mode").text == "n")
        // Undone from insert mode, and back.
        key(v, "z", 6, .command)
        try await drawn(m); try await drawn(m)
        let undone = try await ask(m, "return vim.api.nvim_buf_get_lines(0, 0, -1, false)").list.map(\.text)
        #expect(undone == ["a<", "b"])
    }

    @Test func keysOfAnyKeyboard() {
        func k(_ c: String, _ code: UInt16, _ f: NSEvent.ModifierFlags, plain: String? = nil) -> String? {
            EditorView.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil, characters: c,
                                            charactersIgnoringModifiers: plain ?? c, isARepeat: false, keyCode: code)!)
        }
        #expect(k("a", 0, []) == nil && k("A", 0, .shift) == nil)
        #expect(k("\u{F702}", 123, .shift) == "<S-Left>" && k("\u{19}", 48, .shift) == "<S-Tab>" && k("\u{1B}", 53, []) == "<Esc>")
        #expect(k("\u{17}", 13, .control, plain: "w") == "<C-w>")
    }

    /// The rows that stay are only moved.
    @Test func scrollingDrawsOnlyWhatIsNew() async throws {
        let (v, w, n) = try await editor((1...300).map { "line \($0)" })
        defer { n.stop(); w.close() }
        let m = v.model, id = m.screen.cursor.grid, l = try #require(v.grids[id])
        v.settle()
        #expect(id != 1 && l.height > 10)
        let before = l.drawn, stood = l.scroll.value
        m.input("3<C-e>")
        try await drawn(m)
        #expect(l.scroll.target == stood + 3 && l.drawn - before <= 6)
        // It is on its way, and gets there without going past it.
        var seen: [Double] = []
        for _ in 0..<60 { v.step(1.0 / 120); seen.append(l.scroll.value) }
        #expect(seen.first! > stood && seen.last == stood + 3 && zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 })
        // From one end to the other is no further than a window.
        m.input("G")
        try await drawn(m)
        #expect(l.scroll.target - l.scroll.value <= Double(l.height))
        try picture(v, "editor-moving")
        v.settle()
        try picture(v, "editor-end")
    }

    @Test func fingersMoveItByLessThanALine() async throws {
        let (v, w, n) = try await editor((1...100).map { "line \($0)" })
        defer { n.stop(); w.close() }
        let m = v.model, l = try #require(v.grids[m.screen.cursor.grid]), h = v.painter.font.cellSize.height
        v.settle()
        let from = l.scroll.value
        func move(_ points: Double, _ phase: CGScrollPhase) {
            let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(points), wheel2: 0, wheel3: 0)!
            c.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            c.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: points)
            c.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            // Without a window, its place on the screen counts as that in one.
            c.location = CGPoint(x: 200, y: (NSScreen.screens.first?.frame.height ?? 0) - 200)
            v.scrollWheel(with: NSEvent(cgEvent: c)!)
        }
        // Half a line: there is a half to see, once the whole one has come.
        move(-Double(Int(h / 2)), .began)
        try await drawn(m)
        v.step(1.0 / 120)
        #expect(l.scroll.target == from + 1)
        #expect(abs(l.scroll.value - from - Double(Int(h / 2)) / h) < 0.01)
        // Back above the first line there is nothing.
        move(200, .changed)
        try await drawn(m); try await drawn(m)
        v.step(1.0 / 120)
        #expect(l.scroll.value == from && l.scroll.target == from)
        for _ in 0..<5 { move(-h * 3, .changed); try await drawn(m); v.step(1.0 / 120) }
        #expect(l.scroll.value > from + 10)
        move(0, .cancelled)
        v.settle()
        #expect(l.scroll.value == l.scroll.target && l.scroll.value == l.scroll.value.rounded())
    }

    /// While a terminal looks on, one grid has it all, and the wheel is as the
    /// user has it; alone it is taken line by line, and given back.
    @Test func aloneAndNot() async throws {
        let (v, w, n) = try await editor(["one", "two"])
        defer { n.stop(); w.close() }
        let m = v.model
        func windows() -> [Int] { m.screen.stack.filter { if $0 != 1, case .window = m.screen.grids[$0]?.place { true } else { false } } }
        #expect(m.isShared == false && windows().count == 1)
        #expect(try await ask(m, "return vim.o.mousescroll").text == "ver:1,hor:1")
        m.hear(.viewers(1))
        try await drawn(m); try await drawn(m)
        #expect(m.isShared == true && m.screen.stack == [1] && m.screen.grids[1]?.text.first?.hasPrefix("one") == true)
        #expect(try await ask(m, "return vim.o.mousescroll .. tostring(vim.g.snacks_scroll)").text == "ver:3,hor:6nil")
        m.hear(.viewers(0))
        try await drawn(m); try await drawn(m)
        #expect(m.isShared == false && windows().count == 1)
        #expect(try await ask(m, "return vim.o.mousescroll").text == "ver:1,hor:1")
    }

    @Test func splitsFloatsAndTheCursor() async throws {
        let (v, w, n) = try await editor(["func main() {", "    print(\"hello\")", "}"])
        defer { n.stop(); w.close() }
        let m = v.model
        _ = try await ask(m, """
        vim.o.termguicolors = true vim.o.number = true vim.cmd('colorscheme habamax') vim.bo.filetype = 'swift'
        vim.cmd('vsplit | split')
        local b = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(b, 0, -1, false, { ' a float ', ' of three ', ' lines ' })
        vim.api.nvim_open_win(b, true, { relative = 'editor', row = 4, col = 20, width = 24, height = 3, border = 'rounded', title = ' Title ' })
        """)
        try await drawn(m)
        v.settle()
        #expect(m.screen.stack.count { if case .float = m.screen.grids[$0]?.place { true } else { false } } == 1)
        #expect(v.stage.sublayers!.contains { $0.shadowPath != nil })
        try picture(v, "editor-float")
        // The cursor is in the float, behind its border and its numbers.
        let c = v.painter.font.cellSize
        #expect(abs(v.cursorFrame.minX - EditorView.inset.left - 25 * c.width) < 1 && abs(v.cursorFrame.minY - EditorView.inset.top - 5 * c.height) < 1)
    }

    @Test func theOtherButtonShowsItsMenu() async throws {
        let (v, w, n) = try await editor(["one two", "three four", "five"])
        defer { n.stop(); w.close() }
        let m = v.model, window = try #require(m.screen.stack.first { $0 != 1 })
        func entries(_ row: Int, _ column: Int) async throws -> [EditorView.Entry] {
            m.mouse(.move, "", [], grid: window, row: row, column: column)
            return try await ask(m, EditorScript.call("menu", m.channel)).list.compactMap(EditorView.Entry.init)
        }
        _ = try await ask(m, """
        vim.cmd([[anoremenu PopUp.Mine.Deep\\ one <Cmd>let g:hit = 'deep'<CR>]])
        vim.cmd([[anoremenu PopUp.Off <Nop>]]) vim.cmd([[amenu disable PopUp.Off]])
        """)
        // The cursor goes to where the click is.
        var all = try await entries(1, 6)
        #expect(try await ask(m, "return vim.api.nvim_win_get_cursor(0)").list.map(\.integer) == [2, 6])
        #expect(all.contains { $0.name == "Paste" && $0.use == .paste } && all.contains { $0.name == "Select All" && $0.use == .all })
        #expect(!all.contains { ["Cut", "Off", "Go to definition", "How-to disable mouse"].contains($0.name) })
        #expect(all.last?.isLine == false && all.first?.isLine == false)
        let mine = try #require(all.first { $0.name == "Mine" }?.entries?.first)
        #expect(mine.name == "Deep one")
        let menu = v.menu(all), item = try #require(menu.items.first { $0.title == "Mine" }?.submenu?.items.first)
        #expect(menu.items.first { $0.title == "Select All" }?.keyEquivalent == "a")
        _ = NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        try await drawn(m)
        #expect(try await ask(m, "return vim.g.hit").text == "deep")

        // In what is selected it stays, and outside of it nothing is any more.
        key(v, "g", 5); key(v, "g", 5); key(v, "0", 29); key(v, "v", 9); key(v, "e", 14)
        try await drawn(m)
        all = try await entries(0, 1)
        #expect(all.contains { $0.name == "Cut" && $0.use == .cut } && all.contains { $0.name == "Copy" && $0.use == .copy })
        #expect(try await ask(m, EditorScript.call("selected", m.channel)).text == "one")
        all = try await entries(2, 1)
        #expect(!all.contains { $0.name == "Cut" })
        #expect(try await ask(m, "return vim.api.nvim_get_mode().mode").text == "n")

        // One that the user has mapped is theirs, as is one on a status line.
        _ = try await ask(m, "vim.o.laststatus = 2")
        try await drawn(m)
        m.mouse(.move, "", [], grid: 1, row: v.model.screen.grids[window]?.rows.count ?? 0, column: 3)
        #expect(try await ask(m, EditorScript.call("menu", m.channel)) == .null)
        _ = try await ask(m, "vim.keymap.set('n', '<RightMouse>', '<Nop>')")
        #expect(try await entries(0, 1).isEmpty)
    }

    // MARK: What Neovim leaves to its viewer

    private func texts(_ rows: [[NvimScreen.Cell]]?) -> [String]? { rows?.map { $0.map(\.text).joined() } }

    @Test func theCommandLine() async throws {
        let (v, w, n) = try await editor(["one", "two"])
        defer { n.stop(); w.close() }
        let m = v.model
        // There is a row for it below the windows, as in a terminal.
        #expect(m.lineRows == 1 && v.strip > EditorView.inset.bottom)
        for c in [":", "e", "c", "h", "o"] { key(v, c, 41) }
        try await until("the bar") { v.panels.bar?.content.rows.first?.count == 6 }
        let bar = try #require(v.panels.bar)
        #expect(texts(bar.content.rows) == [":echo "] && bar.content.at == (0, 5) && bar.choices.isEmpty)
        #expect(bar.frame.maxY == v.bounds.height - EditorView.margin && bar.frame.minY >= v.bounds.height - v.strip - 1)
        // An input method has its window there, and its text in the line.
        #expect(v.cursorFrame.minY > bar.frame.minY && v.cursorFrame.maxY < bar.frame.maxY)
        v.setMarkedText("漢", selectedRange: NSRange(), replacementRange: NSRange())
        #expect(texts(v.panels.bar?.content.rows) == [":echo漢 "])
        v.unmarkText()
        try picture(v, "command-line")
        m.input(String(repeating: "b", count: 200))
        try await until("two rows") { v.panels.bar?.content.rows.count == 3 }
        key(v, "\u{1B}", 53)
        try await until("its end") { v.panels.bar == nil }
    }

    @Test func aCommandIsCompleted() async throws {
        let (v, w, n) = try await editor(["foo bar", "food", ""])
        defer { n.stop(); w.close() }
        let m = v.model
        m.input(":set nu<Tab>")
        try await until("the list") { v.panels.menu != nil && v.panels.menu?.chosen == 0 }
        var menu = try #require(v.panels.menu), bar = try #require(v.panels.bar)
        #expect(menu.items.first?.word == "number" && menu.frame.maxY <= bar.frame.minY)
        // Its words begin where the one that is completed does.
        let c = v.painter.font.cellSize
        #expect(abs(menu.frame.minX - bar.frame.minX - 5 * c.width) < 1)
        v.panels.onItem(1)
        try await until("the other") { m.screen.commandLines.last?.text.plain == "set numberwidth" }
        m.input("<Esc>")
        try await until("its end") { v.panels.menu == nil }
        // In the text it is below the word.
        m.input("Gifo<C-n>")
        try await until("the list") { v.panels.menu != nil }
        menu = try #require(v.panels.menu)
        #expect(menu.items.map(\.word) == ["foo", "food"] && menu.chosen == 0)
        #expect(menu.frame.minY > v.cursorFrame.maxY - 1 && menu.frame.minY < v.cursorFrame.maxY + c.height)
        try picture(v, "completions")
        m.input("<C-y><Esc>")
        try await until("its end") { v.panels.menu == nil }
        bar = .init(frame: .zero, content: .init())
    }

    @Test func aShortMessageHasARowAndALongOneAPanel() async throws {
        let (v, w, n) = try await editor(["one", "two", "three"])
        defer { n.stop(); w.close() }
        let m = v.model
        func foot() -> String { v.foot.text.joined(separator: "|").trimmingCharacters(in: .whitespaces) }
        m.input(":echo 'hi'<CR>")
        try await until("a row") { foot() == "hi" }
        #expect(v.panels.output == nil && v.panels.note == nil)
        key(v, "i", 34)
        try await until("the mode") { foot() == "-- INSERT --" }
        m.input("<Esc>2d")
        try await until("the keys") { foot() == "2d" }
        m.input("<Esc>:echo 1 | echo 2<CR>")
        try await until("a panel") { v.panels.output != nil }
        #expect(v.panels.output?.text.string == "1\n2")
        // It never waits for a key, so all else can still be asked of it.
        #expect(try await ask(m, "return vim.api.nvim_get_mode().blocking") == false)
        key(v, "\r", 36)
        #expect(v.panels.output == nil)
        #expect(try await ask(m, "return vim.fn.line('.')").integer == 1)
        // Any other key does what it does.
        m.input(":echo 1 | echo 2<CR>")
        try await until("a panel") { v.panels.output != nil }
        key(v, "j", 38)
        try await drawn(m)
        #expect(v.panels.output == nil)
        #expect(try await ask(m, "return vim.fn.line('.')").integer == 2)
        // A list stays while a command about it is typed.
        m.input(":for i in range(100) | echo i | endfor<CR>")
        try await until("a panel") { v.panels.output?.text.string.hasSuffix("99") == true }
        v.layoutSubtreeIfNeeded()
        key(v, ":", 41)
        try await until("the line") { v.panels.bar != nil }
        let list = try #require(v.panels.output), bar = try #require(v.panels.bar)
        #expect(list.frame.maxY <= bar.frame.minY)
        try picture(v, "output")
        key(v, "\u{1B}", 53)
        try await until("its end") { v.panels.output == nil }
    }

    @Test func aQuestionHasButtons() async throws {
        let (v, w, n) = try await editor(["one one"])
        defer { n.stop(); w.close() }
        let m = v.model
        m.input(":confirm quit<CR>")
        try await until("a question") { v.panels.bar?.choices.isEmpty == false }
        let bar = try #require(v.panels.bar)
        #expect(bar.choices.map(\.name) == ["Yes", "No", "Cancel"] && bar.choices.first?.isUsual == true && bar.content.cursor == nil)
        #expect(texts(bar.content.rows)?.first?.hasPrefix("Save changes to") == true)
        try picture(v, "question")
        v.panels.onChoice("c")
        try await until("an answer") { v.panels.bar == nil }
        #expect(v.panels.output == nil)
        m.input(":s/one/two/gc<CR>")
        try await until("a question") { v.panels.bar?.choices.count == 5 }
        #expect(texts(v.panels.bar?.content.rows) == ["replace with two?"])
        v.panels.onChoice("a")
        try await drawn(m)
        #expect(try await ask(m, "return vim.fn.getline(1)").text == "two two")
        // 0.10 prints this one as any other text.
        guard try await ask(m, "return vim.fn.has('nvim-0.11')").integer == 1 else { return }
        m.input(":call inputlist(['Pick:', '1. a', '2. b'])<CR>")
        try await until("a list") { v.panels.bar?.content.rows.count ?? 0 >= 4 }
        #expect(texts(v.panels.bar?.content.rows)?.prefix(3) == ["Pick:", "1. a", "2. b"])
        m.input("<Esc>")
        try await until("its end") { v.panels.bar == nil }
    }

    @Test func theAnswersOfAQuestion() {
        let a = EditorPanels.choices(of: "[Y]es, (N)o, Save (A)ll: ")
        #expect(a.question.isEmpty && a.choices.map(\.name) == ["Yes", "No", "All"] && a.choices.map(\.key) == ["y", "n", "a"])
        #expect(EditorPanels.choices(of: "replace with X? (y)es/(n)o/scroll up(^E)").choices.map(\.name) == ["Yes", "No"])
        #expect(EditorPanels.choices(of: "Name (optional): ").choices.isEmpty)
        let b = EditorPanels.choices(of: "replace with X (y/n/a/q/l/^E/^Y)?")
        #expect(b.question == "replace with X?" && b.choices.map(\.key) == ["y", "n", "a", "q", "l"])
    }

    /// The user's own row, such as one of open files, is drawn as it is set, and
    /// a click does what it says there.
    @Test func theRowOfTabs() async throws {
        let (v, w, n) = try await editor(["one"])
        defer { n.stop(); w.close() }
        let m = v.model
        func rows() -> Int { m.screen.grids[1]?.rows.count ?? 0 }
        let before = rows()
        #expect(v.tabsHeight == 0)
        m.input(":tabnew /tmp/a/b.txt<CR>")
        try await until("tabs") { v.tabsHeight == EditorTabs.height && rows() < before }
        #expect(v.tabsModel.items.map(\.name) == ["[No Name]", "b.txt"] && v.tabsModel.current == v.tabsModel.items[1].id)
        try picture(v, "tabs")
        v.tabsModel.onPick(v.tabsModel.items[0].id)
        try await until("the first") { v.tabsModel.current == v.tabsModel.items[0].id }
        _ = try await ask(m, """
        vim.api.nvim_set_hl(0, 'Mine', { fg = '#ff0000', bg = '#202020' })
        function _G.Clicked(...) _G.clicked = { ... } end
        vim.o.tabline = '%#Mine#%1T 漢 one %2T two %T%=50%% %7@v:lua.Clicked@ do %X'
        """)
        try await until("the user's") { if case .drawn(let c, _) = v.tabRow { c.count > 20 } else { false } }
        guard case .drawn(let cells, let styles) = v.tabRow else { return }
        #expect(cells.map(\.text).joined().hasPrefix(" 漢 one  two ") && styles[cells[0].style]?.foreground == 0xFF0000)
        #expect(cells.count == m.screen.grids[1]?.columns && v.tabs == nil)
        try picture(v, "tabline")
        func click(_ column: Int) async throws {
            let c = v.painter.font.cellSize, p = v.convert(CGPoint(x: EditorView.inset.left + (CGFloat(column) + 0.5) * c.width, y: v.top - 4), to: nil)
            v.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            try await drawn(m)
        }
        try await click(10)
        #expect(try await ask(m, "return vim.fn.tabpagenr()").integer == 2)
        try await click(4)
        #expect(try await ask(m, "return vim.fn.tabpagenr()").integer == 1)
        try await click(cells.count - 2)
        #expect(try await ask(m, "return _G.clicked").list == [7, 1, "l", "    "])
        // With a terminal looking on, Neovim draws it in the one grid.
        m.hear(.viewers(1))
        try await until("the grid") { m.screen.grids[1]?.text.first?.hasPrefix(" 漢 one") == true }
        #expect(v.tabsHeight == 0 && v.strip == EditorView.inset.bottom && rows() > before)
    }

    /// Neovim takes them away for every viewer while one draws the line itself.
    @Test func theRowsOfTheCommandLineComeBack() async throws {
        let (v, w, n) = try await editor(["one", "two"], viewers: 1)
        defer { n.stop(); w.close() }
        let m = v.model
        #expect(try await ask(m, "return vim.o.cmdheight").integer == 1)
        _ = try await ask(m, "vim.o.cmdheight = 2")
        m.hear(.viewers(0))
        try await drawn(m); try await drawn(m)
        #expect(try await ask(m, "return vim.o.cmdheight").integer == 0)
        #expect(m.lineRows == 2)
        // None is a wish as any other.
        _ = try await ask(m, "vim.cmd('set cmdheight=0')")
        try await until("no row") { m.lineRows == 0 }
        // Changed meanwhile, they are what the user wants them to be then.
        _ = try await ask(m, "vim.cmd('set cmdheight=3')")
        try await until("three rows") { m.lineRows == 3 }
        #expect(try await ask(m, "return vim.o.cmdheight").integer == 0)
        m.hear(.viewers(1))
        try await drawn(m); try await drawn(m)
        #expect(try await ask(m, "return vim.o.cmdheight").integer == 3)
    }

    @Test func whatIsTypedAfterAPasteComesAfterIt() async throws {
        let (v, w, n) = try await editor()
        defer { n.stop(); w.close() }
        let m = v.model
        m.input("i")
        for i in 0..<9 { m.paste("<\(i)>"); m.input("a") }
        try await until("all of it") { m.screen.grids[2]?.text.first?.contains("<8>a") ?? false }
        #expect(try await ask(m, "return vim.fn.getline(1)").text == (0..<9).map { "<\($0)>a" }.joined())
        // Nothing waits for one that is held up by a question.
        m.input("<Esc>:confirm quit<CR>")
        try await until("a question") { v.panels.bar?.choices.isEmpty == false }
        m.act("undo", false); m.input("c")
        try await until("an answer") { v.panels.bar == nil }
    }

    @Test func itIsReadAloud() async throws {
        let (v, w, n) = try await editor(["let a = 1", "    größer 漢字 end"])
        defer { n.stop(); w.close() }
        #expect(v.accessibilityRole() == .textArea)
        #expect((v.accessibilityValue() as? String)?.hasPrefix("let a = 1\n    größer 漢字 end\n~") == true)
        key(v, "j", 38); key(v, "$", 21)
        try await drawn(v.model)
        v.settle()
        #expect(v.accessibilityInsertionPointLineNumber() == 1)
        let at = v.accessibilitySelectedTextRange()
        #expect(v.accessibilityString(for: NSRange(location: at.location, length: 1)) == "d")
        // Two cells for each of the wide ones.
        let place = v.reading.rect(of: at, width: 1).origin
        #expect(abs(place.x - v.cursorFrame.minX) < 1 && abs(place.y - v.cursorFrame.minY) < 1)
        #expect(v.reading.index(at: CGPoint(x: v.cursorFrame.midX, y: v.cursorFrame.midY)) == at.location)
        for c in ":set nu" { key(v, String(c), 0) }
        try await until("the command line") { v.panels.bar?.content.at.column == 7 }
        #expect(v.accessibilityValue() as? String == ":set nu")
        #expect(v.accessibilityLabel() == "Command line")
    }

    @Test func itsPictureIsThereOutOfSight() async throws {
        let (v, w, n) = try await editor(["before"])
        defer { n.stop(); w.close() }
        v.setVisible(false)
        let before = try #require(v.picture(scale: 1)?.dataProvider?.data as Data?)
        v.model.call("nvim_buf_set_lines", 0, 0, -1, false, ["something else"]); try await drawn(v.model)
        let after = try #require(v.picture(scale: 1))
        #expect((after.width, after.height) == (Int(v.bounds.width), Int(v.bounds.height)))
        #expect(after.dataProvider?.data as Data? != before)
        #expect(!v.isVisible)
    }

    /// Someone who looked on for a moment is no reason to give it up.
    @Test func aQuestionIsStillAskedOnceOthersHaveGone() async throws {
        let (v, w, n) = try await editor(["one"])
        defer { n.stop(); w.close() }
        let m = v.model
        var why: String?
        m.onEnd = { why = $0 }
        m.input(":confirm quit<CR>")
        try await until("a question") { v.panels.bar?.choices.isEmpty == false }
        m.hear(.viewers(1)); m.hear(.viewers(0))
        try await Task.sleep(for: .milliseconds(300))
        #expect(why == nil)
        m.input("c")
        try await until("its windows") { m.isShared == false && m.screen.stack.count > 1 }
        #expect(try await ask(m, "return vim.fn.getline(1)").text == "one" && why == nil)
    }

    /// Return goes past the messages of 0.10 and 0.11, and never into the text.
    @Test func noReturnIsLeftOver() async throws {
        let (v, w, n) = try await editor(["one", "two"])
        defer { n.stop(); w.close() }
        let m = v.model
        for _ in 0..<8 {
            m.input(":echo 1 | echo 2<CR>"); m.input("ix<BS>")
            try await drawn(m)
            m.input("<Esc>")
            try await drawn(m)
        }
        #expect(try await ask(m, "return vim.api.nvim_buf_get_lines(0, 0, -1, false)").list.map(\.text) == ["one", "two"])
    }

    @Test func whatGoesWrongIsSaid() async throws {
        let (v, w, n) = try await editor(["one"])
        defer { n.stop(); w.close() }
        let m = v.model
        func said() -> String { m.screen.notes.map(\.message.text.plain).joined(separator: "\n") }
        _ = try await ask(m, "vim.cmd('silent file /nowhere/at/all.txt')")
        key(v, "s", 1, .command)
        try await until("why it isn't saved") { said().contains("E212") }
        // A buffer that a plugin writes is saved by that.
        _ = try await ask(m, """
        vim.cmd('silent file mine://x') vim.bo.buftype = 'acwrite'
        vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = 0, callback = function() vim.g.wrote = 1 vim.bo.modified = false end })
        """)
        key(v, "s", 1, .command)
        try await drawn(m)
        #expect(try await ask(m, "return vim.g.wrote").integer == 1)
        // As on a keyboard of another script, whose key has a letter of its own.
        #expect(!v.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                                               characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40)!))
    }

    /// The key that ends an accent or a word of an input method does what it
    /// does after that.
    @Test func theKeyThatEndsMarkedTextCounts() async throws {
        let (v, w, n) = try await editor()
        defer { n.stop(); w.close() }
        let m = v.model
        key(v, "i", 34)
        v.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let back = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        // What the input method does with it.
        v.isTyping = true; v.ending = back
        v.insertText("´", replacementRange: NSRange(location: NSNotFound, length: 0))
        v.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        v.isTyping = false
        // Nor does one come from anywhere else.
        v.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await drawn(m)
        #expect(try await ask(m, "return vim.api.nvim_buf_get_lines(0, 0, -1, false)").list.map(\.text) == ["´", ""])
    }

    /// Two windows on the same Neovim: each has what it needs until it goes.
    @Test func ofTwoOneCanGo() async throws {
        let (v, w, n) = try await editor(["one"])
        defer { n.stop(); w.close() }
        let m = v.model, other = 9999
        _ = try await ask(m, "vim.cmd('tabnew')")
        _ = try await ask(m, "(function(...) \(EditorScript.join) end)(\(other), true, false, 1)")
        #expect(try await ask(m, "return vim.o.mousescroll").text == "ver:1,hor:1")
        #expect(try await ask(m, EditorScript.call("selected", other)) == .null)
        _ = try await ask(m, "ContermXViews[\(other)].leave()")
        try await drawn(m)
        #expect(try await ask(m, "return vim.o.mousescroll .. vim.o.cmdheight").text == "ver:1,hor:10")
        key(v, "a", 0, .command)
        try await drawn(m)
        #expect(try await ask(m, "return vim.api.nvim_get_mode().mode").text == "V")
        // The last one gives back what it took, in every tab page.
        m.input("<Esc>")
        _ = try await ask(m, "vim.o.cmdheight = 2")
        m.hear(.viewers(1))
        try await drawn(m); try await drawn(m)
        #expect(try await ask(m, "return vim.o.mousescroll .. vim.o.cmdheight").text == "ver:3,hor:62")
        #expect(try await ask(m, "vim.cmd('tabnext') return vim.o.cmdheight").integer == 2)
    }

    /// Answers as a Neovim that waits for a key after its start.
    @MainActor private final class Waiting: @MainActor EditorWire {
        let model: EditorModel, saysBlocking: Bool, mode: String
        var minor = 11, keys: [String] = [], isAttached = false, words = NvimWire.Reader()
        init(_ m: EditorModel, mode: String, saysBlocking: Bool) { model = m; self.mode = mode; self.saysBlocking = saysBlocking }
        func send(_ d: Data) {
            for s in (try? words.push(d)) ?? [] {
                switch s {
                case .question(let n, let what, let a):
                    var r = NvimValue.null
                    switch what {
                    case "nvim_get_mode": r = .map(["mode": .text(keys.isEmpty ? mode : "n"), "blocking": .flag(keys.isEmpty && saysBlocking)])
                    case "nvim_exec2" where a[0].text == "messages": r = .map(["output": "E5113: it is broken"])
                    case "nvim_exec_lua" where a[0].text == EditorScript.room: r = .map(["minor": .integer(minor), "line": 1, "tabs": 0])
                    case "nvim_ui_attach": isAttached = true
                    default: break
                    }
                    model.hear(.said([.answer(n, .success(r))]))
                case .notice("nvim_input", let a): keys.append(a[0].text ?? "")
                default: break
                }
            }
        }
        func typed() {}
        func resize(_ s: Cx.Size) {}
        func stop() {}
    }
    @Test(arguments: [true, false]) func aMistakeAtTheStartIsShown(saysBlocking: Bool) async throws {
        let m = EditorModel(), wire = Waiting(m, mode: "r", saysBlocking: saysBlocking)
        m.link = wire
        m.hear(.joined); m.hear(.viewers(0))
        try await until("it goes on") { !m.screen.notes.isEmpty }
        #expect(wire.keys == ["<CR>"])
        #expect(wire.isAttached)
        #expect(m.screen.notes.map(\.message.text.plain) == ["E5113: it is broken"])
    }
    /// It says so before anything has been taken away from the terminal.
    @Test func anOldOneIsLeftToItsTerminal() async throws {
        let m = EditorModel(), wire = Waiting(m, mode: "n", saysBlocking: false)
        var why: String?
        m.onEnd = { why = $0 }
        wire.minor = 9
        m.link = wire
        m.hear(.joined); m.hear(.viewers(0))
        #expect(why != nil && !wire.isAttached)
    }
    /// Its answers may never come; the next connection asks anew.
    @Test func aConnectionLostWhileItJoinsIsNoEnd() async throws {
        final class Lost: @MainActor EditorWire { func send(_ d: Data) {}; func typed() {}; func resize(_ s: Cx.Size) {}; func stop() {} }
        let m = EditorModel(), lost = Lost()
        var why: String?
        m.onEnd = { why = $0 }
        m.link = lost
        m.hear(.joined); m.hear(.viewers(0)); m.hear(.lost)
        let wire = Waiting(m, mode: "n", saysBlocking: false)
        m.link = wire
        m.hear(.joined); m.hear(.viewers(0))
        try await until("it joins") { wire.isAttached }
        #expect(why == nil)
    }
    @Test func aQuestionAtTheStartIsTheTerminals() async throws {
        let m = EditorModel(), wire = Waiting(m, mode: "r?", saysBlocking: true)
        var why: String?
        m.onEnd = { why = $0 }
        m.link = wire
        m.hear(.joined); m.hear(.viewers(0))
        #expect(why != nil)
        #expect(wire.keys.isEmpty && !wire.isAttached)
    }

    @Test func whatAnotherMachineCopiesComesHere() async throws {
        let (v, w, n) = try await editor(["one", "two"], isAway: true)
        defer { n.stop(); w.close() }
        let m = v.model
        var had: [String] = []
        m.onCopy = { had.append($0) }
        // It has a clipboard of its own, and this test leaves the real one alone.
        _ = try await ask(m, "vim.g.clipboard = { name = 'none', copy = { ['+'] = function() end, ['*'] = function() end }, paste = { ['+'] = function() return {} end, ['*'] = function() return {} end } }")
        m.input("yy\"+yy\"ayyj\"+yiw")
        try await drawn(m)
        #expect(had == ["one\n", "two"])
        _ = try await ask(m, "vim.o.clipboard = 'unnamedplus'")
        m.input("dd")
        try await drawn(m)
        #expect(had.last == "two\n" && had.count == 3)
    }
    @Test func hereItCopiesByItself() async throws {
        let (v, w, n) = try await editor(["one"])
        defer { n.stop(); w.close() }
        #expect(try await ask(v.model, "return #vim.api.nvim_get_autocmds({ event = 'TextYankPost' })").integer == 0)
    }

    /// Or what lies over everything to dim it would have a frame around it.
    @Test func whatCoversAllReachesTheEdge() async throws {
        let (v, w, n) = try await editor(["one", "two"])
        defer { n.stop(); w.close() }
        let m = v.model
        #expect(v.grids.values.allSatisfy { $0.rim.path == nil })
        let id = try await ask(m, """
        vim.api.nvim_set_hl(0, 'Dim', { bg = '#000000' })
        local w = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, { relative = 'editor', row = 0, col = 0, width = vim.o.columns, height = vim.o.lines, style = 'minimal' })
        vim.wo[w].winhighlight = 'Normal:Dim'
        vim.wo[w].winblend = 60
        return w
        """).integer
        try await drawn(m)
        let grid = try #require(m.screen.grids.first { $0.value.window == id }?.key), l = try #require(v.grids[grid])
        let whole = try #require(l.rim.path).boundingBox.offsetBy(dx: l.layer.frame.minX, dy: l.layer.frame.minY)
        #expect(whole == v.bounds && abs((l.rim.fillColor?.alpha ?? 0) - 0.4) < 0.01)
        try picture(v, "dimmed")
        // A line that is marked is no ground.
        _ = try await ask(m, "vim.api.nvim_win_close(\(id ?? 0), true) vim.wo.cursorline = true vim.api.nvim_set_hl(0, 'CursorLine', { bg = '#404040' })")
        try await drawn(m)
        #expect(v.grids.values.allSatisfy { $0.rim.path == nil })
    }

    @Test func aSpringNeverGoesPast() {
        var s = EditorSpring(0)
        s.target = 10
        var last = 0.0
        for _ in 0..<200 { s.step(1.0 / 120, 26); #expect(s.value >= last && s.value <= 10); last = s.value }
        #expect(s.isSettled)
        // Sent back on its way it turns without a jump.
        s.target = 0
        for _ in 0..<5 { s.step(1.0 / 120, 26) }
        let turned = s.value
        s.target = 10
        s.step(1.0 / 120, 26)
        #expect(abs(s.value - turned) < 1)
    }
}
