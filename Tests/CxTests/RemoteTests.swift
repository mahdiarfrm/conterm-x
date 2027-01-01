import CxCore
import Foundation
import Testing

/// `cx -S host`, with a stand-in for ssh that runs the command here against
/// a second server.
@Suite struct RemoteTests {
    typealias Harness = ServerTests.Harness

    struct Pair {
        let here: Harness, there: Harness
        let ssh: String
        /// `env` is for the server here, which reaches the other by itself.
        init(home: Bool = false, env: [String: String] = [:], far: [String: String] = [:]) throws {
            there = try Harness(home: home, env: far)
            ssh = there.dir.path + "/ssh"
            here = try Harness(env: ["CX_SSH": ssh].merging(env) { $1 })
            // The last argument is the command, as sshd would get it. A login
            // that greets, and a network that can be down.
            try Harness.script("""
            #!/bin/sh
            for last; do :; done
            echo "$@" >> '\(there.dir.path)/calls'
            if [ -e '\(there.dir.path)/down' ]; then echo "noise" >&2; echo "ssh: connect to host box: Network is down" >&2; exit 255; fi
            echo "Welcome to box"
            exec env -i HOME='\(there.dir.path)' USER="$USER" SHELL=/bin/zsh PATH='\(Harness.bin)':/usr/bin:/bin CX_SOCKET='\(there.socket)' /bin/sh -c "$last"
            """, at: ssh)
            // Where it is looked for first. An installed app would come next.
            let tools = there.dir.path + "/.local/share/conterm-x"
            try FileManager.default.createDirectory(atPath: tools, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: tools + "/Helpers", withDestinationPath: Harness.bin)
        }
        func cx(_ a: String...) throws -> (out: String, code: Int32) {
            try here.cx(["-S", "box"] + a, env: ["CX_SSH": ssh])
        }
    }

    @Test func everythingWorksOnTheOtherMachine() throws {
        let t = try Pair()
        try FileManager.default.createDirectory(atPath: t.there.dir.path + "/proj", withIntermediateDirectories: true)
        let p = try t.cx("new", "far", "--cwd", "~/proj", "-e", "SHELL=/bin/zsh", "-e", "GHOSTTY_RESOURCES_DIR=\(Harness.resources)").out
        #expect(try t.there.call(.init(op: .list)).panes?.map(\.id) == [p])
        #expect(try t.here.call(.init(op: .list)).panes?.isEmpty == true)
        let r = try t.cx("run", p, "pwd; echo $HOME; false")
        #expect(r.code == 1)
        #expect(r.out == "\(t.there.real)/proj\n\(t.there.dir.path)")
        #expect(try t.cx("rename", "far", "farther").code == 0)
        #expect(try t.cx("sessions").out.hasSuffix("farther"))
        #expect(try t.cx("split", p).code == 0)
        #expect(try t.cx("end", "farther").code == 0)
    }

    @Test func refusesWhatOnlyMakesSenseHere() throws {
        let t = try Pair()
        #expect(try t.here.cx(["-S", "box", "read"], pane: UUID().uuidString, env: ["CX_SSH": t.ssh]).code == 64)
        #expect(try t.here.cx(["-S", "-oProxyCommand=x", "ls"]).code == 64)
        #expect(try t.cx("new", "--cwd", "proj").code == 64)
        #expect(throws: (any Error).self) { try CxRemote.connect("-oProxyCommand=x") }
    }

    @Test func attachComesBackAfterTheNetwork() throws {
        let t = try Pair()
        let far = try t.there.start("echo FAR-SHELL").pane
        try t.there.waitText(far, "FAR-SHELL\n")
        // The attached terminal is a pane of the server here.
        let near = try t.here.start("CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far)").pane
        try t.here.waitText(near, "FAR-SHELL\n")
        try "".write(toFile: t.there.dir.path + "/down", atomically: true, encoding: .utf8)
        let client = try #require(try t.there.call(.init(op: .list)).panes?.first)
        #expect(client.attached)
        // Only the joining process of this pair, by its server's socket.
        try killProxy(of: t)
        try t.here.waitText(near, "[lost box, reconnecting")
        #expect(try t.there.call(.init(op: .list)).panes?.first?.attached == false)
        try t.there.send(far, "echo MEANWHILE\r")
        try FileManager.default.removeItem(atPath: t.there.dir.path + "/down")
        try t.here.waitText(near, "MEANWHILE\n")
        #expect(try !t.here.text(near).contains("reconnecting"))
        try t.here.send(near, "echo TYPED-$((1+1))\r")
        try t.there.waitText(far, "TYPED-2")
    }

