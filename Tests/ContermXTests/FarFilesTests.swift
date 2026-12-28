@testable import ContermX
import Foundation
import Testing

@Suite struct FarFilesTests {
    @Test func opensOnlyPages() {
        #expect(FarFiles.webPage("https://example.com/a?b") != nil)
        for s in ["file:///etc/passwd", "ssh://host", "javascript:alert(1)", "http://", "x-apple.systempreferences:"] {
            #expect(FarFiles.webPage(s) == nil)
        }
    }
    @Test func knowsAMachinesOwnPorts() {
        #expect(FarFiles.localPort(URL(string: "http://localhost:3000/x")!)?.1 == 3000)
        #expect(FarFiles.localPort(URL(string: "https://127.0.0.1")!)?.1 == 443)
        #expect(FarFiles.localPort(URL(string: "http://example.com:3000")!) == nil)
    }
}
