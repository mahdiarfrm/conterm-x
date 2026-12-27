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
        init(home: Bool = false, env: [String: String] = [:]) throws {
            there = try Harness(home: home)
            ssh = there.dir.path + "/ssh"
            here = try Harness(env: ["CX_SSH": ssh].merging(env) { $1 })
            // The last argument is the command, as sshd would get it. A login
            // that greets, and a network that can be down.
            try """
            #!/bin/sh
            for last; do :; done
            echo "$@" >> '\(there.dir.path)/calls'
            if [ -e '\(there.dir.path)/down' ]; then echo "noise" >&2; echo "ssh: connect to host box: Network is down" >&2; exit 255; fi
            echo "Welcome to box"
            exec env -i HOME='\(there.dir.path)' USER="$USER" SHELL=/bin/zsh PATH='\(Harness.bin)':/usr/bin:/bin CX_SOCKET='\(there.socket)' /bin/sh -c "$last"
            """.write(toFile: ssh, atomically: true, encoding: .utf8)
            chmod(ssh, 0o755)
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
        try "#!/bin/sh\necho Welcome\n\(says.isEmpty ? "" : "echo '\(says)'")\nexit \(status)\n".write(toFile: ssh, atomically: true, encoding: .utf8)
        chmod(ssh, 0o755)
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
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        // Both print the environment after the command.
        p.arguments = [CxTools.isMac ? "-Ewwo" : "ewwo", "pid=,command=", "-U", String(getuid())]
        p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let mine = text.split(separator: "\n").filter { $0.contains("cx proxy") && $0.contains("CX_SOCKET=\(t.there.socket) ") || $0.contains("cx proxy") && $0.hasSuffix("CX_SOCKET=\(t.there.socket)") }
        let pids = mine.compactMap { pid_t($0.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) }
        #expect(pids.count == 1)
        for p in pids { sysKill(p, SIGKILL) }
    }

    @Test func aMissingMachineIsTriedLessAndLess() {
        #expect((0...3).allSatisfy { CxRemote.retryDelay(after: $0) == 5 })
        #expect(CxRemote.retryDelay(after: 5) == 20)
        #expect(CxRemote.retryDelay(after: 1000) == 120)
    }
}
