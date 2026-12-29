@testable import ContermX
import SwiftUI
import Testing

@MainActor @Suite struct LetterLinesTests {
    /// The lines of a text whose letters are all one wide.
    private func lines(_ text: String, _ width: CGFloat) -> [String] {
        let letters = Array(text), starts = LetterLines.starts(of: letters, widths: letters.map { _ in 1 }, in: width)
        var out = [""]
        for (i, c) in letters.enumerated() { if starts.contains(i) { out.append("") }; out[out.count - 1].append(c) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    @Test func itBreaksBetweenWords() {
        #expect(lines("End “build”?", 40) == ["End “build”?"])
        #expect(lines("Install Conterm X on sam@192.0.2.17?", 22) == ["Install Conterm X on", "sam@192.0.2.17?"])
        // A space may stand over, a letter not.
        #expect(lines("ab cd ef", 5) == ["ab cd", "ef"])
        #expect(lines("", 5) == [""])
    }

    @Test func aWordLongerThanALineBreaksBehindAMark() {
        #expect(lines("on sam@build.example.com?", 12) == ["on", "sam@build.", "example.com?"])
        #expect(lines("abcdefgh", 3) == ["abc", "def", "gh"])
        for width in 1...30 {
            #expect(lines("Install Conterm X on root@a-very-long-name.of-a.machine.example.com:2222?", CGFloat(width)).allSatisfy { $0.count <= width }, "\(width)")
        }
    }

    /// What a question is about can have any name.
    @Test func aQuestionStaysInItsCard() {
        for name in ["build", "root@192.0.2.187", "root@a-very-long-name.of-a.machine.example.com:2222", String(repeating: "x", count: 400)] {
            let card = QuestionCard(topic: "Files", title: "Install Conterm X on \(name)?", message: "It goes into your home folder.") {} buttons: {}
            let title = RollUpText("Install Conterm X on \(name)?", font: Drop.title(24), color: .primary)
            let room = Theme.ui(470) - 64
            #expect(NSHostingController(rootView: title).sizeThatFits(in: CGSize(width: room, height: 2_000)).width <= room, "\(name.prefix(20))")
            #expect(NSHostingController(rootView: card).sizeThatFits(in: CGSize(width: 2_000, height: 2_000)).height < 420, "\(name.prefix(20))")
        }
    }

    @Test func aVeryLongNameKeepsItsEnds() {
        let s = RollUpText.shortened("a" + String(repeating: "x", count: 400) + "z")
        #expect(s.count == 120 && s.hasPrefix("ax") && s.hasSuffix("xz") && s.contains("…"))
        #expect(RollUpText.shortened("End “build”?") == "End “build”?")
    }
}
