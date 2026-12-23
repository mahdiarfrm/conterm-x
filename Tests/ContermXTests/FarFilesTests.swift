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
    @Test func neverWritesOverAFile() throws {
        let dir = NSTemporaryDirectory() + "cxt-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        #expect(FarFiles.freeName("a.txt", in: dir) == dir + "/a.txt")
        for n in ["a.txt", "a 2.txt"] { FileManager.default.createFile(atPath: dir + "/" + n, contents: nil) }
        #expect(FarFiles.freeName("a.txt", in: dir) == dir + "/a 3.txt")
    }
}
