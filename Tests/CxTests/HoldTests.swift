import CxCore
import CxSys
import Foundation
import Testing

/// Shells that outlive their server.
@Suite struct HoldTests {
    typealias Harness = ServerTests.Harness

    func pid(_ h: Harness, _ id: String) throws -> Int32? { try h.call(.init(op: .list)).panes?.first { $0.id == id }?.pid }

    @Test(arguments: [SIGKILL, SIGTERM]) func shellOutlivesItsServer(_ how: Int32) throws {
        let h = try Harness(), s = try h.start("X=kept; echo BEFORE"), p = s.pane
        try h.waitText(p, "\nBEFORE")
        try h.wait("the session on disk") { FileManager.default.fileExists(atPath: h.socket + "-sessions/" + s.session + ".json") }
        let shell = try #require(try pid(h, p))
        try h.replaceServer(how)
        #expect(try pid(h, p) == shell)
        #expect(try h.text(p).contains("BEFORE"))
        // The same shell, with what it had in memory; and `cx run` still knows
        // where commands begin and end.
        let r = try h.cx(["run", p, "echo $X; false"])
        #expect(r.out == "kept" && r.code == 1, "\(r)")
        #expect(try h.call(.init(op: .sessions)).sessions?.first?.live == 1)
    }

    @Test func nothingPrintedMeanwhileIsLost() throws {
        let h = try Harness(), a = try h.attach("P")
        a.type("echo; i=0; while [ $i -lt 4000 ]; do i=$((i+1)); echo line$i; [ $((i%200)) = 0 ] && sleep 0.05; done; echo END$((40+2))\n")
        try h.waitText("P", "line200\n")
        for _ in 0..<4 { try h.replaceServer { usleep(80_000) }; usleep(60_000) }
        try h.waitText("P", "END42")
        let text = try h.text("P"), wanted = (1...4000).map { "line\($0)" }
        let lines = text.components(separatedBy: "\n").filter { $0.hasPrefix("line") }
        let missing = Set(wanted).subtracting(lines).sorted().prefix(5)
        #expect(lines == wanted, "\(lines.count) lines, without \(missing); begins \(text.prefix(300).debugDescription)")
        withExtendedLifetime(a) {}
    }

    /// More than the ring holds, so it takes snapshots to get there.
    @Test func screenIsTheSameAfterManySnapshots() throws {
        let h = try Harness(), a = try h.attach("P"), b = try h.attach("Q")
        let work = "stty -echo; PS1=; yes 0123456789012345678901234567890123456789 | head -c 9000000; printf '\\033[31mred\\033[0m\\033[?1049h\\033[5;5Hfull\\033[?25l'; sleep 60\n"
        a.type(work); b.type(work)
        for x in [a, b] { _ = try x.until("\u{1b}[?25l") }
        try h.replaceServer()
        func replay(_ id: String) throws -> Data {
            let c = try h.attach(id)
            var all = Data()
            while let (k, d) = try c.next(timeoutMS: 400) { if k == .output { all.append(d) } }
            return all
        }
        let one = try replay("P")
        #expect(one.range(of: Data("full".utf8)) != nil && one.range(of: Data("red".utf8)) != nil)
        // Leaving the full screen still finds the history behind it.
        #expect(one.count > 200_000, "\(one.count) bytes")
        let p = try h.text("P").components(separatedBy: "\n"), q = try h.text("Q").components(separatedBy: "\n")
        let other = zip(p, q).enumerated().first { $0.element.0 != $0.element.1 }
        #expect(p == q, "\(p.count) and \(q.count) lines, first other \(other.debugDescription)")
    }

    @Test func programWaitsRatherThanLoseOutput() throws {
        let h = try Harness(), a = try h.attach("P")
        a.type("sleep 0.5; yes 0123456789012345678901234567890123456789 | head -c 12000000; touch done; echo END$((40+2))\n")
        usleep(200_000)
        try h.replaceServer {
            usleep(1_500_000)
            #expect(!FileManager.default.fileExists(atPath: h.dir.path + "/done"), "it ran past what is kept")
        }
        try h.waitText("P", "END42")
    }

    @Test func sizesSinceTheSnapshotAreFollowed() throws {
        let h = try Harness(), a = try h.attach("P", .init(cols: 80, rows: 24))
        a.type("stty -echo; PS1=; clear; printf '%s\\n' \(String(repeating: "x", count: 60)); sleep 60\n")
        do { try h.wait("only the line") { try h.text("P") == String(repeating: "x", count: 60) } }
        catch { Issue.record("it shows \(try h.text("P").debugDescription)"); throw error }
        for cols in [40, 100, 30, 70] as [UInt16] {
            _ = CxSocket.writeAll(a.fd, Cx.frame(.resize, Cx.Size(cols: cols, rows: 20).data))
            try h.wait("\(cols)") { try h.call(.init(op: .list)).panes?.first?.size.cols == cols }
        }
        let before = try h.text("P")
        try h.replaceServer()
        let after = try h.text("P")
        #expect(after == before, "\(after.debugDescription) was \(before.debugDescription)")
        #expect(try h.call(.init(op: .list)).panes?.first?.size == .init(cols: 70, rows: 20))
    }

