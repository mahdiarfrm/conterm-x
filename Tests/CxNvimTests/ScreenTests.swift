@testable import CxNvim
import Testing

@Suite struct ScreenTests {
    private func screen(_ columns: Int, _ rows: Int, grid: Int = 2) -> NvimScreen {
        let s = NvimScreen()
        s.apply(.resize(grid: 1, columns: columns, rows: rows))
        s.apply(.resize(grid: grid, columns: columns, rows: rows))
        s.apply(.window(grid: grid, id: 1000, row: 0, column: 0, columns: columns, rows: rows))
        for r in 0..<rows { write(s, r, "\(r)", grid: grid) }
        s.apply(.flush)
        _ = s.take()
        return s
    }
    private func write(_ s: NvimScreen, _ row: Int, _ text: String, grid: Int = 2) {
        s.apply(.line(grid: grid, row: row, column: 0, text.map { .init(text: String($0), style: 0, count: 1) }))
    }
    private func firsts(_ s: NvimScreen, _ id: Int = 2) -> String { s.grids[id]!.rows.map { $0.cells[0].text }.joined() }

    @Test func aLineIsWrittenInRuns() {
        let s = screen(6, 1)
        s.apply(.line(grid: 2, row: 0, column: 1, [.init(text: "a", style: 3, count: 3), .init(text: "漢", style: 4, count: 1), .init(text: "", style: 4, count: 1), .init(text: "x", style: 0, count: 9)]))
        #expect(s.grids[2]!.text == ["0aaa漢"])
        #expect(s.grids[2]!.rows[0].cells.map(\.style) == [0, 3, 3, 3, 4, 4])
    }

    /// Only what has changed is drawn again: scrolled rows are the same ones.
    @Test func scrolledRowsAreTheSame() {
        let s = screen(4, 5), before = s.grids[2]!.rows.map(\.stamp)
        s.apply(.scroll(grid: 2, top: 0, bottom: 5, left: 0, right: 4, rows: 2))
        write(s, 3, "a"); write(s, 4, "b")
        s.apply(.viewport(grid: 2, top: 2, bottom: 7, line: 2, lines: 50, moved: 2))
        #expect(s.take() == nil)
        s.apply(.flush)
        #expect(s.take()?.contains(.rows) == true)
        #expect(firsts(s) == "234ab")
        #expect(Array(s.grids[2]!.rows.map(\.stamp).prefix(3)) == Array(before.suffix(3)))
        #expect(s.grids[2]!.scrolled == 2)
        s.apply(.scroll(grid: 2, top: 0, bottom: 5, left: 0, right: 4, rows: -1))
        s.apply(.flush)
        #expect(firsts(s) == " 234a" && s.grids[2]!.scrolled == 1)
    }

    /// A line taken out moves what is below it. The window stays where it is.
    @Test func aPartThatScrollsIsNoScrolling() {
        let s = screen(4, 5)
        s.apply(.scroll(grid: 2, top: 1, bottom: 5, left: 0, right: 4, rows: 1))
        s.apply(.flush)
        #expect(firsts(s) == "0234 " && s.grids[2]!.scrolled == 0)
        // Of some of its columns, as with two windows in one grid.
        s.apply(.scroll(grid: 2, top: 0, bottom: 5, left: 1, right: 4, rows: 1))
        #expect(firsts(s) == "0234 ")
    }

    @Test func whatDoesNotScrollStays() {
        let s = screen(4, 6)
        s.apply(.margins(grid: 2, top: 1, bottom: 1))
        s.apply(.scroll(grid: 2, top: 1, bottom: 5, left: 0, right: 4, rows: 1))
        s.apply(.flush)
        #expect(firsts(s) == "0234 5" && s.grids[2]!.scrolled == 1 && s.grids[2]!.body == 1..<5)
    }

    /// Far away it is drawn anew, and has still gone there.
    @Test func farIsAPageAway() {
        let s = screen(4, 5)
        s.apply(.viewport(grid: 2, top: 0, bottom: 5, line: 0, lines: 900, moved: 0))
        s.apply(.flush); _ = s.take()
        let before = s.grids[2]!.rows.map(\.stamp)
        s.apply(.viewport(grid: 2, top: 700, bottom: 705, line: 700, lines: 900, moved: 700))
        s.apply(.flush)
        #expect(s.grids[2]!.scrolled == 5)
        #expect(Set(before).isDisjoint(with: s.grids[2]!.rows.map(\.stamp)))
        // Another file is no way at all.
        s.apply(.viewport(grid: 2, top: 0, bottom: 5, line: 0, lines: 12, moved: -700))
        s.apply(.flush)
        #expect(s.grids[2]!.scrolled == 5)
    }

