import CxCore
import Foundation
import Testing
@testable import ContermX

@MainActor struct NeedsYouTests {
    /// A list on a screen that answers to the arrow keys.
    private final class Screen {
        var title = "Run it?", options = ["Yes", "Always", "No"], at: Int, typed: [String] = []
        /// Takes the keys, and doesn't move.
        var isStuck = false
        var afterMove: ((Screen) -> Void)?
        init(at: Int) { self.at = at }

        func look() -> AgentQuestion? {
            AgentQuestion(screen: title + "\n" + options.enumerated().map { ($0 == at ? "❯ " : "  ") + $1 }.joined(separator: "\n"))
        }
        func type(_ key: String) {
            typed.append(key)
            guard !isStuck else { return }
            if key == "\u{1b}[A" { at = max(0, at - 1) } else if key == "\u{1b}[B" { at = min(options.count - 1, at + 1) }
            afterMove?(self)
        }
    }

    private func choose(_ option: Int, on s: Screen) throws -> Bool {
        try NeedsYou.choose(option, of: #require(s.look()), pause: 0, look: s.look, type: s.type)
    }

    @Test func itMovesToTheAnswerBeforeItConfirms() throws {
        let s = Screen(at: 2)
        #expect(try choose(0, on: s))
        #expect(s.typed == ["\u{1b}[A", "\u{1b}[A", "\r"] && s.at == 0)
    }

    @Test func anotherQuestionIsNotAnswered() throws {
        let s = Screen(at: 0), asked = try #require(s.look())
        s.title = "Delete it?"
        #expect(try !NeedsYou.choose(0, of: asked, pause: 0, look: s.look, type: s.type))
        #expect(s.typed.isEmpty)
    }

    /// It was answered at the terminal while the cursor was on its way.
    @Test func aQuestionThatChangesOnTheWayIsNotConfirmed() throws {
        let s = Screen(at: 0)
        s.afterMove = { $0.title = "Push it?" }
        #expect(try !choose(1, on: s))
        #expect(!s.typed.contains("\r"))
    }

    @Test func aCursorThatDoesNotMoveConfirmsNothing() throws {
        let s = Screen(at: 2)
        s.isStuck = true
        #expect(try !choose(0, on: s))
        #expect(!s.typed.contains("\r"))
    }

    @Test func whoIsNewComesFirstAndTheOthersKeepTheirPlaces() {
        let a = UUID(), b = UUID(), c = UUID()
        #expect(NeedsYou.ordered([b, c, a], before: [a, b]) == [c, a, b])
        #expect(NeedsYou.ordered([b, c], before: [a, b]) == [c, b])
    }

    @Test func aPlaceNamesTheMachineOnlyWhenItIsAnother() {
        #expect(NeedsYou.whereabouts("api", nil) == "api")
        #expect(NeedsYou.whereabouts("", "ssh-host") == "ssh-host")
        #expect(NeedsYou.whereabouts("api", "ssh-host") == "api · ssh-host")
    }
}
