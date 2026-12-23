import CxCore
import Foundation
import Testing

/// The last line of a pane, for lists of sessions.
@Suite struct LineTests {
    typealias Harness = ServerTests.Harness

    @Test func lastLineLeavesThePromptOut() throws {
        let h = try Harness(), p = try h.start().pane
        func info() throws -> Cx.PaneInfo { try #require(try h.call(.init(op: .list)).panes?.first) }
        #expect(try h.cx(["run", p, "printf 'one\\n\\e[31mtwo words\\e[0m\\n\\n'"]).code == 0)
        try h.wait("the line") { try info().line == "two words" }
        let before = try #require(try info().changed)
        #expect(abs(before - Date().timeIntervalSince1970) < 10)
        try h.send(p, "printf 'x%.0s' {1..300}; echo; echo wor''king; sleep 30\r")
        try h.wait("a running command's line") { try info().line == "working" }
        #expect(try #require(try info().changed) >= before)
    }

    @Test func shellsThatDontReportPromptsLeaveItOutToo() throws {
        let h = try Harness()
        do { _ = try h.attach("plain-sh") }
        // Typed any sooner, the prompt would be printed in front of the output.
        try h.wait("a prompt") { try !h.text("plain-sh").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        try h.send("plain-sh", "echo do''ne\r")
        try h.wait("the line") { try h.call(.init(op: .list)).panes?.first?.line == "done" }
    }

    @Test func outputIsToldToThoseWhoAsk() throws {
        let h = try Harness(), p = try h.start().pane
        func watch(_ on: Bool?) throws -> ServerTests.Attached {
            let fd = try #require(try CxSocket.connect(h.socket))
            var r = Cx.Request(op: .watch); r.on = on
            _ = CxSocket.writeAll(fd, try Cx.frame(json: r))
            return .init(fd: fd)
        }
        let asked = try watch(true), other = try watch(nil)
        _ = try h.call(.init(op: .ping))
        try h.send(p, "for i in 1 2 3 4 5; do echo line-$i; sleep 0.1; done; printf '\\e]0;a title\\a'; sleep 30\r")
        func events(_ a: ServerTests.Attached, _ ms: Int32) throws -> [Cx.Event] {
            var all: [Cx.Event] = []
            while let (kind, d) = try a.next(timeoutMS: ms) {
                if kind == .event { all.append(try JSONDecoder().decode(Cx.Event.self, from: d)) }
            }
            return all.filter { $0.event == .output }
        }
        let told = try events(asked, 3000)
        #expect((1...2).contains(told.count) && told.last?.pane == p && told.last?.line == "line-5" && told.last?.changed != nil && told.last?.title == "a title")
        #expect(try events(other, 200).isEmpty)
    }
}
