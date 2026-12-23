@testable import ContermX
import CxCore
import Testing

/// What Settings makes of what the server says about the built-in Tailscale.
@Suite struct SignInTests {
    private func shown(_ state: TailNode.State, signedIn: Bool = false, signingIn: Bool = false, page: String? = nil, available: Bool = true) -> TailnetModel.SignIn {
        TailnetModel.signIn(.init(available: available, signedIn: signedIn, signingIn: signingIn, state: state, loginURL: page))
    }

    @Test func eachStateHasItsRow() {
        #expect(shown(.off) == .out)
        #expect(shown(.off, available: false) == .missing)
        #expect(shown(.starting, signingIn: true) == .starting)
        #expect(shown(.needsLogin, signingIn: true, page: "https://a/b") == .browser("https://a/b"))
        #expect(shown(.needsApproval, signedIn: true) == .approval)
        #expect(shown(.running, signedIn: true) == .signedIn)
        #expect(shown(.starting, signedIn: true) == .connecting)
        // Run out, and then being made again.
        #expect(shown(.needsLogin, signedIn: true) == .ended)
        #expect(shown(.needsLogin, signedIn: true, signingIn: true, page: "https://a/b") == .browser("https://a/b"))
    }

    @Test func errorsAreSentences() {
        #expect(TailnetModel.sentence("nobody signed in in time; try again") == "Nobody signed in in time; try again.")
        #expect(TailnetModel.sentence("Done.") == "Done.")
        #expect(TailnetModel.sentence("") == "")
    }
}
