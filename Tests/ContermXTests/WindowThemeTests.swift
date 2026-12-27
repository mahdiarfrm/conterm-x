import Testing
import Foundation
@testable import ContermX

/// Per-window theme state transitions on AppState. No surfaces are
/// created (ghostty is nil; the setters still update state), so the
/// theme ids are plain strings. Both follow slots are filled with
/// the same id where the on-screen theme must not depend on whether
/// this machine is currently in Light or Dark mode.
@MainActor
struct WindowThemeTests {

    private func makeState() -> AppState {
        AppState(prefs: Preferences(),
                 ghostty: nil,
                 showLaunchOverlay: false)
    }

    /// Fixed A, Follow on (A seeds a slot), the other slot filled and
    /// shown: Follow off keeps what's on screen, not A.
    @Test func turningFollowOffKeepsOnScreenTheme() {
        let state = makeState()
        state.change { $0.pick("A") }
        state.change { $0.follow(system: true) }
        state.change { $0.pick("B", dark: true) }
        state.change { $0.pick("B", dark: false) }
        #expect(state.theme.shown == "B")

        state.change { $0.follow(system: false) }
        #expect(state.theme.followsSystem == false)
        #expect(state.theme.fixed == "B")
        #expect(state.theme.shown == "B")
    }

    @Test func turningFollowOffWithoutPairKeepsFixedTheme() {
        let state = makeState()
        state.change { $0.pick("A") }
        state.change { $0.follow(system: true) }
        state.change { $0.follow(system: false) }
        #expect(state.theme.fixed == "A")
        #expect(state.theme.shown == "A")
    }
}
