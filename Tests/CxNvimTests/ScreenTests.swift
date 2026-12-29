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

    @Test func messages() {
        let s = screen(10, 2)
        func say(_ t: String, replaces: Bool = false, continues: Bool = false) {
            var m = NvimMessage(kind: "echo", text: NvimText([[0, .text(t)]])); m.replaces = replaces; m.continues = continues
            s.apply(.message(m))
        }
        say("one"); say("two"); say("three", replaces: true); say("!", continues: true); say("")
        #expect(s.notes.map(\.message.text.plain) == ["one", "three!"])
        s.forget(note: s.notes[0].id)
        #expect(s.notes.map(\.message.text.plain) == ["three!"])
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
}