    @Test func floatsStandWhereTheirCornerIs() {
        let s = screen(40, 20)
        s.apply(.window(grid: 2, id: 1000, row: 1, column: 5, columns: 35, rows: 19))
        s.apply(.resize(grid: 3, columns: 10, rows: 4))
        func at(_ c: NvimEvent.Corner, _ row: Double, _ column: Double) -> [Int] {
            s.apply(.float(grid: 3, id: 1001, c, on: 2, row: row, column: column, takesMouse: true, level: 50, screen: nil))
            let o = s.origin(of: 3)
            return [Int(o.row), Int(o.column)]
        }
        #expect(at(.topLeft, 2, 3) == [3, 8])
        #expect(at(.bottomRight, 10, 20) == [7, 15])
        #expect(at(.topRight, 0, 0) == [1, 0])
        // It would hang over the edge.
        #expect(at(.topLeft, 18, 34) == [16, 30])
        #expect(s.stack == [1, 2, 3])
        #expect(s.hit(row: 17, column: 31).map { [$0.grid, $0.row, $0.column] } == [3, 1, 1])
        #expect(s.hit(row: 2, column: 6).map { [$0.grid, $0.row, $0.column] } == [2, 1, 1])
    }

    /// As lines, with what stands in front of something else in its place.
    @Test func allOfItAsText() {
        let s = screen(12, 3)
        write(s, 0, "0123456789  "); write(s, 1, "            "); write(s, 2, "end         ")
        s.apply(.resize(grid: 3, columns: 3, rows: 1))
        write(s, 0, "abc", grid: 3)
        s.apply(.float(grid: 3, id: 1001, .topLeft, on: 1, row: 0, column: 4, takesMouse: true, level: 50, screen: nil))
        #expect(s.text == "0123abc789\n\nend")
    }

    @Test func theCommandLine() {
        let s = screen(10, 2)
        func line(_ t: String, _ level: Int) -> NvimEvent { .commandLine(NvimCommandLine([[[0, .text(t)]], .integer(t.count), ":", "", 0, .integer(level)])) }
        s.apply(line("e a", 1)); s.apply(line("1+1", 2))
        #expect(s.commandLines.map(\.text.plain) == ["e a", "1+1"])
        s.apply(.commandCursor(1, level: 2))
        #expect(s.commandLines.last?.cursor == 1)
        s.apply(.commandEnd(level: 2))
        #expect(s.commandLines.map(\.text.plain) == ["e a"])
        s.apply(line("e ab", 1))
        #expect(s.commandLines.map(\.text.plain) == ["e ab"])
    }

    /// Neovim leaves it to its viewer which messages belong together, and when
    /// they have been seen.
    @Test func messages() {
        var now = 100.0
        let s = NvimScreen { now }
        func say(_ t: String, _ kind: String = "echo", id: NvimValue = .null, replaces: Bool = false, continues: Bool = false) {
            s.apply(.message(NvimMessage([.text(kind), [[0, .text(t)]], .flag(replaces), false, .flag(continues), id])))
        }
        var seen: [String] { s.notes.map(\.message.text.plain) }
        say("one"); say("two"); say("three", replaces: true); say("!", continues: true); say("")
        #expect(seen == ["one", "three!"])
        // After a key it begins anew.
        s.read()
        #expect(seen == ["one", "three!"] && s.isRead)
        say("four")
        #expect(seen == ["four"] && !s.isRead)
        // So it does for what comes by itself a while later, but not for what a
        // program prints slowly.
        now += 5
        say("five")
        #expect(seen == ["five"])
        now += 5
        say("a", "shell_out"); now += 5; say("b", "shell_out")
        #expect(seen == ["five", "a", "b"])
        // The same one again, with more in it.
        s.read()
        say("w", "bufwrite", id: "f"); say("other"); say("written", "bufwrite", id: "f")
        #expect(seen == ["written", "other"])
        say("", "empty")
        #expect(seen.isEmpty)
        // What is held up by them goes on without taking them away.
        say("x"); say("y"); say("Press ENTER", "return_prompt")
        s.apply(.flush)
        #expect(s.take()?.contains(.held) == true)
        s.apply(.messagesGone)
        #expect(seen == ["x", "y"])
        s.apply(.messagesGone)
        #expect(seen.isEmpty)
        s.apply(.history([NvimMessage(kind: "echo", text: NvimText([[0, "old"]])), NvimMessage(kind: "emsg", text: NvimText([[0, "older"]]))]))
        #expect(seen == ["old", "older"])
    }

    /// 0.10 writes the answers under the question, and says no more of it.
    @Test func aQuestionInOneText() {
        let s = NvimScreen { 0 }
        s.apply(.message(NvimMessage(["confirm", [[10, "\nSave changes?\n[Y]es, "], [10, "(N)o: "]], false])))
        s.apply(.flush)
        #expect(s.take()?.contains(.asked) == true)
        #expect(s.notes.map(\.message.text.plain) == ["\nSave changes?\n"] && s.commandLines.map(\.prompt) == ["[Y]es, (N)o: "])
        s.answered()
        #expect(s.notes.isEmpty && s.commandLines.isEmpty)
        s.apply(.message(NvimMessage(["confirm", [[10, "Save changes?"]], false, false])))
        #expect(s.notes.count == 1 && s.commandLines.isEmpty)
    }

