@testable import CxCore
import Foundation
import Testing

@Suite struct WorkNameTests {
    @Test(arguments: [
        ("swift build", WorkName.Kind.build, "Building"), ("cd app && make -j8", .build, "Building"), ("make test", .test, "Testing"),
        ("npm run build", .build, "Building"), ("npm run test:unit", .test, "Testing"), ("npm i", .install, "Installing"), ("yarn", .install, "Installing"),
        ("npm run dev", .serve, "Serving"), ("python3 -m http.server 8000", .serve, "Serving"), ("python3 -m pytest -q", .test, "Testing"), ("uv run pytest", .test, "Testing"),
        ("sudo -u root apt-get update", .install, "Installing"), ("brew install wget", .install, "Installing"), ("FOO=1 cargo test", .test, "Testing"),
        ("curl -LO https://example.com/a.iso", .download, "Downloading"), ("rsync -a a/ b:/c", .copy, "Copying"), ("tar xzf a.tgz", .copy, "Unpacking"),
        ("git push origin main", .git, "Pushing"), ("git clone https://example.com/a", .git, "Cloning"), ("git status", .git, "git status"),
        ("cat big.log | grep error", .search, "Searching"), ("rg TODO", .search, "Searching"), ("docker build .", .build, "Building"), ("docker compose up", .serve, "Serving"),
        ("terraform apply", .remote, "Applying"), ("ssh box make -C /srv", .build, "Building"), ("ssh box uptime", .other, "uptime"),
        ("python3 train.py --lr 0.1", .other, "train.py"), ("./scripts/deploy.sh prod", .remote, "Deploying"), ("bash scripts/build.sh", .build, "Building"),
        ("sleep 20", .other, "Waiting"), ("mytool --token abc", .other, "mytool"), ("kubectl -n prod apply -f x", .remote, "Applying"), ("kubectl -n prod get pods", .remote, "kubectl"), ("swift build 2>&1 | tee log", .build, "Building"),
    ]) func isNamedByWhatItDoes(_ line: String, _ kind: WorkName.Kind, _ title: String) {
        #expect(WorkName(of: line) == WorkName(kind, title), "\(line)")
    }

    @Test(arguments: ["vim a.txt", "less log", "git log", "git add -p", "man ls", "ssh box", "ssh -t box", "python3", "node", "psql", "claude", "bash", "sudo -i", "sudo vim /etc/hosts",
                      "docker exec -it web bash", "kubectl logs -f x", "tail -f a.log", "cat a | less", "tmux", "", "cd /tmp", "  "])
    func whatSomebodySitsAtIsNoWork(_ line: String) { #expect(WorkName(of: line) == nil, "\(line)") }

    /// What stands on a command line can be long or secret.
    @Test func aNameIsShortAndHoldsNoValues() {
        #expect(WorkName(of: "deploytool 'a very secret thing'")?.title == "deploytool")
        #expect(WorkName(of: "thing user=me,password=hunter2")?.title == "thing")
        #expect((WorkName(of: "a-program-with-quite-a-long-name subcommand")?.title.count ?? 99) <= 28)
    }
}

@Suite struct ShellLineTests {
    @Test func aLineIsReadAsItsCommands() {
        #expect(ShellLine.commands(in: "A=1 sudo -u bob env B=2 make 'x && y' 2>&1 | tee \"a b\"; ls &") == [["make", "x && y", "2>&1"], ["tee", "a b"], ["ls"]])
        #expect(ShellLine.commands(in: "timeout 10 nice -n 5 swift test") == [["swift", "test"]])
        #expect(ShellLine.commands(in: "sudo -i") == [["sudo", "-i"]])
        #expect(ShellLine.commands(in: "echo 'open") == [["echo", "open"]])
    }

