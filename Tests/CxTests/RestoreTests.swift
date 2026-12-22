import CxCore
import Darwin
import Foundation
import Testing

/// Coming back after the server, and every shell with it, was ended.
@Suite struct RestoreTests {
    typealias Harness = ServerTests.Harness

    private func reattach(_ h: Harness, _ id: String) throws -> ServerTests.Attached {
        let fd = try #require(try CxSocket.connect(h.socket))
        var r = Cx.Request(op: .attach, id: id)
        r.size = .init(cols: 80, rows: 24); r.env = h.zsh; r.cwd = "/"
        let a = ServerTests.Attached(fd: fd)
        _ = CxSocket.writeAll(fd, try Cx.frame(json: r))
        return a
    }

    @Test(arguments: [SIGTERM, SIGKILL]) func paneComesBackWhereItWas(_ how: Int32) throws {
        let h = try Harness(), p = try h.start()
        try FileManager.default.createDirectory(atPath: h.dir.path + "/work", withIntermediateDirectories: true)
        #expect(try h.cx(["run", p.pane, "cd work; printf '\\e[31mred\\e[0m\\n'; echo KEPT-$((40+2))"]).code == 0)
        // A clean stop saves at once; for the other, the last save has to do.
        if how == SIGKILL { usleep(900_000) }
        try h.restart(how)
        #expect(try h.call(.init(op: .list)).saved == [p.pane])
        #expect(try h.call(.init(op: .sessions)).sessions?.first?.live == 0)
        let a = try reattach(h, p.pane)
        try h.waitText(p.pane, "KEPT-42")
        let r = try h.cx(["run", p.pane, "pwd"])
        #expect(r.out == h.real + "/work")
        // No gap of empty rows between the old history and the new prompt.
        #expect(try !h.text(p.pane).contains("\n\n\n"))
        // Its history once, above the new prompt.
        #expect(try h.text(p.pane).components(separatedBy: "KEPT-42").count == 2)
        _ = a
    }

    @Test func fullScreenProgramLeavesTheHistoryBehindIt() throws {
        let h = try Harness(), p = try h.start("echo BEFORE; printf '\\e[?1049hFULLSCREEN'; sleep 30").pane
        try h.waitText(p, "FULLSCREEN")
        try h.restart()
        let a = try reattach(h, p)
        try h.waitText(p, "BEFORE")
        #expect(try !h.text(p).contains("FULLSCREEN\n"))
        _ = a
    }

    @Test func claudeResumesItsConversation() throws {
        let h = try Harness(), p = try h.start().pane
        let id = UUID().uuidString.lowercased(), t = h.dir.path + "/\(id).jsonl"
        try FileManager.default.createDirectory(atPath: h.dir.path + "/it's here", withIntermediateDirectories: true)
        try "{\"type\":\"summary\"}\n{\"cwd\":\"\(h.dir.path)/it's here\"}\n".write(toFile: t, atomically: true, encoding: .utf8)
        // Stands in for the real one, and says how it was called.
        try "claude() { echo \"RESUMED $* in $PWD\"; }\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        try h.send(p, "printf '\\e]9;conterm-agent:claude:idle:\(t)\\a'; sleep 30\r")
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first?.agent?.transcript == t }
        try h.restart()
        let a = try reattach(h, p)
        try h.wait("resume") { try h.text(p).replacingOccurrences(of: "\n", with: "").contains("RESUMED --resume \(id) in") }
        #expect(try h.text(p).contains("it's here"))
        _ = a
    }

    @Test func endedPanesAreNotKept() throws {
        let h = try Harness(), p = try h.start(), q = try h.cx(["split", p.pane]).out
        try h.wait("both saved") { try h.call(.init(op: .list)).saved?.count == 2 }
        let mode = try FileManager.default.attributesOfItem(atPath: h.dir.path + "/s-panes/\(q).json")[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try h.cx(["run", q, "exit"]).code == 1)
        try h.wait("forgotten") { try h.call(.init(op: .list)).saved == [p.pane] }
        try h.restart()
        #expect(try h.call(.init(op: .end, id: p.session)).ok)
        #expect(try h.call(.init(op: .list)).saved == [])
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.dir.path + "/s-panes").isEmpty)
    }
}
