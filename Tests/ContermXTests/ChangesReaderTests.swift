@testable import ContermX
import CxCore
import Foundation
import Testing

/// Going through the changes that a block shows, and saying something about them.
@MainActor @Suite struct ChangesReaderTests {
    private static let text = "@@ -1,3 +1,4 @@\n one\n-two\n+2\n+2b\n three\n@@ -10,2 +11,3 @@ func b()\n ten\n+new\n eleven\n"
    private func part(_ text: String = text, _ notes: [BlockView.Note] = []) -> BlockView.Part {
        var p = BlockView.Part(.changes, text: text)
        p.call = .init("comment", .object(["path": .text("a.txt")])); p.into = "text"; p.at = "line"; p.was = "was"
        p.notes = notes
        return p
    }
    private func reader() -> ChangesReader {
        let r = ChangesReader()
        r.take(part(), of: "a.txt")
        return r
    }
    private func line(_ r: ChangesReader) -> String? { r.at.map { r.changes.lines[$0].text } }

    @Test func fromChangeToChange() {
        let r = reader()
        #expect(!r.isInside && r.at == nil)
        r.enter()
        #expect(r.isInside && line(r) == "two")
        #expect(r.toChange(forward: true) && line(r) == "new")
        #expect(!r.toChange(forward: true) && line(r) == "new")
        #expect(r.toChange(forward: false) && line(r) == "two")
        r.move(by: 3); #expect(line(r) == "three")
        // Over what isn't shown.
        r.move(by: 1); #expect(line(r) == "ten")
        r.move(by: 100); #expect(line(r) == "eleven")
        r.move(by: -100); #expect(line(r) == "one")
        r.leave()
        #expect(!r.isInside && r.at == nil)
    }

    @Test func theNextFileGoesOnWhereTheLastOneEnded() {
        let r = reader()
        r.enter()
        r.take(part("@@ -0,0 +1 @@\n+other\n"), of: "b.txt")
        #expect(line(r) == "other")
        r.comesFromBelow = true
        r.take(part(), of: "a.txt")
        #expect(line(r) == "new")
        // One without lines is passed through, and no reason to leave.
        r.take(nil, of: "c.png")
        #expect(r.isInside && r.at == nil && !r.toChange(forward: true))
        r.take(nil, of: nil)
        #expect(!r.isInside)
    }

    @Test func aLineIsFollowedWhileItIsWrittenAbout() {
        let r = reader()
        r.begin(at: 2)
        r.type("Why 2?")
        #expect(line(r) == "2" && r.writing?.about == .line(2))
        // Two lines more before it.
        r.take(part("@@ -1,3 +1,6 @@\n+x\n+y\n one\n-two\n+2\n+2b\n three\n"), of: "a.txt")
        #expect(r.writing?.about == .line(4) && r.changes.lines[4].text == "2" && r.writing?.text == "Why 2?")
        // It is gone; what was typed isn't.
        r.take(part("@@ -1,3 +1,4 @@\n one\n-two\n+II\n three\n"), of: "a.txt")
        #expect(r.writing?.text == "Why 2?")
    }

    @Test func aDraftWaitsWithItsFile() {
        let r = reader()
        r.begin(at: 2)
        r.type("Half a sent")
        r.take(part("@@ -0,0 +1 @@\n+other\n"), of: "b.txt")
        #expect(r.writing == nil)
        r.take(part(), of: "a.txt")
        #expect(r.writing?.text == "Half a sent" && r.writing?.about == .line(2))
    }

    @Test func notesAreBelowTheirLines() throws {
        func note(_ id: String, _ line: Int?, was: Bool? = nil) throws -> BlockView.Note {
            var o: [String: JSON] = ["id": .text(id), "text": .text("x")]
            if let line { o["line"] = .integer(line) }
            if let was { o["was"] = .flag(was) }
            return try JSONDecoder().decode(BlockView.Note.self, from: JSONEncoder().encode(JSON.object(o)))
        }
        let r = ChangesReader()
        r.take(try part(Self.text, [note("new", 2), note("old", 2, was: true), note("above", nil), note("between", 7), note("after", 90)]), of: "a.txt")
        func place(_ id: String) -> String? {
            r.notes.first { $0.value.contains { $0.id == id } }.map { $0.key < 0 ? "top" : r.changes.lines[$0.key].text }
        }
        #expect(place("new") == "2" && place("old") == "two" && place("above") == "top")
        #expect(place("between") == "func b()" && place("after") == "eleven")
        let gap = try #require(r.changes.lines.first { $0.kind == .gap })
        let between = try note("between", 7), new = try note("new", 2)
        #expect(!r.changes.isAtItsLine(between, below: gap.id) && r.changes.isAtItsLine(new, below: 2))
    }

    @Test func whatIsSaidGetsToTheBlock() async throws {
        let r = reader()
        var said: [BlockView.Call] = [], isRefused = true
        r.send = { said.append($0); return !isRefused }
        func finish() async { r.finish(); for _ in 0..<100 where r.writing?.isSending == true { await Task.yield() } }
        r.begin(at: 1)
        r.type("  Why?\n")
        await finish()
        #expect(said.last == .init("comment", .object(["path": .text("a.txt"), "text": .text("Why?"), "line": .integer(2), "was": .flag(true)])))
        // Refused, it is still there to be sent again.
        #expect(r.writing?.text == "  Why?\n" && r.writing?.isSending == false)
        isRefused = false
        await finish()
        #expect(said.count == 2 && r.writing == nil)
        r.begin(at: 4)
        r.type(" ")
        await finish()
        #expect(said.count == 2 && r.writing == nil)
        // Nothing is said about lines that aren't shown.
        r.begin(at: 5)
        #expect(r.writing == nil)
    }
}