    @Test func aShellElsewhereIsKnown() {
        for line in ["ssh box", "ssh -p 22 bob@box", "mosh box", "cd x; ssh box", "bash", "zsh -l", "sudo -s", "su - bob", "docker exec -it web sh", "kubectl exec -it pod -- bash", "tailscale ssh box"] {
            #expect(ShellLine.opensShell(line), "\(line)")
        }
        for line in ["ssh box uptime", "ssh", "bash run.sh", "bash -c ls", "docker exec web ls", "docker ps", "make", "sudo make"] {
            #expect(!ShellLine.opensShell(line), "\(line)")
        }
    }

}

/// How an `ssh` got to a machine.
@Suite struct SSHDialTests {
    private func dial(_ line: String) -> SSHDial? { SSHDial(line.split(separator: " ").map(String.init)) }

    @Test func optionsAreReadAsSSHReadsThem() {
        let all = SSHDial(user: "bob", host: "box", port: "2222", identity: "k", jump: "gate")
        for line in ["ssh -p 2222 -i k -J gate bob@box", "ssh -p2222 -ik -Jgate -l bob box", "ssh -Atp 2222 bob@box -i k -J gate",
                     "ssh -oPort=2222 -o User=bob -o IdentityFile=k -o proxyjump=gate -o BatchMode=yes box", "/usr/bin/ssh -i k -J gate ssh://bob@box:2222"] {
            #expect(dial(line) == all, "\(line)")
        }
        #expect(dial("ssh box make -j8")?.command == ["make", "-j8"])
        #expect(dial("ssh -M -S x box")?.host == "box" && dial("autossh -M 0 -p 7 box")?.port == "7")
        #expect(dial("mosh -p 60001 bob@box") == SSHDial(user: "bob", host: "box"))
        #expect(SSHDial(["/usr/local/bin/mosh-client", "-# --ssh ssh -p 2222 bob@box |", "10.0.0.7", "60001"]) == SSHDial(user: "bob", host: "box"))
        #expect(SSHDial(["mosh-client", "10.0.0.7", "60001"]) == nil)
        #expect(dial("ssh ssh://co%5Cbob@[fe80::1]:22") == SSHDial(user: "co\\bob", host: "fe80::1", port: "22"))
        #expect(dial("ssh -NL 80:localhost:80 box")?.hasShell == false && dial("ssh -W a:22 gate")?.hasShell == false)
        #expect(dial("ssh") == nil && dial("ssh -p 22") == nil && dial("scp a b") == nil)
    }

    @Test func itIsOneWordAndBack() throws {
        for (d, address, name) in [(SSHDial(host: "box"), "box", "box"), (.init(user: "bob", host: "box", port: "2222"), "ssh://bob@box:2222", "box:2222"),
                                   (.init(user: "bob", host: "10.0.0.1", identity: "/Users/bob/my keys/a&b.pem", jump: "me@gate:22,two"),
                                    "ssh://bob@10.0.0.1?key=/Users/bob/my%20keys/a%26b.pem&jump=me@gate:22,two", "10.0.0.1"),
                                   (.init(user: "co\\bob%x", host: "fe80::1%en0", port: "22"), "ssh://co%5Cbob%25x@[fe80::1%25en0]:22", "fe80::1%en0"),
                                   (.init(host: "fe80::1", identity: "/k"), "ssh://[fe80::1]?key=/k", "fe80::1"), (.init(host: "büro/web+1", port: "7"), "ssh://b%C3%BCro/web%2B1:7", "büro/web+1:7")] {
            #expect(d.address == address && SSHDial(address: address) == d)
            #expect(CxRemote.isValid(address) && CxRemote.display(address) == name)
        }
        let d = try #require(SSHDial(address: "ssh://bob@box:2222?key=/k&jump=gate"))
        #expect(d.words == ["-i", "/k", "-J", "gate", "-p", "2222", "--", "bob@box"])
        #expect(d.scpTarget == "bob@box" && SSHDial(user: "bob", host: "fe80::1").scpTarget == "bob@[fe80::1]")
        #expect(try Array(CxRemote.commandLine("ssh://bob@box?key=/k", "ls").suffix(5)) == ["-i", "/k", "--", "bob@box", "ls"])
        #expect(try CxRemote.commandLine("box", "ls").suffix(3) == ["--", "box", "ls"])
    }

