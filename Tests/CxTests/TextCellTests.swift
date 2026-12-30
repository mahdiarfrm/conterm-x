import CxCore
import Foundation
import Testing

/// What programs that draw their own screen are built from.
@Suite struct TextCellTests {
    @Test func charactersHaveTheirWidth() {
        for (s, w) in [("a", 1), ("é", 1), ("e\u{301}", 1), ("日", 2), ("한", 2), ("ｱ", 1), ("Ａ", 2), ("👍", 2), ("👩‍👩‍👧", 2), ("🇩🇪", 2), ("❤️", 2), ("❤", 1),
                       ("→", 1), ("│", 1), ("…", 1), ("日本語 ok", 9), ("", 0)] {
            #expect(TextCells.width(s) == w, "\(s)")
        }
    }

    @Test func nothingDrawnIsASequence() {
        var c = Canvas(cols: 40, rows: 1)
        c.put("a\u{1b}[31mb\u{9b}2J\u{7f}\r\n\u{7}\u{202e}c", x: 0, y: 0, limit: 40, style: .init())
        let row = c.lines[0]
        #expect(row.hasPrefix("a␛[31mb\u{FFFD}2J␡␍␊␇\u{FFFD}c"), "\(row)")
        #expect(!row.unicodeScalars.contains { $0.value < 0x20 || (0x7F..<0xA0).contains($0.value) || $0.value == 0x202E })
        var t = Canvas(cols: 12, rows: 1)
        t.put("ab\tc", x: 0, y: 0, limit: 12, style: .init())
        #expect(t.lines[0] == "ab      c   ")
    }

    @Test func wideCharactersAreNeverHalved() {
        var c = Canvas(cols: 5, rows: 1)
        #expect(c.put("日本語", x: 0, y: 0, limit: 9, style: .init()) == 4)
        #expect(c.lines == ["日本 "])
        c.put("x", x: 1, y: 0, limit: 1, style: .init())
        #expect(c.lines == [" x本 "])
        c.put("y", x: 2, y: 0, limit: 1, style: .init())
        #expect(c.lines == [" xy  "])
    }

    @Test func writesOnlyWhatChanged() {
        var red = CellStyle()
        red.fg = 1; red.bold = true
        var a = Canvas(cols: 10, rows: 2)
        a.put("hello", x: 0, y: 0, limit: 10, style: .init())
        a.put("there", x: 0, y: 1, limit: 10, style: red)
        #expect(a.changes(from: nil).contains("\u{1b}[2J"))
        #expect(a.changes(from: a) == "")
        var b = a
        b.put("w", x: 1, y: 1, limit: 1, style: red)
        #expect(b.changes(from: a) == "\u{1b}[?2026h\u{1b}[2;2H\u{1b}[0;1;31mw\u{1b}[0m\u{1b}[?2026l")
        // Another size starts over.
        #expect(Canvas(cols: 9, rows: 2).changes(from: a).contains("\u{1b}[2J"))
        #expect(CellStyle.color("bright-blue") == .some(12))
        #expect(CellStyle.color("default") == .some(nil))
        #expect(CellStyle.color("mauve") == nil)
    }

    @Test func readsKeysAndTheMouse() {
        func read(_ s: String) -> [TerminalInput.Event] {
            var i = TerminalInput()
            let whole = i.push(Array(s.utf8)) + i.settle()
            // The same, however it is cut.
            var j = TerminalInput(), parts: [TerminalInput.Event] = []
            for b in s.utf8 { parts += j.push([b]) }
            #expect(parts + j.settle() == whole, "\(s.debugDescription)")
            return whole
        }
        func keys(_ s: String) -> [String] { read(s).compactMap { if case .key(let k) = $0 { k } else { nil } } }
        #expect(keys("aé日 \r\t\u{7f}\u{3}\u{0}") == ["a", "é", "日", "space", "enter", "tab", "backspace", "ctrl-c", "ctrl-space"])
        #expect(keys("\u{1b}[A\u{1b}OB\u{1b}[5~\u{1b}[1;5C\u{1b}[3;2~\u{1b}[Z\u{1b}OP\u{1b}x")
            == ["up", "down", "pageup", "ctrl-right", "shift-delete", "shift-tab", "f1", "alt-x"])
        #expect(keys("\u{1b}") == ["esc"])
        #expect(read("\u{1b}[<0;3;5M\u{1b}[<0;3;5m\u{1b}[<65;1;1M\u{1b}[<2;9;1M")
            == [.click(x: 2, y: 4, button: "left"), .wheel(x: 0, y: 0, up: false), .click(x: 8, y: 0, button: "right")])
        #expect(read("\u{1b}[200~a\u{1b}[Ab\nc\u{1b}[201~d") == [.paste("a\u{1b}[Ab\nc"), .key("d")])
        // Unknown ones are nothing, not text.
        #expect(read("\u{1b}[99;5u\u{1b}[97u\u{1b}[?1;2cz") == [.key("ctrl-c"), .key("a"), .key("z")])
    }
}
