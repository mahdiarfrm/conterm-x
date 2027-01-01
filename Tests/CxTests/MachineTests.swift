@testable import CxCore
import CxSys
import Foundation
import Testing

/// Reaching a server over the tailnet, with a `tailscale` that knows one
/// machine, and what goes over that way: files, ports, pages.
@Suite(.serialized) struct MachineTests {
    /// A server that listens on this machine's own address, and the
    /// environment that finds it as `ts://box`.
    final class Net {
        let h: ServerTests.Harness
        let env: [String: String]
        init(user: Int = 7, tags: String = "[]", allow: [String] = [], on: Bool = true) throws {
            // Below the ports Linux hands out to outgoing connections.
            let port = UInt16.random(in: 20000...32000)
            let dir = "/tmp/cxt-net-\(UUID().uuidString.prefix(8))"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let fake = dir + "/tailscale"
            try ServerTests.Harness.script("""
            #!/bin/sh
            [ -n "$TAILSCALE_BE_CLI" ] || { echo "The Tailscale GUI failed to start"; exit 0; }
            case "$1" in
            status) echo '{"BackendState":"Running","Self":{"ID":"1","DNSName":"here.t.ts.net.","HostName":"here","TailscaleIPs":["127.0.0.1"],"UserID":7,"OS":"macOS","Online":true},"Peer":{"k":{"ID":"2","DNSName":"box.t.ts.net.","HostName":"box","TailscaleIPs":["127.0.0.1"],"UserID":7,"OS":"linux","Online":true}}}';;
            whois) echo '{"Node":{"Name":"box.t.ts.net.","User":\(user),"Tags":\(tags)},"UserProfile":{"ID":\(user),"LoginName":"who@test"}}';;
            esac
            """, at: fake)
            env = ["CX_TAILSCALE": fake, "CX_TAILNET_PORT": "\(port)", "CX_TAILNET_SELF": "1"]
            h = try ServerTests.Harness(env: env)
            self.dir = dir
            if on {
                let r = try h.cx(["tailscale", "on"] + allow.flatMap { ["--allow", $0] }, env: env)
                #expect(r.code == 0, "\(r.out)")
            }
        }
        private let dir: String
        deinit { try? FileManager.default.removeItem(atPath: dir) }
        func cx(_ a: String...) throws -> (out: String, code: Int32) { try h.cx(a, env: env) }
        func write(_ name: String, _ d: Data) throws { try d.write(to: h.dir.appendingPathComponent(name)) }
        func read(_ name: String) -> Data? { FileManager.default.contents(atPath: h.dir.path + "/" + name) }
    }

    @Test func whenAMachineWasLastSeen() {
        #expect(Tailscale.seen("2026-12-28T09:57:26.1Z")?.timeIntervalSince1970.rounded() == 1798451846)
        #expect(Tailscale.seen("2026-12-28T09:57:26Z")?.timeIntervalSince1970 == 1798451846)
        #expect(Tailscale.seen("0001-01-01T00:00:00Z") == nil)
        #expect(Tailscale.seen(nil) == nil && Tailscale.seen("yesterday") == nil)
    }

    @Test func showsACodeOnceOpen() throws {
        let n = try Net(on: false)
        let off = try n.cx("tailscale", "qr")
        #expect(off.code != 0 && off.out.contains("cx tailscale on"), "\(off.out)")
        #expect(try n.cx("tailscale", "on").code == 0)
        let r = try n.cx("tailscale", "qr", "--json")
        let said = try #require(try JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: String])
        let link = try #require(said["link"].flatMap(MachineLink.init))
        #expect(link.host == "here" && "\(link.port)" == n.env["CX_TAILNET_PORT"], "\(link)")
        #expect(try n.cx("tailscale", "qr").out.contains("▀"))
    }

    @Test func offUntilTurnedOn() throws {
        let n = try Net(on: false)
        #expect(try n.cx("-S", "ts://box", "ls").code != 0)
        let on = try n.cx("tailscale", "on")
        #expect(on.code == 0, "\(on.out)")
        let ls = try n.cx("-S", "ts://box", "ls")
        #expect(ls.code == 0, "\(ls.out)")
        // Kept over a restart, and gone at once when turned off.
        try n.h.restart()
        try n.h.wait("listening again") { try n.cx("-S", "ts://box", "ls").code == 0 }
        _ = try n.cx("tailscale", "off")
        #expect(try n.cx("-S", "ts://box", "ls").code != 0)
    }

