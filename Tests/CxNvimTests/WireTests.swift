@testable import CxNvim
import Foundation
import Testing

@Suite struct WireTests {
    private static let some: NvimValue = [
        0, 127, 128, -1, -32, -33, 255, 256, 65_536, -70_000, .integer(.max), .integer(.min), 1.5, true, false, .null, "", "short",
        .text(String(repeating: "ä", count: 20)), .text(String(repeating: "x", count: 300)), .text(String(repeating: "y", count: 70_000)),
        ["a": 1, "b": ["c": [1, 2, 3]]], .list(Array(repeating: 7, count: 20)), .list(Array(repeating: "z", count: 70_000)), [:], [],
    ]
    private func packed(_ v: NvimValue) -> Data { var d = Data(); MessagePack.encode(v, into: &d); return d }

    @Test func whatIsPackedIsUnpacked() throws {
        var p = MessagePack.Parser()
        p.push(packed(Self.some) + packed(5))
        #expect(try p.next() == Self.some)
        #expect(try p.next() == 5)
        #expect(try p.next() == nil)
    }

    /// The socket cuts where it wants.
    @Test(arguments: [1, 2, 3, 7, 1000]) func piecesOfAnySize(size: Int) throws {
        let small: NvimValue = [1, "two", ["three": [4, .text(String(repeating: "5", count: 400))]], 6.5, -7]
        let all = packed(small) + packed(small) + packed(small)
        var p = MessagePack.Parser(), got: [NvimValue] = []
        for i in stride(from: 0, to: all.count, by: size) {
            p.push(all[i..<min(i + size, all.count)])
            while let v = try p.next() { got.append(v) }
        }
        #expect(got == [small, small, small])
    }

    /// Numbers and texts in the forms that this side never writes.
    @Test func formsOfOthers() throws {
        var p = MessagePack.Parser()
        p.push(Data([0x9A, 0xCC, 200, 0xCD, 1, 0, 0xCE, 0, 1, 0, 0, 0xD0, 0x80, 0xD1, 0xFF, 0x00, 0xCA, 0x3F, 0xC0, 0, 0,
                     0xC4, 2, 0x68, 0x69, 0xD4, 1, 5, 0xD5, 0, 0xCC, 200, 0xC7, 3, 1, 0xCD, 3, 0xE8]))
        #expect(try p.next() == [200, 256, 65_536, -128, -256, 1.5, "hi", .handle(5), .handle(200), .handle(1000)])
    }

    @Test func whatIsNoMessageIsRefused() throws {
        #expect(throws: (any Error).self) { var p = MessagePack.Parser(); p.push(Data([0xC1])); _ = try p.next() }
        // Lists in lists without end.
        #expect(throws: (any Error).self) { var p = MessagePack.Parser(); p.push(Data(repeating: 0x91, count: 100_000) + [0]); _ = try p.next() }
        #expect(throws: (any Error).self) { var r = NvimWire.Reader(); _ = try r.push(Data("HTTP/1.1 400 Bad Request\r\n".utf8)) }
        // It says that it is long and isn't there yet, which costs nothing.
        var p = MessagePack.Parser()
        p.push(Data([0xDD, 0xFF, 0xFF, 0xFF, 0xFF, 1, 2]))
        #expect(try p.next() == nil)
    }

    @Test func answersAndErrors() throws {
        var r = NvimWire.Reader()
        let said = try r.push(packed([1, 4, .null, "fine"]) + packed([1, 5, [0, "E37: No write since last change"], .null]) + packed([2, "redraw", [["flush", []], ["bell", [], []]]]))
        guard said.count == 3, case .answer(4, .success("fine")) = said[0], case .answer(5, .failure(let e)) = said[1], case .events(let all) = said[2] else {
            Issue.record("\(said)"); return
        }
        #expect(e.description == "E37: No write since last change")
        #expect(all.count == 3)
    }

    @Test func keys() {
        #expect(NvimKeys.typed("a", []) == "a")
        #expect(NvimKeys.typed("A", .shift) == "A")
        #expect(NvimKeys.typed("?", .shift) == "?")
        #expect(NvimKeys.typed("<", .shift) == "<lt>")
        #expect(NvimKeys.typed("r", .control) == "<C-r>")
        #expect(NvimKeys.typed("a", [.control, .shift]) == "<C-S-a>")
        #expect(NvimKeys.typed("<", .control) == "<C-lt>")
        #expect(NvimKeys.typed("/", [.command, .shift]) == "<D-/>")
        #expect(NvimKeys.typed(" ", .shift) == "<S-Space>")
        #expect(NvimKeys.named("Left", [.option, .shift]) == "<M-S-Left>")
        #expect(NvimKeys.text("a<b") == "a<lt>b")
        #expect(NvimKeys.Modifiers([.control, .shift]).letters == "CS")
    }
}
