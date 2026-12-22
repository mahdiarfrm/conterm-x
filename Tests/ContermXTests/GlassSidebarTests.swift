import Testing
@testable import ContermX

@MainActor
@Suite struct GlassSidebarTests {
    @Test func aTabDroppedOnAnotherJoinsItsGroup() {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false), groups = TabGroupStore()
        while state.tabs.count < 3 { state.addTab() }
        let (a, b, c) = (state.tabs[0], state.tabs[1], state.tabs[2])
        groups.assign(c, to: groups.create().id)
        state.place(a.id, on: c, in: groups)
        #expect(state.tabs.map(\.id) == [b.id, c.id, a.id])
        #expect(a.groupID == c.groupID && a.groupID != nil)
        state.place(a.id, on: b, in: groups)
        #expect(state.tabs.map(\.id) == [a.id, b.id, c.id] && a.groupID == nil)
        state.place(a.id, on: a, in: groups)
        #expect(state.tabs.map(\.id) == [a.id, b.id, c.id])
    }
}