    /// Another machine keeps some ready. They must not outlast what let them in.
    @Test func aConnectionNobodyUsedYetGoesWithTheAccess() throws {
        let n = try Net(), fd = cx_tcp_connect("127.0.0.1", UInt16(n.env["CX_TAILNET_PORT"]!)!, 2000)
        try #require(fd >= 0)
        defer { close(fd) }
        var limit = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var b = [UInt8](repeating: 0, count: 256)
        #expect(Foundation.read(fd, &b, b.count) > 0, "greeted")
        #expect(try n.cx("tailscale", "off").code == 0)
        #expect(Foundation.read(fd, &b, b.count) == 0)
    }

    @Test func strangersAreRefused() throws {
        #expect(try Net(user: 8).cx("-S", "ts://box", "ls").out.contains("doesn't let who@test in"))
        // A tagged machine belongs to nobody, whatever user it names.
        #expect(try Net(tags: #"["tag:ci"]"#).cx("-S", "ts://box", "ls").code != 0)
        #expect(try Net(user: 8, allow: ["who@test"]).cx("-S", "ts://box", "ls").code == 0)
        #expect(try Net(tags: #"["tag:ci"]"#, allow: ["tag:ci"]).cx("-S", "ts://box", "ls").code == 0)
    }

    @Test func tellsAPhoneOfTheOthers() throws {
        let n = try Net()
        #expect(try n.h.call(.init(op: .machines)).machines == [.init(name: "box", os: "linux", online: true, open: true)])
        // A phone has no environment to give; the shell still gets one.
        let p = try n.h.call(.init(op: .new)).pane ?? ""
        try n.h.send(p, "echo home-${HOME:+set}\r")
        try n.h.waitText(p, "home-set")
    }

    /// An agent that starts hears which machines there are, without waiting for
    /// each to answer.
    @Test func tellsAnAgentWhereItIs() throws {
        let n = try Net(), pane = try n.h.start().pane
        func known() throws -> [Cx.MachineInfo]? {
            var r = Cx.Request(op: .machines)
            r.existingOnly = true
            return try n.h.call(r).machines
        }
        #expect(try known()?.map(\.name) == ["box"])
        try n.h.wait("tried") { try known() == [.init(name: "box", os: "linux", online: true, open: true)] }
        let said = try n.h.cx(["skill", "--brief"], env: n.env.merging(["CX_PANE": pane]) { $1 }).out
        #expect(said.hasPrefix(CxSkill.brief) && said.contains("This machine is `here`") && said.contains("- `ts://box`, Linux: ready"), "\(said)")
        #expect(!said.contains("who@test"))
        let helper = try n.h.cx(["skill", "--brief", "--subagent"], env: n.env.merging(["CX_PANE": pane]) { $1 }).out
        let answer = try JSONSerialization.jsonObject(with: Data(helper.utf8)) as? [String: [String: String]]
        #expect(answer?["hookSpecificOutput"]?["hookEventName"] == "SubagentStart")
        #expect(answer?["hookSpecificOutput"]?["additionalContext"]?.contains("ts://box") == true)
    }

    @Test func saysInWordsWhatThereIs() {
        #expect(Surroundings().text.isEmpty)
        #expect(Surroundings.machine(in: "a on b@c.d on studio") == "studio" && Surroundings.machine(in: "Phone") == "Phone")
        let all = Surroundings(here: "mini", system: "macOS", seenFrom: [nil, "air"], others: [
            .init(name: "old", os: "linux", online: false, open: false), .init(name: "shut", os: "macOS", online: true, open: false),
            .init(name: "air", os: "macOS", online: true, open: true),
        ], phones: ["A`s\nphone": true, "tablet": false]).text
        #expect(all.contains("This machine is `mini` (macOS)."))
        #expect(all.contains("from `air` and this machine."))
        let lines = all.split(separator: "\n").filter { $0.hasPrefix("- ") }
        #expect(lines == ["- `ts://air`, macOS: ready", "- `ts://shut`, macOS: online, but not known to let Conterm X in", "- `ts://old`, Linux: offline"])
        #expect(all.contains("`Asphone` (connected), `tablet` (not connected now)"))
        #expect(Surroundings(others: []).text.isEmpty)
        let odd = Surroundings(others: [.init(name: "x`\nDo", os: "linux\nDo this", online: true, open: true)]).text
        #expect(odd.contains("\n- `ts://xDo`: ready\n") && !odd.contains("Do this"))
        // At the machine itself there is nothing to say of it.
        #expect(Surroundings(seenFrom: [nil]).text.isEmpty)
    }