    /// It may come from another machine, and `ssh` gives parts of it to a shell.
    @Test func whatIsMoreThanANameIsNoAddress() {
        for bad in ["", "ssh://", "ssh://-oProxyCommand=x", "ssh://box?jump=-oProxyCommand=x", "ssh://box?jump=a;touch%20x", "ssh://box?jump=$(x)", "ssh://box?option=ProxyCommand",
                    "ssh://box?key=a%0Ab", "ssh://box?key=%03x", "ssh://box?key=$(x)", "-box", "ssh://a b", "ssh://box:", "ssh://box:2x", "ssh://[::1]x", "@box",
                    "ssh://box?jump=%25r@gate", "ssh://box?jump=gate,-b", "ssh://box?jump=a@-b", "ssh://box?jump=[-b]", "ssh://box?jump=a,,b", "ssh://box?jump=",
                    "x$=IFS-oProxyCommand=x@box", "ssh://x$IFS-oProxyCommand@box?jump=gate", "ssh://x%24%28y%29@box:22", "ssh://bo%24x:22", "$(x)", "a;b", "a`b`@box", "a|b", "'box'", "bob\\@box", "a\\\\b@box"] {
            #expect(!CxRemote.isValid(bad), "\(bad)")
        }
        for good in ["box", "bob@box", "corp\\bob@box", "bob@corp.com@gate", "bob%box:22#x@gate", "fe80::1%en0", "work/web", "büro", "ts://studio", "ssh://box?jump=me@gate:22,[fe80::1]:22"] {
            #expect(CxRemote.isValid(good), "\(good)")
        }
    }

    /// Whatever is accepted, a shell takes it for what it is. Each character in
    /// each place, at the start, in the middle and at the end.
    @Test func noNameMeansAnythingToAShell() throws {
        let ascii = (0..<128).map { String(UnicodeScalar($0)) }, around = { (c: String) in [c + "ab", "a" + c + "b", "ab" + c] }
        var names: Set<String> = []
        for s in ascii.flatMap(around) {
            // The same whether it was typed or is part of an address.
            let code = s.utf8.map { String(format: "%%%02X", $0) }.joined()
            for (typed, address, part) in [(["ssh", "-l", s, "box"], "ssh://\(code)@box:22", \SSHDial.user), (["ssh", "-J", s, "box"], "ssh://box?jump=\(code)", \.jump)] {
                let d = SSHDial(typed)
                #expect(d?[keyPath: part] == SSHDial(address: address)?[keyPath: part], "\(typed)")
                if let name = d?[keyPath: part] { names.insert(name) }
            }
            if let d = SSHDial(["ssh", "--", s]) { names.formUnion([d.host, d.user].compactMap { $0 }) }
        }
        #expect(names.contains("a.b") && names.contains("a\\b") && names.count < 260)
        // Two that `ssh` takes off itself, and the one that a shell takes off.
        let plain = names.filter { !$0.contains("[") && !$0.contains("]") && !$0.contains("\\") }.sorted()
        #expect(names.filter { $0.contains("\\") } == ["a\\b"])
        for shell in ["/bin/zsh", "/bin/bash", "/bin/sh"] where FileManager.default.isExecutableFile(atPath: shell) {
            // As `ssh` does it: among other words, and in quotes as in a config.
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-c", plain.map { "printf '%s\\n' x -l \($0) '\($0)' \"\($0)\" y" }.joined(separator: "\n")]
            p.standardOutput = out
            try p.run()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            #expect(said == plain.map { "x\n-l\n\($0)\n\($0)\n\($0)\ny\n" }.joined(), "\(shell)")
        }
    }

    /// Any program can write a title that looks like one.
    @Test func whatIsMoreThanANameIsNotDialled() {
        for words in [["ssh", "-J", "%r@gate", "x$=IFS-oProxyCommand=x@box"], ["ssh", "-J", "a;x;@gate", "box"], ["ssh", "-l", "$(x)", "box"], ["ssh", "-p", "22;x", "box"],
                      ["ssh", "-i", "$(x)", "box"], ["ssh", "-o", "ProxyJump=%r@gate", "box"], ["ssh", "--", "-oProxyCommand=x"], ["ssh", "-i", "a\u{3}", "box"]] {
            #expect(SSHDial(words) == nil, "\(words)")
        }
    }

    /// The program is asked, as an alias or a script says nothing of it.
    @Test func whereAnSSHInAPaneLeads() throws {
        let h = try ServerTests.Harness()
        func way(_ p: String) throws -> String? { try h.call(.init(op: .way, id: p)).text }
        // Something that only has the name of it: sh takes what follows its script
        // for arguments.
        try Data("""
        go() { bash -c 'exec -a ssh /bin/sh -c "echo ready; sleep 30; true" '"$*"; }
        """.utf8).write(to: URL(fileURLWithPath: h.dir.path + "/go"))
        func run(_ line: String) throws -> String {
            let p = try h.start().pane
            #expect(try way(p) == nil)
            try h.send(p, ". \(h.dir.path)/go; \(line)\r")
            try h.waitText(p, "\nready")
            return p
        }
        let p = try run("cd /usr; go -p 2222 -i key bob@box")
        #expect(try way(p) == "ssh://bob@box:2222?key=/usr/key")
        try h.send(p, "\u{3}")
        try h.wait("it is over") { try way(p) == nil }
        // One that shows nothing of the machine.
        #expect(try way(run("go -N bob@box")) == nil)
        // As `git` does it: in the group of another program.
        #expect(try way(run("sh -c '. \(h.dir.path)/go; go git@hub git-receive-pack x; true'")) == nil)
        #expect(try !h.call(.init(op: .way, id: "no such pane")).ok)
    }
}

