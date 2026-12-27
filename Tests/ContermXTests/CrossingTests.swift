import Testing
@testable import ContermX

/// While a window goes over to another session, no key may reach the one that
/// is hidden under its picture.
@MainActor
struct CrossingTests {
    private func answer(_ command: String? = nil, esc: Bool = false, under: Bool = true, arriving: Bool = false) -> KeyRouter.OnTheWay {
        KeyRouter.onTheWay(isUnderWay: under, isArriving: arriving, isEscape: esc, command: command)
    }

    @Test func escAndCloseCallItOff() { #expect(answer(esc: true) == .cancel && answer("w") == .cancel) }
    @Test func nothingReachesTheHiddenSession() { for c in [nil, "t", "d", "1", "k"] { #expect(answer(c) == .take) } }
    @Test func theAppCanStillBeQuit() { for c in ["q", "h", "m"] { #expect(answer(c) == .pass) } }
    @Test func escDoesNotReachTheProgramThatArrives() {
        #expect(answer(esc: true, under: false, arriving: true) == .take && answer("w", under: false, arriving: true) == .take)
        #expect(answer(under: false, arriving: true) == .none)
    }
    @Test func otherwiseItStaysOut() { #expect(answer("w", under: false) == .none && answer(esc: true, under: false) == .none) }
}