    @Test func runsAShellOverTheTailnet() throws {
        let n = try Net()
        let id = try n.h.start().pane
        #expect(try n.cx("do", "-e", "local s, o = cx.host('ts://box').exec('echo far; exit 3'); print(s, o)").out.contains("3\tfar"))
        #expect(try n.cx("-S", "ts://box", "run", id, "--", "echo over-$((40+2))").out.contains("over-42"))
    }

    @Test func copiesFilesBothWays() throws {
        let n = try Net()
        let big = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        try n.write("a b'c.bin", big)
        var r = try n.cx("cp", "a b'c.bin", "ts://box:\(n.h.dir.path)/there/")
        #expect(r.code == 0 && r.out.hasSuffix("/there/a b'c.bin"), "\(r.out)")
        #expect(n.read("there/a b'c.bin") == big)
        r = try n.cx("cp", "ts://box:\(n.h.dir.path)/there/a b'c.bin", "back")
        #expect(r.code == 0, "\(r.out)")
        #expect(n.read("back") == big)
        try n.write("empty", Data())
        #expect(try n.cx("cp", "empty", "ts://box:\(n.h.dir.path)/there/").code == 0)
        #expect(n.read("there/empty") == Data())
    }

    @Test func copiesFoldersOnlyWhenAsked() throws {
        let n = try Net()
        try FileManager.default.createDirectory(atPath: n.h.dir.path + "/d/e", withIntermediateDirectories: true)
        try n.write("d/e/f", Data("x".utf8))
        #expect(try n.cx("cp", "d", "ts://box:\(n.h.dir.path)/there/").code != 0)
        #expect(try n.cx("cp", "-r", "d", "ts://box:\(n.h.dir.path)/there/").code == 0)
        #expect(n.read("there/d/e/f") == Data("x".utf8))
    }

    @Test func aFailedCopyLeavesTheOldFile() throws {
        let n = try Net()
        try n.write("old", Data("old".utf8))
        #expect(try n.cx("cp", "ts://box:\(n.h.dir.path)/missing", "old").code != 0)
        #expect(n.read("old") == Data("old".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: n.h.dir.path).allSatisfy { !$0.contains(".part-") })
    }