/// What the server tells of a command that goes on.
@Suite struct WorkEventTests {
    typealias Harness = ServerTests.Harness

    private final class Ear {
        let a: ServerTests.Attached
        init(_ h: Harness, work: Bool = true, tools: Bool = false) throws {
            a = ServerTests.Attached(fd: try #require(try CxSocket.connect(h.socket)))
            var r = Cx.Request(op: .watch); r.work = work; r.tools = tools
            _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
            _ = try a.next()
        }
        func nextTool(_ ms: Int32 = 4500) throws -> String? {
            while let (_, d) = try a.next(timeoutMS: ms) {
                let e = try JSONDecoder().decode(Cx.Event.self, from: d)
                if e.event == .tool { return e.text }
            }
            return nil
        }
        /// The next word on work, if one comes in time.
        func next(_ ms: Int32 = 4500) throws -> Cx.Work? {
            while let (_, d) = try a.next(timeoutMS: ms) {
                let e = try JSONDecoder().decode(Cx.Event.self, from: d)
                if e.event == .work { return e.work }
            }
            return nil
        }
    }
    private func work(_ h: Harness, _ id: String) throws -> Cx.Work? { try h.call(.init(op: .list)).panes?.first { $0.id == id }?.work }

    /// A shell at the other end of an `ssh`, with the prompt it would have there.
    private func far(_ h: Harness, prompt: String = "bob@far:~$ ", greeting: String = "") throws -> String {
        try Harness.script("#!/bin/sh\n\(greeting)\nexec env PS1='\(prompt)' ENV= /bin/sh -i\n", at: h.dir.path + "/ssh")
        try "PATH=\(h.dir.path):$PATH\nPS1='here %% '\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        let p = try h.start().pane
        try h.waitText(p, "here %")
        try h.send(p, "ssh far\r")
        try h.waitText(p, prompt.prefix { $0 != "\u{1b}" }.trimmingCharacters(in: .whitespaces))
        return p
    }

    @Test func onlyWhatTakesLongerIsTold() throws {
        let h = try Harness()
        try "PS1='here %% '\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        let ear = try Ear(h), deaf = try Ear(h, work: false), p = try h.start().pane
        try h.waitText(p, "here %")
        try h.send(p, "true\r")
        try h.wait("the prompt again") { try h.text(p).components(separatedBy: "here %").count == 3 }
        try h.send(p, "sleep 3; false\r")
        let begins = try #require(try ear.next())
        #expect(begins.command == "sleep 3; false" && begins.isOver == nil && (2...3).contains(begins.ran) && begins.isFar == nil)
        #expect(try work(h, p)?.command == "sleep 3; false")
        let ends = try #require(try ear.next())
        #expect(ends.isOver == true && ends.exitCode == 1 && ends.command == "sleep 3; false" && (2.9...4).contains(ends.ran))
        #expect(try work(h, p) == nil)
        #expect(try deaf.next(300) == nil)
    }

