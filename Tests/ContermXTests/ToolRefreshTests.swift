import Testing
@testable import ContermX

@MainActor struct ToolRefreshTests {
    private func may(_ home: String, _ userHome: String) -> Bool {
        InstanceState.mayRefreshTools(home: home, userHome: userHome, realHome: "/Users/me")
    }

    @Test func onlyTheUsersOwnInstanceChangesTheToolsInTheirHome() {
        #expect(may("/Users/me", "/Users/me"))
        #expect(!may("/tmp/state", "/Users/me"))
        // A staged home is the instance's own.
        #expect(may("/tmp/state", "/tmp/home"))
    }
}