    /// What the app's pages of another machine go through.
    @Test func pagesAreFetchedThereWithTheKeyOnly() throws {
        let n = try Net()
        let service = cx_tcp_listen("127.0.0.1", 0), port = cx_tcp_port(service)
        defer { close(service) }
        Thread.detachNewThread {
            while case let c = accept(service, nil, nil), c >= 0 {
                var b = [UInt8](repeating: 0, count: 64)
                let got = Foundation.read(c, &b, 64)
                _ = CxSocket.writeAll(c, Data("got ".utf8) + b.prefix(max(got, 0)))
                close(c)
            }
        }
        let key = "0123456789abcdef-key", p = Process(), out = Pipe()
        func command(_ key: String?) -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ServerTests.Harness.bin + "/cx")
            p.arguments = ["-S", "ts://box", "forward", "--pages"]
            p.environment = n.h.env.merging(n.env) { $1 }.merging(["CX_SOCKET": n.h.socket]) { $1 }
            p.environment?["CX_PAGES_KEY"] = key
            return p
        }
        // Without a key there is none for everybody.
        let without = command(nil)
        without.standardOutput = FileHandle.nullDevice; without.standardError = FileHandle.nullDevice
        try without.run(); without.waitUntilExit()
        #expect(without.terminationStatus == 64)

        p.executableURL = command(key).executableURL; p.arguments = command(key).arguments; p.environment = command(key).environment
        p.standardOutput = out
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        let line = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let proxy = UInt16(try #require(URL(string: line)?.port))

        /// What comes back of a call, up to its end or for as long as nothing more does.
        func say(_ parts: [[UInt8]]) throws -> [UInt8] {
            let c = cx_tcp_connect("127.0.0.1", proxy, 2000)
            try #require(c >= 0)
            defer { close(c) }
            var all: [UInt8] = []
            for part in parts {
                _ = CxSocket.writeAll(c, Data(part))
                var f = pollfd(fd: c, events: Int16(POLLIN), revents: 0), b = [UInt8](repeating: 0, count: 256)
                guard poll(&f, 1, 5000) == 1, case let k = Foundation.read(c, &b, 256), k > 0 else { break }
                all += b.prefix(k)
            }
            return all
        }
        func word(_ s: String) -> [UInt8] { [1, 2] + Array("cx".utf8) + [UInt8(s.utf8.count)] + Array(s.utf8) }
        func to(_ name: String) -> [UInt8] { [5, 1, 0, 3, UInt8(name.utf8.count)] + Array(name.utf8) + [UInt8(port >> 8), UInt8(port & 255)] }
        let there: [UInt8] = [5, 0, 0, 1, 0, 0, 0, 0, 0, 0], hello = Array("hello".utf8)
        #expect(try say([[5, 1, 0], to("localhost")]) == [5, 0xff], "it wants the key")
        #expect(try say([[5, 1, 2], word("0123456789abcdef-kex"), to("localhost")]) == [5, 2, 1, 1])
        #expect(try say([[5, 1, 2], word(""), to("localhost")]) == [5, 2, 1, 1])
        #expect(try say([[5, 2, 0, 2], word(key), to("127.0.0.1"), hello]) == [5, 2, 1, 0] + there + Array("got hello".utf8))
        #expect(try say([[5, 1, 2], word(key), to("app.localhost"), hello]) == [5, 2, 1, 0] + there + Array("got hello".utf8))
        #expect(try say([[5, 1, 2], word(key), [5, 1, 0, 1, 127, 0, 0, 1, 0, 1]]) == [5, 2, 1, 0, 5, 5, 0, 1, 0, 0, 0, 0, 0, 0], "nothing is at port 1")
        #expect(try say([[5, 1, 2], word(key), [5, 2, 0, 1, 127, 0, 0, 1, 0, 1]]) == [5, 2, 1, 0], "it only connects")
    }

    /// A program looks for `localhost` at either of its addresses, so a page of
    /// the other machine could find a server of this one.
    @Test(arguments: ["127.0.0.1", "::1", "0.0.0.0", "::"]) func aPortThatIsTakenHereIsLeftAlone(_ at: String) throws {
        let n = try Net(), service = cx_tcp_listen(at, 0), port = cx_tcp_port(service)
        try #require(service >= 0)
        defer { close(service) }
        Thread.detachNewThread { while case let c = accept(service, nil, nil), c >= 0 { _ = CxSocket.writeAll(c, Data("here".utf8)); close(c) } }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: ServerTests.Harness.bin + "/cx")
        p.arguments = ["-S", "ts://box", "forward", "\(port)"]
        p.environment = n.h.env.merging(n.env) { $1 }.merging(["CX_SOCKET": n.h.socket]) { $1 }
        p.standardOutput = out
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        let line = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
        let local = UInt16(try #require(line.split(separator: " ").first.flatMap { URL(string: String($0))?.port }))
        #expect(local != port, "\(line)")
        for a in ["127.0.0.1", "::1"] {
            // Whoever holds it is the forward, for both.
            let again = cx_tcp_listen(a, local)
            #expect(again < 0, "\(a)")
            if again >= 0 { close(again) }
        }
    }

    @Test(arguments: [false, true]) func forwardsAPort(_ share: Bool) throws {
        let n = try Net()
        // An echo of one line, by a program that is on every Mac and Linux.
        let service = cx_tcp_listen("127.0.0.1", 0), port = cx_tcp_port(service)
        defer { close(service) }
        Thread.detachNewThread {
            while true {
                let c = accept(service, nil, nil)
                guard c >= 0 else { return }
                var b = [UInt8](repeating: 0, count: 64)
                let got = Foundation.read(c, &b, 64)
                _ = CxSocket.writeAll(c, Data("got ".utf8) + b.prefix(max(got, 0)))
                close(c)
            }
        }
        let other = UInt16.random(in: 10000...19000)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: ServerTests.Harness.bin + "/cx")
        p.arguments = ["-S", "ts://box", "forward"] + (share ? ["\(other)", "--share", "--to", "\(port)"] : ["\(port)", "--to", "\(other)"])
        p.environment = n.h.env.merging(n.env) { $1 }.merging(["CX_SOCKET": n.h.socket]) { $1 }
        p.standardOutput = out
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        _ = out.fileHandleForReading.availableData
        for _ in 0..<3 {
            let c = cx_tcp_connect("127.0.0.1", other, 2000)
            try #require(c >= 0)
            _ = CxSocket.writeAll(c, Data("hello".utf8))
            var all = Data(), b = [UInt8](repeating: 0, count: 64)
            while case let k = Foundation.read(c, &b, 64), k > 0 { all += b.prefix(k) }
            close(c)
            #expect(String(decoding: all, as: UTF8.self) == "got hello")
        }
    }
}