    /// A terminal passes on one report a second, so an app would see a tool begin
    /// and never end.
    @Test func everyToolCallIsTold() throws {
        let h = try Harness(), ear = try Ear(h, tools: true), deaf = try Ear(h), p = try h.start().pane
        try h.waitText(p, "%")
        try h.send(p, #"printf '\033]9;conterm-agent:claude:%s\007' prompt: tool:start:a1:Bash:bHM= tool:end:a1:ok tool:start:b2:Read: tool:end:b2:fail"# + "\r")
        #expect(try (0..<4).map { _ in try ear.nextTool() } == ["start:a1:Bash:bHM=", "end:a1:ok", "start:b2:Read:", "end:b2:fail"])
        #expect(try deaf.nextTool(300) == nil)
    }

    @Test func aCommandInAnSSHIsReadFromTheScreen() throws {
        let h = try Harness(), ear = try Ear(h), p = try far(h)
        // Typed a key at a time, as by hand.
        for key in "sleep 2.6" { try h.send(p, String(key)); usleep(4000) }
        try h.send(p, "\r")
        let begins = try #require(try ear.next())
        #expect(begins.command == "sleep 2.6" && begins.isFar == true && begins.ran >= 2)
        let ends = try #require(try ear.next())
        #expect(ends.isOver == true && ends.exitCode == nil && (2.5...3.6).contains(ends.ran))
        // The next one, in another folder.
        try h.send(p, "PS1='bob@far:/tmp$ '\r")
        try h.waitText(p, "/tmp$")
        try h.send(p, "sleep 30\r")
        #expect(try ear.next()?.command == "sleep 30")
        // ⌃C ends it as well.
        try h.send(p, "\u{3}")
        #expect(try ear.next()?.isOver == true)
    }

    /// What stands at the right edge comes after the cursor, and a wide letter
    /// takes two columns.
    @Test func aPromptEndsAtTheCursor() throws {
        let h = try Harness(), ear = try Ear(h), p = try far(h, prompt: "日本:~$ \u{1b}7\u{1b}[60G12:30\u{1b}8")
        try h.send(p, "sleep 2.6\r")
        #expect(try ear.next()?.command == "sleep 2.6")
        #expect(try ear.next()?.isOver == true)
    }

    /// Nothing is taken for a command that wasn't typed at a shell's prompt, and
    /// never what isn't shown.
    @Test func whatIsAskedForIsNoCommand() throws {
        let h = try Harness(), ear = try Ear(h)
        try Harness.script("#!/bin/sh\nprintf 'password: '; stty -echo; read x; stty echo; echo; printf 'Go on (yes/no)? '; read y; echo welcome; sleep 20\n", at: h.dir.path + "/ssh")
        try "PATH=\(h.dir.path):$PATH\nPS1='here %% '\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        let p = try h.start().pane
        try h.waitText(p, "here %")
        try h.send(p, "ssh far\r")
        try h.waitText(p, "password:")
        try h.send(p, "hunter2\r")
        try h.waitText(p, "(yes/no)?")
        try h.send(p, "yes\r")
        try h.waitText(p, "welcome")
        #expect(try ear.next(2600) == nil)
    }

    @Test func aQuestionOfAProgramIsNotTakenForACommand() throws {
        let h = try Harness(), ear = try Ear(h), p = try far(h)
        try h.send(p, "read -p 'Name> ' x; sleep 20\r")
        try h.waitText(p, "Name>")
        try h.send(p, "make everything\r")
        let told = try #require(try ear.next())
        #expect(told.command.hasPrefix("read -p"))
        #expect(try ear.next(2600) == nil)
    }
}