    @Test func agentAndNameAreRemembered() throws {
        let h = try Harness(), p = try h.start("printf '\\033]7501;state=blocked:app=cargo:kind=permission\\007'; sleep 60").pane
        var r = Cx.Request(op: .label, id: p); r.label = "mine"
        #expect(try h.call(r).ok)
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first?.agent != nil }
        let before = try #require(try h.call(.init(op: .list)).panes?.first)
        try h.replaceServer()
        let after = try #require(try h.call(.init(op: .list)).panes?.first)
        #expect(after.agent == before.agent && after.label == "mine" && after.command == before.command && after.running == true)
    }

    /// Another version may have left notes this one can't read. The shell must
    /// not become one that runs where nobody can get to it.
    @Test(arguments: [#"{"id":"ID","label":"mine","size":"wide","activity":7}"#, "no notes at all"])
    func aShellWithUnreadableNotesIsTakenOver(_ notes: String) throws {
        let h = try Harness(), p = try h.start("echo STILL; sleep 60").pane
        try h.waitText(p, "\nSTILL")
        let shell = try #require(try pid(h, p))
        let holders = (h.socket as NSString).deletingPathExtension + "-h"
        try h.replaceServer(SIGKILL) {
            for name in try FileManager.default.contentsOfDirectory(atPath: holders) {
                let fd = try #require(try CxSocket.connect(holders + "/" + name))
                defer { close(fd) }
                var hello = cx_hold_hello(), fds: [Int32] = [-1, -1, -1], count: Int32 = 0
                try #require(cx_hold_receive(fd, &hello, MemoryLayout<cx_hold_hello>.size, &fds, 3, &count) == 0)
                fds.prefix(Int(count)).forEach { _ = close($0) }
                var old = [UInt8](repeating: 0, count: Int(hello.meta_length))
                try #require(cx_hold_receive(fd, &old, old.count, nil, 0, nil) == 0)
                let new = Array(notes.replacingOccurrences(of: "ID", with: p).utf8)
                var m = cx_hold_message()
                m.kind = UInt8(CX_HOLD_META)
                m.length = UInt32(new.count)
                try #require(cx_hold_send(fd, &m, MemoryLayout<cx_hold_message>.size, new, new.count, nil, 0) == 0)
            }
        }
        let after = try #require(try h.call(.init(op: .list)).panes?.first)
        #expect(after.pid == shell)
        #expect(try h.text(after.id).contains("STILL"))
        if notes.hasPrefix("{") { #expect(after.id == p && after.label == "mine") }
    }

    @Test func questionAskedMeanwhileIsAnsweredOnce() throws {
        let h = try Harness(), p = try h.start("sleep 0.7; printf '\\033[6n'; IFS= read -rsd R x; printf \"GOT%q\\n\" \"$x\"; IFS= read -rst 1 -d R y; echo \"MORE[$y]\"").pane
        usleep(300_000)
        try h.replaceServer { usleep(900_000) }
        try h.waitText(p, "MORE[]")
        let text = try h.text(p)
        #expect(text.contains("GOT$'\\033'\\["), "\(text)")
    }

    @Test func shellThatEndedMeanwhileIsCollected() throws {
        let h = try Harness(), p = try h.start().pane
        try h.send(p, "sleep 0.4; echo LAST; exit 7\r")
        usleep(150_000)
        try h.replaceServer { usleep(600_000) }
        try h.wait("gone") { try h.call(.init(op: .list)).panes?.isEmpty == true }
        let folder = h.socket + "-h"
        try h.wait("its holder to leave") { try FileManager.default.contentsOfDirectory(atPath: folder).isEmpty }
    }

    @Test func attachedTerminalGoesOnWithTheNextServer() throws {
        let h = try Harness(), id = UUID().uuidString
        // `cx attach` needs a terminal, so it runs in a pane of another server.
        let outer = try Harness(), o = try outer.start().pane
        try outer.send(o, "env -u CX_PANE CX_SOCKET=\(h.socket) \(Harness.bin)/cx attach \(id)\r")
        try h.wait("attached") { try h.call(.init(op: .list)).panes?.first?.attached == true }
        try h.send(id, "X=kept\r")
        try h.replaceServer()
        try h.wait("attached again") { try h.call(.init(op: .list)).panes?.first?.attached == true }
        try outer.send(o, "echo $X-$((40+2))\r")
        try outer.waitText(o, "kept-42")
        // It may have been the one to start that server.
        if let pid = try h.call(.init(op: .server)).server?.pid { sysKill(pid, SIGTERM) }
    }

    /// What is attached is told, or it would start the next server at once.
    @Test func aStoppedServerStaysStopped() throws {
        let h = try Harness(), id = UUID().uuidString, outer = try Harness(), o = try outer.start().pane
        try outer.send(o, "env -u CX_PANE CX_SOCKET=\(h.socket) \(Harness.bin)/cx attach \(id)\r")
        try h.wait("attached") { try h.call(.init(op: .list)).panes?.first?.attached == true }
        try h.send(id, "echo up-$((1+1))\r")
        try outer.waitText(o, "up-2")
        #expect(try h.cx(["server", "stop", "--force"]).code == 0)
        h.process.waitUntilExit()
        try outer.waitText(o, "the server was stopped")
        usleep(700_000)
        #expect(try CxSocket.connect(h.socket) == nil)
    }

    #if os(macOS)
    /// A terminal out of sight loses its server, and rests on the next one too.
    @Test func aTerminalOutOfSightGoesOnResting() throws {
        let h = try Harness(), id = UUID().uuidString, outer = try Harness(), o = try outer.start().pane
        let rest = Rest("test-\(id)")
        func attached() throws -> Bool? { try h.call(.init(op: .list)).panes?.first { $0.id == id }?.attached }
        try outer.send(o, "env -u CX_PANE \(Rest.variable)=\(rest.name) CX_SOCKET=\(h.socket) \(Harness.bin)/cx attach \(id)\r")
        try h.wait("attached") { try attached() == true }
        rest.tell(true)
        try h.wait("resting") { try attached() == false }
        try h.replaceServer()
        try h.wait("resting on the next") { try h.call(.init(op: .clients)).clients?.count == 2 && attached() == false }
        try h.send(id, "echo unseen-$((1+1))\r")
        try h.waitText(id, "unseen-2")
        #expect(try !outer.text(o).contains("unseen-2"))
        rest.tell(false)
        try outer.waitText(o, "unseen-2")
        #expect(try attached() == true)
        if let pid = try h.call(.init(op: .server)).server?.pid { sysKill(pid, SIGTERM) }
    }
    #endif

    @Test func aStoppedServerTakesItsShellsAlong() throws {
        let h = try Harness(), p = try h.start().pane, shell = try #require(try pid(h, p))
        var r = Cx.Request(op: .stop); r.on = true
        #expect(try h.call(r).ok)
        h.process.waitUntilExit()
        try h.wait("the shell's end") { sysKill(shell, 0) != 0 }
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.socket + "-h").isEmpty)
    }

    @Test func anUpdateTakesOverWithShellsRunning() throws {
        let bin = URL(fileURLWithPath: "/tmp/cxb-\(UUID().uuidString.prefix(8))"), fm = FileManager.default
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: bin) }
        for t in ["cx", "cxd", "cx-hold"] { try fm.copyItem(atPath: Harness.bin + "/" + t, toPath: bin.path + "/" + t) }
        // macOS looks at a program before its first start, one after the other.
        // With several waiting that takes longer than a request may.
        for t in ["cx", "cx-hold"] {
            let once = Process()
            once.executableURL = bin.appendingPathComponent(t)
            once.arguments = ["help"]
            once.standardOutput = FileHandle.nullDevice; once.standardError = FileHandle.nullDevice
            try once.run(); once.waitUntilExit()
        }
        let h = try Harness(home: true, bin: bin.path), p = try h.start("X=kept").pane, shell = try #require(try pid(h, p))
        let began = try #require(try h.call(.init(op: .server)).server?.started)
        let blocks = h.dir.path + "/.config/conterm-x/blocks"
        try fm.createDirectory(atPath: blocks, withIntermediateDirectories: true)
        try BlockTests.counter.write(toFile: blocks + "/counter.lua", atomically: true, encoding: .utf8)
        let b = try h.cx(["block", "open", "counter", "start=6"]).out
        // As an update does it: a new file with the old one's name.
        try fm.copyItem(atPath: bin.path + "/cxd", toPath: bin.path + "/new")
        #expect(rename(bin.path + "/new", bin.path + "/cxd") == 0)
        // There is a moment with no server at all.
        try h.wait("the new one") {
            guard let fd = try? CxSocket.connect(h.socket) else { return false }
            defer { close(fd) }
            return ((try? CxSocket.call(fd, .init(op: .server)))?.server?.started).map { $0 > began } ?? false
        }
        #expect(try pid(h, p) == shell)
        #expect(try h.cx(["run", p, "echo $X"]).out == "kept")
        #expect(try h.cx(["block", "call", b, "add", "by=1"]).out == "7")
    }
}
