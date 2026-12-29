import Foundation
import Testing
@testable import ContermX

/// Paths that are ⌘-clicked in the text of a terminal.
@Suite struct PathLinkTests {
    private func read(_ s: String, in folder: String? = "/w/app") -> [String?]? {
        PathLink(s, in: folder, home: "/Users/me").map { [$0.path, $0.line.map(String.init), $0.column.map(String.init)] }
    }

    @Test func aPlaceIsReadAsCompilersWriteIt() {
        #expect(read("src/main.go:40:2:") == ["/w/app/src/main.go", "40", "2"])
        #expect(read("./a.txt:7") == ["/w/app/a.txt", "7", nil])
        #expect(read("../b/c") == ["/w/b/c", nil, nil])
        #expect(read("~/x y.md") == ["/Users/me/x y.md", nil, nil] && read("~me") == ["/w/app/~me", nil, nil])
        #expect(read("/etc/hosts:") == ["/etc/hosts", nil, nil] && read("a", in: nil) == nil && read("/a", in: nil) == ["/a", nil, nil])
        #expect(read("https://example.com/a:1") == nil && read("mailto:a@example.com") == nil)
        // The home folder of another machine is for that one to know.
        let far = PathLink("~/app/../x.go:3", in: "/srv", home: "~")
        #expect(far?.path == "~/x.go" && far?.line == 3 && PathLink("~/../b", in: nil, home: "~")?.path == "~/../b" && PathLink("~", in: nil, home: "~")?.path == "~")
        #expect(read("/../../etc//./hosts") == ["/etc/hosts", nil, nil] && read("/") == ["/", nil, nil])
    }

    @Test func anAddressIsNoPath() {
        for a in ["https://x.org", "mailto:a@b.c", "tel:123", "magnet:?xt=1", "ssh:box", "file:///a%20b", "x-man-page://ls", "maps:q=x"] { #expect(PathLink.address(a) != nil, "\(a)") }
        for p in ["main.go:40", "Makefile:12:3", "src/a:b", "/a:1", "./x", "a.txt:x", "~/a"] { #expect(PathLink.address(p) == nil, "\(p)") }
        #expect(PathLink.address("file://box/a%20b")?.path == "/a b" && PathLink.address("file://box/a")?.host == "box")
    }

    @Test func itIsFoundWithWhatIsAroundIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cxl-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir + "/src", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "é".write(toFile: dir + "/src/a.txt", atomically: true, encoding: .utf8)
        func found(_ s: String) -> String? { PathLink(s, in: dir, home: nil)?.found(in: dir)?.path }
        let file = (dir + "/src/a.txt" as NSString).standardizingPath
        #expect(found("src/a.txt") == file && found("src/a.txt.") == file && found("b/src/a.txt") == file && found("src/none") == nil)
        #expect(PathLink("a/src/a.txt:3", in: dir, home: nil)?.found(in: dir)?.line == 3)
    }

    @Test func aTextIsKnownByWhatIsInIt() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("cxl-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: f) }
        func isText(_ d: Data) throws -> Bool { try d.write(to: URL(fileURLWithPath: f)); return PathLink.kind(of: f) == .text }
        #expect(try isText(Data()) && isText(Data("#!/bin/sh\n".utf8)) && !isText(Data([0x4D, 0, 1])) && !isText(Data([0xFF, 0xD8, 0xFF, 0xE0, 0x41, 0x42])))
        // Its last letter is cut in two where the reading ends.
        #expect(try isText(Data((String(repeating: "x", count: 4095) + "é").utf8)))
        #expect(PathLink.kind(of: f + "-none") == nil && PathLink.kind(of: "/tmp") == .folder)
        // A pipe that nobody writes to is not waited for.
        #expect(mkfifo(f + "-pipe", 0o600) == 0 && PathLink.kind(of: f + "-pipe") == .other)
        unlink(f + "-pipe")
    }
}
