import CxCore
import Foundation
import Testing

/// Whether something is typed at a prompt that wasn't sent, from the keys.
@Suite struct TypedLineTests {
    private func isEmpty(after keys: String...) -> Bool {
        var l = TypedLine()
        for k in keys { l.typed(Data(k.utf8)) }
        return l.isEmpty
    }

    @Test func whatIsSentIsGone() {
        #expect(isEmpty() && !isEmpty(after: "a") && isEmpty(after: "ab c", "\r") && !isEmpty(after: "a\rb"))
        // A new line in the text isn't its end.
        #expect(!isEmpty(after: "a", "\u{1b}\r") && !isEmpty(after: "a", "\n") && !isEmpty(after: "\u{1b}[13;2u"))
        #expect(isEmpty(after: "abc", "\u{3}") && isEmpty(after: "abc", "\u{15}"))
    }
    @Test func whatIsTakenBackIsGone() {
        #expect(isEmpty(after: "ab", "\u{7f}", "\u{7f}", "\u{7f}") && !isEmpty(after: "ab", "\u{7f}"))
        #expect(!isEmpty(after: "\u{7f}", "a"))
    }
    /// The one before comes back with it, and a paste is as good as typed.
    @Test func otherWaysToHaveSomething() {
        #expect(!isEmpty(after: "\u{1b}[A") && !isEmpty(after: "\u{1b}[200~pasted\rtext\u{1b}[201~") && isEmpty(after: "\u{1b}[200~pasted\u{1b}[201~", "\r"))
    }
    /// Neither the pointer, nor a report, nor moving about types anything.
    @Test func whatTypesNothing() {
        #expect(isEmpty(after: "\u{1b}[<0;10;5M", "\u{1b}[<0;10;5m", "\u{1b}[I", "\u{1b}[O", "\u{1b}[C", "\u{1b}[D", "\u{1b}"))
    }
    /// As a program is told that asked for the protocol of Kitty.
    @Test func keysWithTheirCodes() {
        #expect(!isEmpty(after: "\u{1b}[97u") && isEmpty(after: "\u{1b}[97u", "\u{1b}[13u") && isEmpty(after: "a", "\u{1b}[99;5u"))
    }
}
