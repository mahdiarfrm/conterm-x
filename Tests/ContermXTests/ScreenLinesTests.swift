import Foundation
import Testing
@testable import ContermX

struct ScreenLinesTests {
    private func lines(_ s: ScreenLines) -> [String] { s.ranges.indices.map { s.string(in: s.range(ofLine: $0))! } }

    @Test func everyRowIsALine() {
        let s = ScreenLines(rows: ["$ ls", "", "a  b", "", ""], flowing: "$ ls\n\na  b")
        #expect(s.text == "$ ls\n\na  b")
        #expect(lines(s) == ["$ ls\n", "\n", "a  b"])
        #expect(s.length == 10 && s.line(at: 0) == 0 && s.line(at: 5) == 1 && s.line(at: 10) == 2)
    }

    @Test func aWordOverTheEdgeStaysOne() {
        let s = ScreenLines(rows: ["hello wo", "rld", "end"], flowing: "hello world\nend")
        #expect(s.text == "hello world\nend")
        #expect(lines(s) == ["hello wo", "rld\n", "end"])
    }

    @Test func aSpaceAtTheEdgeCostsNoLine() {
        // A row by itself comes without the space it ends with.
        let s = ScreenLines(rows: ["one", "two", "  in"], flowing: "one two\n  in")
        #expect(lines(s) == ["one", "two\n", "  in"])
    }

    @Test func aScreenThatChangedMeanwhileIsReadByRow() {
        #expect(ScreenLines(rows: ["new", "text"], flowing: "old").text == "new\ntext")
    }

    @Test func theCursorHasAPlace() {
        // After a prompt's space, and on a row with nothing on it.
        let a = ScreenLines(rows: ["$", ""], flowing: "$", cursor: .init(row: 0, column: 2))
        #expect(a.text == "$ " && a.index(at: .init(row: 0, column: 2)) == 2)
        let b = ScreenLines(rows: ["x", "", "", ""], flowing: "x", cursor: .init(row: 2, column: 0))
        #expect(b.text == "x\n\n" && b.index(at: .init(row: 2, column: 0)) == 3 && b.line(at: 3) == 2)
    }

    @Test func wideAndCombinedCharactersKeepTheirCells() {
        let s = ScreenLines(rows: ["日本 e\u{301}x👩‍💻y"], flowing: "日本 e\u{301}x👩‍💻y")
        for i in [0, 1, 2, 3] { #expect(s.index(at: s.cell(at: i)) == i) }
        #expect(s.cell(at: 2).column == 4)
        // Both halves of a wide one are that one.
        #expect(s.index(at: .init(row: 0, column: 1)) == 0 && s.index(at: .init(row: 0, column: 2)) == 1)
        #expect(s.index(at: .init(row: 0, column: 99)) == s.length)
    }

    @Test func nothingIsOutOfBounds() {
        for s in [ScreenLines(rows: [], flowing: ""), ScreenLines(rows: ["ab"], flowing: "ab")] {
            #expect(s.string(in: NSRange(location: 0, length: 9)) == nil)
            #expect(s.string(in: NSRange(location: NSNotFound, length: 0)) == nil)
            #expect(s.range(ofLine: 7).location == NSNotFound && s.range(ofLine: -1).location == NSNotFound)
            _ = (s.line(at: -1), s.line(at: 99), s.cell(at: 99), s.index(at: .init(row: -1, column: 0)))
            #expect(s.index(at: .init(row: 9, column: 9)) == s.length)
        }
    }
}