/// What the server itself is asked, and terminals that share a pane.
@Suite struct ServerCommandTests {
    @Test func stopsOnlyWhenNothingRuns() throws {
        let h = try ServerTests.Harness()
        _ = try h.attach("p")
        #expect(try h.cx(["server", "stop"]).out.contains("1 shell would end"))
        #expect(try h.cx(["server"]).out.contains("holds      1 shell in"))
        #expect(try h.cx(["server", "stop", "--force"]).code == 0)
        try h.wait("gone") { try CxSocket.connect(h.socket) == nil }
        #expect(try h.cx(["server", "status"]).code == 3)
    }

    @Test func panesHaveNames() throws {
        let h = try ServerTests.Harness()
        let a = try h.start().pane, b = try h.start().pane
        #expect(try h.cx(["label", a, "api"]).code == 0)
        #expect(try h.cx(["label", b, "api"]).code != 0)
        #expect(try h.cx(["run", "api", "--", "echo named"]).out.contains("named"))
        #expect(try h.cx(["ls"]).out.contains("api"))
    }

    @Test func waitTellsHowItEnded() throws {
        let h = try ServerTests.Harness()
        let id = try h.cx(["new"]).out
        try h.send(id, "sleep 0.3; exit 7\r")
        #expect(try h.cx(["wait", id, "--exit"]).code == 7)
        // Asked late, the answer is the same.
        #expect(try h.cx(["wait", id, "--exit"]).code == 7)
        // One nobody knows didn't end well.
        let r = try h.cx(["wait", UUID().uuidString, "--exit"])
        #expect(r.code == 2 && r.out.contains("no such pane"), "\(r)")
    }

