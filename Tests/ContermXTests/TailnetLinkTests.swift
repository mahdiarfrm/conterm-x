@testable import ContermX
import Testing

/// What the sign in the bar says, by what is known of the two Tailscales.
@Suite struct TailnetLinkTests {
    typealias Net = TailnetModel

    @Test func theInstalledOne() {
        #expect(Net.link(.out, hasApp: true, isReachable: true, down: nil) == .connected)
        #expect(Net.link(.out, hasApp: true, isReachable: false, down: .off) == .off)
        #expect(Net.link(.out, hasApp: true, isReachable: false, down: .signedOut) == .signedOut)
        #expect(Net.link(.out, hasApp: true, isReachable: false, down: .unapproved) == .approval)
        #expect(Net.link(.out, hasApp: true, isReachable: false, down: .starting) == .connecting)
        // Its app isn't running, and its command gave no answer.
        #expect(Net.link(.missing, hasApp: true, isReachable: false, down: nil) == .off)
    }

    @Test func theOneBuiltIn() {
        #expect(Net.link(.signedIn, hasApp: false, isReachable: true, down: nil) == .connected)
        #expect(Net.link(.connecting, hasApp: false, isReachable: false, down: nil) == .connecting)
        #expect(Net.link(.browser("page"), hasApp: true, isReachable: false, down: .off) == .connecting)
        #expect(Net.link(.approval, hasApp: false, isReachable: false, down: nil) == .approval)
        #expect(Net.link(.ended, hasApp: false, isReachable: false, down: nil) == .ended)
        // The app steps in for a sign-in that has ended.
        #expect(Net.link(.ended, hasApp: true, isReachable: true, down: nil) == .connected)
    }

    @Test func nothingIsShownToWhoHasNone() {
        #expect(Net.link(.out, hasApp: false, isReachable: false, down: nil) == .none)
        #expect(Net.link(.missing, hasApp: false, isReachable: false, down: nil) == .none)
    }

    @Test func onlyWhatTheUserCanEndAsksForThem() {
        #expect([Net.Link.off, .signedOut, .approval, .ended].filter(\.needsUser).count == 4)
        #expect([Net.Link.none, .connected, .connecting].filter(\.needsUser).isEmpty)
    }
}