    /// As after a laptop's sleep: the connection is open, and nobody is at its
    /// other end.
    @Test func attachNoticesThatNobodyAnswers() throws {
        let t = try Pair(), far = try t.there.start("echo FAR-SHELL").pane
        let near = try t.here.start("CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far)").pane
        try t.here.waitText(near, "FAR-SHELL\n")
        let pids = try proxies(of: t)
        #expect(pids.count == 1)
        for p in pids { sysKill(p, SIGSTOP) }
        defer { for p in pids { sysKill(p, SIGKILL) } }
        try t.here.send(near, "\r")
        // The one it makes then answers. Until its picture is there, what is typed
        // is dropped.
        try t.here.wait("another connection", timeout: 25) {
            guard try Set(proxies(of: t)).subtracting(pids).count == 1,
                  try t.there.call(.init(op: .clients)).clients?.filter({ $0.pane == far }).count == 2 else { return false }
            let text = try t.here.text(near)
            return text.contains("FAR-SHELL\n") && !text.contains("reconnecting")
        }
        try t.here.send(near, "echo TYPED-$((1+1))\r")
        try t.there.waitText(far, "TYPED-2")
        try t.here.waitText(near, "TYPED-2")
        #expect(try !t.here.text(near).contains("reconnecting"))
    }

    /// One that is only slow to take what is typed still says that it is there.
    @Test func aProgramThatDoesNotReadIsNotTakenForSilence() throws {
        let h = try Harness(), pane = try h.start("stty raw -echo; echo READY; sleep 60").pane
        try h.waitText(pane, "READY")
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        var r = Cx.Request(op: .attach, id: pane)
        r.size = .init(cols: 80, rows: 24)
        #expect(CxSocket.writeAll(fd, try Cx.frame(json: r)))
        #expect(CxSocket.writeAll(fd, Pulse.question))
        CxSocket.unblock(fd)
        // More than the program's input and the server's memory for it hold.
        var much = (0..<80).reduce(into: Data()) { d, _ in d += Cx.frame(.input, Data(repeating: 0x78, count: 1 << 20)) }
        while !much.isEmpty {
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&p, 1, 1000) > 0 else { break }
            CxSocket.writeSome(fd, &much)
        }
        #expect(!much.isEmpty)
        var pulse = Pulse(), buffer = [UInt8](repeating: 0, count: 1 << 16)
        let beat = Beat(), began = Pulse.now
        while Pulse.now - began < 5 { #expect(pulse.receive(from: fd, beat, into: &buffer, ask: {}, quiet: { _ in }) > 0) }
    }

    /// Much is pasted where nothing reads yet. The connection is slow, not gone,
    /// and all of it arrives.
    @Test func aLargePasteWaitsForTheProgram() throws {
        let t = try Pair(), n = 3 << 20
        let far = try t.there.start("stty raw -echo; echo READY; sleep 14; echo GOT-$(($(head -c \(n) | wc -c))); sleep 60").pane
        let near = try t.here.start("CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far)").pane
        try t.here.waitText(near, "READY")
        let pids = try proxies(of: t)
        let paste = String(repeating: "x", count: n)
        try t.here.send(near, paste)
        try t.there.wait("all of it", timeout: 40) { try t.there.text(far).contains("GOT-\(n)") }
        #expect(try proxies(of: t) == pids)
    }

    /// The words for the app are of the pane's own connection, not of a `cx` that
    /// somebody typed in it: nothing would take them back when that ends.
    @Test(arguments: [true, false]) func onlyThePanesOwnConnectionTellsTheApp(isTyped: Bool) throws {
        let t = try Pair(), far = try t.there.start("echo FAR-SHELL").pane
        let out = t.here.dir.path + "/out"
        // `script` gives it a terminal and keeps what it says.
        let own = isTyped ? "CONTERM_PANE_ID=$CX_PANE" : "-u CX_PANE CONTERM_PANE_ID=another"
        let run = "env \(own) CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far)"
        _ = try t.here.start(CxTools.isMac ? "script -q -t 0 '\(out)' \(run)" : "script -q -f -c \"\(run)\" '\(out)'")
        try t.here.wait("the far shell") { (try? String(decoding: Data(contentsOf: URL(fileURLWithPath: out)), as: UTF8.self))?.contains("FAR-SHELL") == true }
        let said = String(decoding: try Data(contentsOf: URL(fileURLWithPath: out)), as: UTF8.self)
        #expect(said.contains(Cx.Link.connecting.rawValue) == !isTyped)
    }