    /// A stream that says nonsense brings nothing down.
    @Test func nonsenseIsLeftOut() {
        let s = screen(4, 3)
        s.apply(.line(grid: 9, row: 0, column: 0, [.init(text: "x", style: 0, count: 1)]))
        s.apply(.line(grid: 2, row: 7, column: -2, [.init(text: "x", style: 0, count: 1)]))
        s.apply(.line(grid: 2, row: 0, column: 3, [.init(text: "x", style: 0, count: .max)]))
        s.apply(.scroll(grid: 2, top: 2, bottom: 1, left: 0, right: 4, rows: 1))
        s.apply(.scroll(grid: 2, top: 0, bottom: 3, left: 0, right: 4, rows: 99))
        s.apply(.scroll(grid: 2, top: 0, bottom: 3, left: 0, right: 40, rows: 1))
        s.apply(.resize(grid: 2, columns: -1, rows: 1 << 40))
        s.apply(.margins(grid: 2, top: 50, bottom: 50))
        s.apply(.float(grid: 5, id: 1, .topLeft, on: 5, row: 0, column: 0, takesMouse: true, level: 1, screen: nil))
        s.apply(.flush)
        _ = s.origin(of: 5); _ = s.stack; _ = s.hit(row: 0, column: 0)
        #expect(s.grids[2]!.body.isEmpty && s.grids[2]!.columns == 4)
    }

    /// Every event there is, with the largest numbers and the wrong kinds.
    @Test func nothingItSaysIsTooMuch() {
        struct Same: RandomNumberGenerator {
            var x: UInt64 = 0x9E37_79B9_7F4A_7C15
            mutating func next() -> UInt64 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x }
        }
        let names = ["grid_line", "grid_scroll", "grid_cursor_goto", "grid_resize", "grid_clear", "grid_destroy", "hl_attr_define", "default_colors_set",
                     "win_viewport", "win_viewport_margins", "win_pos", "win_float_pos", "msg_set_pos", "win_hide", "win_close", "mode_info_set", "mode_change",
                     "option_set", "cmdline_show", "cmdline_pos", "cmdline_hide", "popupmenu_show", "popupmenu_select", "msg_show", "msg_clear", "tabline_update", "flush"]
        let numbers: [NvimValue] = [0, 1, 2, 3, 5, -1, 40, 9999, .integer(.max), .integer(.min), .integer(1 << 40)]
        let others: [NvimValue] = [.null, .number(.nan), .number(.infinity), .number(-1e300), "NW", "SE", .flag(true)]
        var g = Same()
        let s = screen(20, 8)
        for i in 0..<20_000 {
            let name = names.randomElement(using: &g)!
            let all = (0..<12).map { k -> NvimValue in
                if name == "grid_line", k == 3 { return .list([.list(["x", 0, numbers.randomElement(using: &g)!]), .list(["y"])]) }
                return Int.random(in: 0..<8, using: &g) == 0 ? others.randomElement(using: &g)! : numbers.randomElement(using: &g)!
            }
            NvimEvent.read(.list([.text(name), .list(all)])) { s.apply($0) }
            guard i % 40 == 0 else { continue }
            for id in s.stack { _ = s.origin(of: id) }
            _ = s.text; _ = s.hit(row: 3, column: 3); _ = s.take()
        }
        #expect(s.grids[1] != nil)
    }
    @Test func itsMemoryHasAnEnd() {
        let s = NvimScreen()
        for id in 1...40 { s.apply(.resize(grid: id, columns: 4000, rows: 200)) }
        #expect(s.grids.count == 5)
        for id in 0..<5000 { s.apply(.margins(grid: id, top: 0, bottom: 0)) }
        #expect(s.grids.count == 2000)
    }
    /// What is printed without end is there from its last line but so many.
    @Test func ofLongOutputTheEndIsKept() {
        let s = NvimScreen { 0 }
        for i in 0..<30_000 { s.apply(.message(NvimMessage(kind: "echo", text: NvimText(plain: "line \(i)")))) }
        #expect(s.notes.last?.message.text.plain == "line 29999" && s.notes.count > 10_000 && s.notes.count < 28_000 && s.hasMoreNotes)
        s.read()
        let long = (0..<60_000).map { "\($0)" }.joined(separator: "\n")
        s.apply(.message(NvimMessage(kind: "echo", text: NvimText(plain: long))))
        #expect(s.hasMoreNotes && s.notes.count == 1)
        let kept = s.notes[0].message.text.plain
        #expect(kept.hasSuffix("\n59999") && kept.utf8.count <= 1 << 18 && kept.split(separator: "\n").first?.count == 5)
        s.read()
        s.apply(.message(NvimMessage(kind: "echo", text: NvimText(plain: "short"))))
        #expect(!s.hasMoreNotes)
    }
    /// A key that was typed ahead has gone past them already.
    @Test func whatIsNoLongerHeldNeedsNoKey() {
        let s = NvimScreen { 0 }
        for e: NvimEvent in [.message(NvimMessage(kind: "return_prompt", text: NvimText(plain: "Press ENTER"))), .messagesGone, .flush] { s.apply(e) }
        #expect(s.take()?.contains(.held) == false)
    }
}
