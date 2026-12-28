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

    /// A file goes to the device that was typed on last, and to no other.
    @Test func filesGoWhereTheUserIs() throws {
        let h = try Harness(), p = try h.start().pane
        func watch(app: Bool = false, device: String? = nil, confirms: Bool = false) throws -> ServerTests.Attached {
            let fd = try #require(try CxSocket.connect(h.socket)), a = ServerTests.Attached(fd: fd)
            var r = Cx.Request(op: .watch); r.device = device; r.label = app ? "app" : nil; r.confirms = confirms
            _ = CxSocket.writeAll(fd, try Cx.frame(json: r))
            _ = try a.next()
            return a
        }
        func offered(_ a: ServerTests.Attached) throws -> [Cx.Event] {
            var all: [Cx.Event] = []
            while let (kind, d) = try a.next(timeoutMS: 300) {
                if kind == .event { all.append(try JSONDecoder().decode(Cx.Event.self, from: d)) }
            }
            return all.filter { $0.event == .browse }
        }
        func type(_ device: String?) throws {
            var r = Cx.Request(op: .send, id: p); r.device = device; r.text = " "
            _ = try h.call(r)
        }
        let file = h.dir.appendingPathComponent("a photo.png")
        try Data(count: 1234).write(to: file)
        let phone = try watch(device: "phone"), pad = try watch(device: "pad")
        #expect(try h.cx(["open", file.path]).out.contains("phone"))
        #expect(try offered(phone).count + offered(pad).count == 1, "with no app, one of them")

        let mac = try watch(app: true)
        #expect(try h.cx(["open", file.path]).code == 0)
        #expect(try offered(mac).first?.bytes == 1234 && offered(phone).isEmpty && offered(pad).isEmpty)

        try type("pad")
        #expect(try h.cx(["open", "./a photo.png"]).out.contains("phone"))
        #expect(try offered(pad).first?.text?.hasSuffix("/a photo.png") == true && offered(mac).isEmpty && offered(phone).isEmpty)
        let folder = try h.cx(["open", h.dir.path])
        #expect(folder.code != 0 && folder.out.contains("only a file"))

        // Meant for the phone, whichever was typed on; and for the computer.
        try type(nil)
        #expect(try h.cx(["open", "--on", "mac", file.path]).out.isEmpty && offered(mac).count == 1)
        #expect(try h.cx(["open", "--on", "watch", file.path]).code == 64)
        // Locked, they are gone. It waits for one, and no other device gets it.
        shutdown(phone.fd, Int32(SHUT_RDWR)); shutdown(pad.fd, Int32(SHUT_RDWR))
        try type("pad")
        let late = h.dir.appendingPathComponent("late.pdf")
        try Data(count: 77).write(to: late)
        try h.wait("both gone") { try h.cx(["open", late.path]).out.contains("isn't connected") }
        #expect(try h.cx(["open", "--on", "phone", late.path]).out.contains("isn't connected"))
        #expect(try offered(mac).isEmpty)
        func lates(_ a: ServerTests.Attached) throws -> Int { try offered(a).filter { $0.bytes == 77 }.count }
        let other = try watch(device: "phone")
        #expect(try lates(other) == 0, "it is for the one that was typed on")
        let again = try watch(device: "pad", confirms: true)
        #expect(try lates(again) == 1)
        // It never said that it has it, and is back before that one is missed.
        let third = try watch(device: "pad", confirms: true)
        #expect(try lates(third) == 1)
        _ = CxSocket.writeAll(third.fd, try Cx.frame(json: Cx.Request(op: .ping)))
        _ = try third.next()
        shutdown(third.fd, Int32(SHUT_RDWR)); shutdown(again.fd, Int32(SHUT_RDWR))
        let fourth = try watch(device: "pad", confirms: true)
        #expect(try lates(fourth) == 0, "it has it")

        // Typed at the computer again.
        let a = try h.attach(p)
        a.type("x")
        _ = try h.call(.init(op: .ping))
        try h.wait("the computer") { try h.cx(["open", file.path]).out.isEmpty }
        withExtendedLifetime(a) {}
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
