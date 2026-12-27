import Testing
@testable import ContermX

struct PluginsModelTests {
    @Test func whatWentWrongIsTheLastLine() {
        #expect(PluginsModel.reason("fatal: not found\ncx: could not fetch it\n") == "Could not fetch it")
        #expect(PluginsModel.reason("") == "It ended without saying why")
    }
}