    /// The network can pause in the middle of a picture. A word for the app there
    /// would end it, and what is left of it would be shown as text.
    @Test func whatTheAppIsToldDoesNotCutAPicture() throws {
        let t = try Pair(), program = t.there.dir.path + "/picture"
        try "stty -echo; printf '\\033_Ga=T,f=100,m=1;AAAA'; read x; printf 'BBBB\\033\\\\DONE'; sleep 60".write(toFile: program, atomically: true, encoding: .utf8)
        let far = try t.there.start("sh '\(program)'").pane
        let file = t.here.dir.path + "/out"
        func said() -> String { (try? String(decoding: Data(contentsOf: URL(fileURLWithPath: file)), as: UTF8.self)) ?? "" }
        let run = "env -u CX_PANE CONTERM_PANE_ID=another CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far)"
        let near = try t.here.start(CxTools.isMac ? "script -q -t 0 '\(file)' \(run)" : "script -q -f -c \"\(run)\" '\(file)'").pane
        try t.here.wait("half of it") { said().contains("AAAA") }
        let pids = try proxies(of: t)
        for p in pids { sysKill(p, SIGSTOP) }
        try t.here.send(near, "\r")
        // Asked after a second, it has two and a half to answer.
        Thread.sleep(forTimeInterval: 5)
        for p in pids { sysKill(p, SIGCONT) }
        try t.here.wait("the rest") { said().contains("DONE") }
        #expect(said().contains("AAAABBBB\u{1b}\\DONE"))
        try t.here.wait("the words for the app") { said().contains(Cx.Link.quiet.rawValue) && said().contains(Cx.drawn) }
        #expect(said().components(separatedBy: Cx.Link.quiet.rawValue).last?.contains(Cx.Link.connected.rawValue) == true)
    }

    @Test func ctrlCGivesUpAndLeavesTheShell() throws {
        let t = try Pair(), far = try t.there.start().pane
        let near = try t.here.start("CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far); echo CODE-$?").pane
        try t.here.wait("attached") { try t.there.call(.init(op: .list)).panes?.first?.attached == true }
        try "".write(toFile: t.there.dir.path + "/down", atomically: true, encoding: .utf8)
        try killProxy(of: t)
        try t.here.waitText(near, "[lost box")
        try t.here.send(near, "\u{3}")
        try t.here.waitText(near, "CODE-253")
        #expect(try t.there.call(.init(op: .list)).panes?.count == 1)
    }

    @Test func attachWaitsForAHostThatIsDown() throws {
        let t = try Pair(), far = try t.there.start("echo FAR-SHELL").pane
        try "".write(toFile: t.there.dir.path + "/down", atomically: true, encoding: .utf8)
        let near = try t.here.start("CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far) --retry").pane
        try t.here.waitText(near, "[waiting for box")
        #expect(try t.here.text(near).contains("cannot reach Conterm X on box"))
        try FileManager.default.removeItem(atPath: t.there.dir.path + "/down")
        try t.here.send(near, "\r")
        try t.here.waitText(near, "FAR-SHELL\n")
        #expect(try !t.here.text(near).contains("waiting for"))
    }

    /// The app says it instead, so the terminal has none of it. Any key tries, and
    /// none gets to the shell.
    @Test func theAppSaysThatAHostIsDown() throws {
        let t = try Pair(), far = try t.there.start("echo FAR-SHELL; cat").pane, down = t.there.dir.path + "/down"
        try "".write(toFile: down, atomically: true, encoding: .utf8)
        let out = t.here.dir.path + "/out", run = "env -u CX_PANE CONTERM_PANE_ID=another CX_SSH='\(t.ssh)' '\(Harness.bin)/cx' -S box attach \(far) --retry"
        func said() -> String { (try? String(decoding: Data(contentsOf: URL(fileURLWithPath: out)), as: UTF8.self)) ?? "" }
        let near = try t.here.start(CxTools.isMac ? "script -q -t 0 '\(out)' \(run)" : "script -q -f -c \"\(run)\" '\(out)'").pane
        try t.here.wait("the word for the app") { said().contains(Cx.Link.waiting.rawValue) }
        #expect(!said().contains("waiting for") && !said().contains("cx: "))
        #expect(said().contains(Cx.because + "cannot reach Conterm X on box"))
        try FileManager.default.removeItem(atPath: down)
        try t.here.send(near, "qq")
        try t.here.waitText(near, "FAR-SHELL")
        try t.here.send(near, "typed\r")
        try t.there.wait("what is typed then") { try t.there.text(far).contains("typed") }
        #expect(try !t.there.text(far).contains("qq"))
    }