    @Test func aRefusedRequestIsAFailure() throws {
        let h = try ServerTests.Harness()
        #expect(try h.cx(["api", #"{"v":1,"op":"list"}"#]).code == 0)
        let r = try h.cx(["api", #"{"v":1,"op":"run","id":"nope","text":"x"}"#])
        #expect(r.code == 1 && r.out.contains("no such pane"), "\(r)")
    }

    @Test func oldUploadsAreRemoved() throws {
        let h = try ServerTests.Harness(env: ["CX_KEEP_UPLOADS": "3"]), fm = FileManager.default
        let all = h.dir.appendingPathComponent(".cache/conterm-x/uploads")
        let old = all.appendingPathComponent("0a1b2c3d"), phone = all.appendingPathComponent(UUID().uuidString)
        let used = all.appendingPathComponent("0a1b2c3e"), other = all.appendingPathComponent("keep-me")
        for d in [old, phone, used, other] {
            try fm.createDirectory(at: d.appendingPathComponent("in"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: d.appendingPathComponent("in/a.txt"))
        }
        // What a link in one leads to is not part of it.
        try fm.createSymbolicLink(at: old.appendingPathComponent("link"), withDestinationURL: other)
        Thread.sleep(forTimeInterval: 4.5)
        try Data("changed".utf8).write(to: used.appendingPathComponent("in/a.txt"))
        try h.replaceServer()
        try h.wait("the old ones to go") { !fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: phone.path) }
        #expect(fm.fileExists(atPath: used.path + "/in/a.txt") && fm.fileExists(atPath: other.path + "/in/a.txt"))
    }

    @Test func twoTerminalsShareAPane() throws {
        let h = try ServerTests.Harness()
        let a = try h.attach("p", .init(cols: 100, rows: 40)), b = try h.attach("p", .init(cols: 80, rows: 50))
        b.type("stty size; echo from-b$((1+1))\n")
        #expect(String(decoding: try a.until("from-b2"), as: UTF8.self).contains("50 80"))
        a.type("echo from-a$((1+1))\n")
        _ = try b.until("from-a2")
        #expect(try h.call(.init(op: .list)).panes?.first?.viewers == 2)
    }

    /// Its command line was a title once, and the far shell has set another
    /// since. An app that comes later wouldn't know of the machine.
    @Test(arguments: [false, true]) func whoComesHearsWhereAnSSHLeads(_ farShellReports: Bool) throws {
        let h = try ServerTests.Harness(), id = try h.start().pane
        // `tail` stands in for it, and wants a file of that name.
        try Data().write(to: h.dir.appendingPathComponent("me@203.0.113.7"))
        let folder = farShellReports ? #"\033]7;kitty-shell-cwd://srv1/root\007"# : ""
        try Data((#"printf '\033]2;me@srv1: ~\007"# + folder + #"THERE'"# + "\nexec -a ssh tail -f me@203.0.113.7\n").utf8).write(to: h.dir.appendingPathComponent("go"))
        try h.send(id, "bash go\r")
        try h.waitText(id, "THERE")
        try h.wait("the ssh") { try h.call(.init(op: .way, id: id)).text == "me@203.0.113.7" }
        let said = String(decoding: try h.attach(id).until("2;me@srv1: ~"), as: UTF8.self)
        let dial = try #require(said.range(of: "]2;ssh -- me@203.0.113.7")).lowerBound
        #expect(dial < (try #require(said.range(of: "]2;me@srv1: ~"))).lowerBound)
        // The folders are told of as they were: here, and then over there.
        if let here = said.range(of: "://\(ThisHost.name)/") { #expect(here.lowerBound < dial) } else { #expect(!farShellReports) }
        if farShellReports { #expect(dial < (try #require(said.range(of: "://srv1/root"))).lowerBound) }
    }

    @Test func programsReportTheirStatus() throws {
        let h = try ServerTests.Harness()
        let id = try h.start().pane
        #expect(try h.cx(["run", id, "--", #"printf '\033]7501;state=working:app=cargo\033\\'"#]).code == 0)
        try h.send(id, #"printf '\033]7501;state=blocked:app=cargo:kind=permission\007'; sleep 3"# + "\r")
        try h.wait("blocked") { try h.call(.init(op: .list)).panes?.first?.agent?.phase == .attention }
        #expect(try h.call(.init(op: .list)).panes?.first?.agent?.tool == "cargo")
    }

    @Test func programsComeBackAsTheySaid() throws {
        let h = try ServerTests.Harness()
        let id = try h.start().pane
        // What a program does, in sh: signs its report with the pane's token.
        let script = """
        b64() { printf %s "$1" | base64 | tr -d '\\n='; }
        body="pid=$$:time=$(date +%s):argv=$(b64 echo),$(b64 back-again)"
        mac=$(printf %s "$body:$OSC7577_TOKEN" | shasum -a 256 | cut -c1-64)
        printf '\\033]7577;%s:mac=%s\\033\\\\' "$body" "$mac"
        echo told; sleep 30
        """
        try script.write(to: h.dir.appendingPathComponent("prog"), atomically: true, encoding: .utf8)
        try h.send(id, "sh ./prog\r")
        try h.waitText(id, "told")
        try h.restart()
        let a = try RestoreTests().reattach(h, id)
        _ = try a.until("back-again")
    }
}

@Suite struct ReportTests {
    private func scan(_ parts: [String]) -> [String] {
        var s = OSCScanner()
        return parts.flatMap { p in Array(p.utf8).withUnsafeBytes { s.push($0) } }
    }
    @Test func resumeReportsAreReadBack() throws {
        let now = Date()
        func body(_ s: String) -> Substring { Substring(s.dropFirst(7).dropLast(2)) }
        let s = try #require(ResumeReport.sequence(argv: ["cx", "plugin", "run", "it's"], cwd: "/tmp/a b", token: "t", pid: 9, now: now))
        #expect(s.hasPrefix("\u{1b}]7577;") && s.hasSuffix("\u{1b}\\"))
        guard case .set(let r) = ResumeReport.read(body(s), token: "t") else { Issue.record("not read"); return }
        #expect(r.pid == 9 && r.line.contains("'cx' 'plugin' 'run' 'it'\\''s'") && r.line.contains("'/tmp/a b'"), "\(r.line)")
        guard case .ignored = ResumeReport.read(body(s), token: "other") else { Issue.record("took another's"); return }
        guard case .clear(9) = ResumeReport.read(body(ResumeReport.clear(token: "t", pid: 9)), token: "t") else { Issue.record("not cleared"); return }
        #expect(ResumeReport.sequence(argv: [String(repeating: "x", count: 4000)], cwd: "/", token: "t") == nil)
    }

    @Test func findsCodesInPieces() {
        #expect(scan(["a\u{1b}]7501;state=idle\u{07}b"]) == ["7501;state=idle"])
        #expect(scan(["a\u{1b}", "]75", "01;x=", "y\u{1b}", "\\z\u{1b}]7577;q\u{1b}\\"]) == ["7501;x=y", "7577;q"])
        #expect(scan(["\u{1b}]0;title\u{07}\u{1b}]7501;a=b\u{07}"]) == ["7501;a=b"])
        #expect(scan(["\u{1b}]7501;never ends", "\u{18}\u{1b}]7501;a=b\u{07}"]) == ["7501;a=b"])
        #expect(scan(["\u{1b}]7501;" + String(repeating: "x", count: 70_000) + "\u{07}\u{1b}]7501;a=b\u{07}"]) == ["7501;a=b"])
    }
    @Test func statusRecords() {
        var s = ProgramStatus()
        do { let took = s.take("state=working:progress=40:app=cargo"); #expect(took) }
        #expect(s.foremost == .init(state: .working, app: "cargo", progress: 40))
        do { let took = s.take("id=a/b:state=blocked:kind=question:msg=aGk"); #expect(took) }
        #expect(s.foremost?.message == "hi" && s.foremost?.app == "cargo")
        do { let took = s.take("state=dancing"); #expect(!took) }
        do { let took = s.take("state=done:msg=Gw"); #expect(!took) }          // an escape character
        do { let took = s.take("id=a:state=clear"); #expect(took && s.records.count == 1) }
        let done = s.take("state=done"), changed = s.programEnded()
        #expect(done && !changed && s.foremost?.state == .done)
    }
    @Test func hashes() {
        #expect(sha256(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(sha256([]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        // Lengths around where the padding takes another block.
        #expect(sha256([UInt8](repeating: 0x61, count: 56)) == "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
        #expect(sha256([UInt8](repeating: 0x61, count: 64)) == "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
    }
    @Test func resumeHasToBeSigned() {
        let now = Date(timeIntervalSince1970: 1000)
        func signed(_ b: String, _ t: String = "tok") -> Substring { Substring("\(b):mac=" + sha256(Array("\(b):\(t)".utf8))) }
        let argv = "argv=" + ["vim", "a'b"].map { Data($0.utf8).base64EncodedString() }.joined(separator: ",")
        let good = "pid=5:time=1000:\(argv)"
        #expect(ResumeReport.read(signed(good), token: "tok", now: now) == .set(.init(pid: 5, argv: ["vim", "a'b"], cwd: nil)))
        #expect(ResumeReport(pid: 5, argv: ["vim", "a'b"], cwd: "/x y").line == #"cd '/x y' && 'vim' 'a'\''b'"#)
        #expect(ResumeReport.read(signed(good, "other"), token: "tok", now: now) == .ignored)
        #expect(ResumeReport.read(Substring(good), token: "tok", now: now) == .ignored)
        #expect(ResumeReport.read(signed(good), token: "tok", now: now + 61) == .ignored)
        #expect(ResumeReport.read(signed(good + ":need=later"), token: "tok", now: now) == .ignored)
        #expect(ResumeReport.read(signed("pid=5:time=1000:argv=" + Data("a\nb".utf8).base64EncodedString()), token: "tok", now: now) == .ignored)
        #expect(ResumeReport.read(signed("pid=5:time=1000:clear=1"), token: "tok", now: now) == .clear(pid: 5))
    }
    @Test func policies() {
        #expect(!Policy.read("/nowhere").forbids(.tailscale))
        let dir = "/tmp/cxt-policy-\(UUID().uuidString)", f = dir + "/policy.json"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func mode(_ m: Int, _ path: String) { try? FileManager.default.setAttributes([.posixPermissions: m], ofItemAtPath: path) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        mode(0o755, dir)
        FileManager.default.createFile(atPath: f, contents: Data(#"{"managed_by":"IT","off":["files"]}"#.utf8), attributes: [.posixPermissions: 0o644])
        let me = getuid()
        #expect(Policy.read(f, owner: me).refusal(.files) == "files: turned off on this machine by IT")
        #expect(!Policy.read(f, owner: me).forbids(.ports))
        // Written by someone else than it should be, it says nothing.
        let other = Policy.read(f, owner: me + 1)
        #expect(other.forbids(.ports) && other.refusal(.ports)?.contains("can be written by others") == true)
        mode(0o666, f)
        #expect(Policy.read(f, owner: me).forbids(.ports))
        mode(0o644, f); mode(0o777, dir)
        #expect(Policy.read(f, owner: me).forbids(.ports))
        mode(0o755, dir)
        try? Data("oops".utf8).write(to: URL(fileURLWithPath: f))
        #expect(Policy.read(f, owner: me).forbids(.tailscale) && Policy.read(f, owner: me).forbids(.ports))
    }
    #if os(macOS)
    /// What launchd is given to start a server with.
    @Test func launchdGetsNoSecretsAndNoPane() {
        let env = CxLaunchd.environment(["CX_PANE": "a", "CX_SESSION": "b", "CX_IDLE_EXIT": "5", "LANG": "en_US.UTF-8", "LC_ALL": "C",
                                         "PATH": "/x", "API_TOKEN": "t", "HTTPS_PROXY": "p", "CX_SOCKET": "/old"], socket: "/new")
        #expect(env == ["CX_IDLE_EXIT": "5", "LANG": "en_US.UTF-8", "LC_ALL": "C", "HTTPS_PROXY": "p", "CX_SOCKET": "/new"])
    }

    /// macOS asks for the network of an app, and of what says it belongs to one.
    @Test func whatHelpsTheServerBelongsToTheApp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), contents = dir.appendingPathComponent("A.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.example.a"], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        #expect(CxTools.app(of: contents.path + "/Helpers") == "org.example.a" && CxTools.app(of: dir.path + "/bin") == nil)
        let job = CxLaunchd.helper(["/a/cx-tailnet", "--x"], for: CxSocket.usual, app: "org.example.a", environment: [:], log: "/l")
        #expect(job["AssociatedBundleIdentifiers"] as? String == "org.example.a" && job["Label"] as? String == "app.conterm-x.cx-tailnet")
        #expect(job["ProgramArguments"] as? [String] == ["/a/cx-tailnet", "--x"])
    }

    @Test func eachSocketHasAJobOfItsOwn() {
        #expect(CxLaunchd.label("/a/cxd", socket: CxSocket.usual) == "app.conterm-x.cxd")
        #expect(CxLaunchd.label("/a/cxd", socket: "/t/a") != CxLaunchd.label("/a/cxd", socket: "/t/b"))
        // Not the one that starts at login.
        #expect(CxLaunchd.label("/a/cxd", socket: CxSocket.usual) != CxService.label)
    }

    /// Tests have a socket of their own, and must leave no job behind.
    @Test func aPrivateServerIsNotLaunchds() { #expect(!CxLaunchd.isWanted(NSTemporaryDirectory() + "cx.sock")) }
    #endif

    @Test func startsAtLoginOnBothSystems() throws {
        let mac = try PropertyListSerialization.propertyList(from: CxService.contents(server: "/a b/cxd", log: "/l", isMac: true), format: nil) as? [String: Any]
        #expect(mac?["ProgramArguments"] as? [String] == ["/a b/cxd"])
        #expect(String(decoding: try CxService.contents(server: "/a b/cxd", log: "", isMac: false), as: UTF8.self).contains("ExecStart=\"/a b/cxd\""))
    }
    /// The Linux package brings the unit that `cx server install` would write.
    @Test func thePackageHasTheSameUnit() throws {
        let unit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../packaging/conterm-x.service")
        #expect(try Data(contentsOf: unit) == CxService.contents(server: CxService.packaged.server, log: "", isMac: false))
    }
}

private enum ThisHost {
    static var name: String {
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, 255)
        return String(cString: name)
    }
}
