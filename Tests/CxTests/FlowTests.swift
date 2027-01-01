import Foundation
import Testing
@testable import CxCore

@Suite struct FlowTests {
    private func isWhole(_ parts: String...) -> Bool {
        var f = Flow()
        for p in parts { f.push(Data(p.utf8)) }
        return f.isWhole
    }

    @Test func knowsWhatHasBegun() {
        #expect(isWhole() && isWhole("text\r\n") && isWhole("\u{1b}[31mred\u{1b}[0m") && isWhole("\u{1b}]0;title\u{7}") && isWhole("\u{1b}(B"))
        #expect(isWhole("\u{1b}_Ga=T;AAAA\u{1b}\\") && isWhole("\u{1b}_Ga=T;AA", "AA\u{1b}", "\\") && isWhole("\u{1b}P1$r\u{1b}\\x"))
        for half in ["\u{1b}", "\u{1b}[", "\u{1b}[38;2;1", "\u{1b}(", "\u{1b}]8;;https://a", "\u{1b}_Ga=T;AAAA", "\u{1b}_Ga=T;AAAA\u{1b}", "\u{1b}Pq"] {
            #expect(!isWhole("text" + half), "\(half.debugDescription)")
            #expect(!isWhole("more\u{1b}[0m\u{1b}]0;t\u{7}", half), "\(half.debugDescription)")
        }
        // A bell ends a title, and not a picture. An escape ends either, and so does CAN.
        #expect(!isWhole("\u{1b}_Ga=T;AA\u{7}") && isWhole("\u{1b}_Ga=T;AA\u{1b}[0m") && !isWhole("\u{1b}_Ga=T;AA\u{1b}]0;t") && isWhole("\u{1b}_Ga\u{18}"))
    }

    @Test func aLetterInPieces() {
        for letter in ["é", "—", "🌍"] {
            let b = Array(letter.utf8)
            var all = Flow()
            for (i, byte) in b.enumerated() {
                all.push(Data([byte]))
                #expect(all.isWhole == (i == b.count - 1), "\(letter) \(i)")
            }
            var once = Flow()
            once.push(Data("text".utf8) + Data(b.dropLast()))
            #expect(!once.isWhole, "\(letter)")
        }
    }
}