    /// The first that gets through to a machine brings back all that wait for it.
    @Test(.enabled(if: CxTools.isMac)) func oneThatGetsThroughWakesTheOthers() throws {
        func hears(_ r: Reached) -> Bool { var p = pollfd(fd: r.fd, events: Int16(POLLIN), revents: 0); return poll(&p, 1, 300) == 1 }
        let name = "box-\(UUID().uuidString)", one = Reached(name), other = Reached(name), elsewhere = Reached(name + "2")
        #expect(!hears(one))
        Reached.tell(name)
        #expect(hears(one) && hears(other) && !hears(elsewhere))
        one.took()
        #expect(!hears(one) && hears(other))
    }

    @Test func unreachableHostSaysWhy() throws {
        let t = try Pair()
        try "".write(toFile: t.there.dir.path + "/down", atomically: true, encoding: .utf8)
        #expect(try t.cx("ls").code == 1)
        let missing = t.here.dir.path + "/no-such-ssh"
        #expect(try t.here.cx(["-S", "box", "ls"], env: ["CX_SSH": missing]).code == 1)
    }

    /// A stand-in that answers as a machine of the given kind would.
    private func ask(_ says: String, status: Int = 0, _ args: String...) throws -> (out: String, code: Int32) {
        let h = try Harness(), ssh = h.dir.path + "/ssh"
        try Harness.script("#!/bin/sh\necho Welcome\n\(says.isEmpty ? "" : "echo '\(says)'")\nexit \(status)\n", at: ssh)
        return try h.cx(["-S", "box"] + args, env: ["CX_SSH": ssh])
    }

    @Test func hostWithoutTheToolsIsToldHowToGetThem() throws {
        let r = try ask("", status: 127, "ls")
        #expect(r.code == 1 && r.out.hasSuffix("cx -S box install"), "\(r)")
    }

    @Test func installKnowsWhereItCanGo() throws {
        #expect(try ask("cx-host Darwin arm64", "install").out.contains("install the Conterm X app there"))
        #expect(try ask("cx-host FreeBSD amd64", "install").out.contains("does not support"))
        #expect(try ask("cx-host Linux armv7l", "install").out.contains("armv7l"))
        #expect(try ask("cx-host Linux x86_64", "install").out.contains("no build for x86_64 Linux"))
        #expect(try ask("cx-host Linux x86_64", "install", "/no/such.tar.gz").code == 1)
    }

    /// The `cx proxy` that is a child of this pair's stand-in, found by the
    /// socket in its environment.
    private func killProxy(of t: Pair) throws {
        let pids = try proxies(of: t)
        #expect(pids.count == 1)
        for p in pids { sysKill(p, SIGKILL) }
    }
    private func proxies(of t: Pair) throws -> [pid_t] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        // Both print the environment after the command.
        p.arguments = [CxTools.isMac ? "-Ewwo" : "ewwo", "pid=,command=", "-U", String(getuid())]
        p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let mine = text.split(separator: "\n").filter { $0.contains("cx proxy") && $0.contains("CX_SOCKET=\(t.there.socket) ") || $0.contains("cx proxy") && $0.hasSuffix("CX_SOCKET=\(t.there.socket)") }
        return mine.compactMap { pid_t($0.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) }
    }

    @Test func aMissingMachineIsTriedLessAndLess() {
        #expect((0...3).allSatisfy { CxRemote.retryDelay(after: $0) == 5 })
        #expect(CxRemote.retryDelay(after: 5) == 20)
        #expect(CxRemote.retryDelay(after: 1000) == 120)
        #expect(CxRemote.retryDelay(after: 1000, to: "ts://box") == 20, "no login there takes it for an attack")
    }
}
