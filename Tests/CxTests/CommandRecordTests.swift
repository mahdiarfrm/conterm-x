import CxCore
import Foundation
import Testing

/// Which commands a pane ran and what each printed, through the real tools.
@Suite struct CommandRecordTests {
    typealias Harness = ServerTests.Harness

    private func commands(_ h: Harness, _ p: String) throws -> [Cx.Ran] {
        let r = try h.cx(["commands", p, "--json"])
        return try JSONDecoder().decode([Cx.Ran].self, from: Data(r.out.utf8))
    }
    private func lines(_ h: Harness, _ p: String) throws -> [String] { try commands(h, p).map { $0.command ?? "?" } }
    private func output(_ h: Harness, _ p: String, _ more: String...) throws -> String { try h.cx(["output", p] + more).out }

    @Test func eachCommandHasItsOutput() throws {
        let h = try Harness(), p = try h.start().pane, began = Date().timeIntervalSince1970
        _ = try h.cx(["run", p, "printf 'one\\ntwo\\n'; (exit 7)"])
        _ = try h.cx(["run", p, "mkdir -p sub; cd sub"])
        _ = try h.cx(["run", p, "sleep 0.3; echo three"])
        let all = try commands(h, p)
        #expect(all.map(\.command) == ["printf 'one\\ntwo\\n'; (exit 7)", "mkdir -p sub; cd sub", "sleep 0.3; echo three"])
        #expect(all.map(\.status) == [7, 0, 0] && all.allSatisfy { !$0.running && $0.began >= began - 1 })
        #expect(all.map(\.number) == [1, 2, 3])
        #expect(all[2].seconds >= 0.3 && all[2].seconds < 10)
        // Where the shell was when it began.
        #expect(all[1].folder?.hasSuffix(h.dir.lastPathComponent) == true && all[2].folder?.hasSuffix("/sub") == true)
        #expect(try output(h, p) == "three")
        #expect(try output(h, p, "--at", "1") == "one\ntwo")
        #expect(try output(h, p, "--at", "1", "--lines", "1") == "two")
        #expect(try output(h, p, "--at", "2") == "")
        let text = try h.cx(["commands", p]).out.components(separatedBy: "\n")
        #expect(text.count == 3 && text[0].contains("$ printf 'one") && text[0].contains("(status 7, 0.") && text[2].contains("(done, 0."))
        let one = try JSONDecoder().decode(JSON.self, from: Data(h.cx(["output", p, "--at", "1", "--json"]).out.utf8))
        #expect(one["text"]?.text == "one\ntwo" && one["status"]?.integer == 7 && one["number"]?.integer == 1 && one["cut"] == nil)
        let none = try h.cx(["output", p, "--at", "9"])
        #expect(none.code == 1 && none.out.contains("command 9 isn't there"))
        #expect(try h.cx(["output", p, "--at", "1.5"]).code == 64)
    }

    @Test func whatRunsIsThereAndIsntTheLast() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo first"])
        try h.send(p, "echo begun; read x; echo \"got $x\"\n")
        try h.wait("it to begin") { try output(h, p, "--at", "2") == "begun" }
        let all = try commands(h, p)
        #expect(all.map(\.running) == [false, true] && all[1].status == nil)
        #expect(try output(h, p) == "first")
        try h.send(p, "it\n")
        try h.wait("it to end") { try commands(h, p).last?.running == false }
        #expect(try output(h, p) == "begun\nit\ngot it")
    }

    /// What zsh puts after output that doesn't end its line isn't the program's.
    @Test func outputWithoutALineBreakIsAsPrinted() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "printf abc"])
        #expect(try output(h, p) == "abc")
        // Up to the last column, and one past it.
        for n in [80, 81, 100, 200] {
            _ = try h.cx(["run", p, "printf 'x%.0s' $(seq 1 \(n))"])
            #expect(try output(h, p) == String(repeating: "x", count: n), "\(n)")
        }
        _ = try h.cx(["run", p, "printf 'a  \\n\\n  b%%'"])
        #expect(try output(h, p) == "a\n\n  b%")
    }

    @Test func colorsAreThereWhenAskedFor() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "printf '\\e[31mred\\nstill\\e[0m\\nplain\\n'"])
        #expect(try output(h, p) == "red\nstill\nplain")
        let all = try output(h, p, "--colors")
        #expect(all.contains("\u{1b}[38;5;1mred\u{1b}[0m\n") && all.hasSuffix("plain") && !all.contains("\r"))
        // The colour of a line that began above it.
        #expect(try output(h, p, "--colors", "--lines", "2").contains("\u{1b}[38;5;1mstill"))
    }

    @Test func linesAreWholeAfterTheWidthChanged() throws {
        let h = try Harness()
        // One that fits: zsh erases what is above a prompt that took more rows
        // before the change than after it.
        try "PS1='> '\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        let p = try h.start().pane
        let long = (1...60).map { "w\($0)" }.joined(separator: " ")
        _ = try h.cx(["run", p, "echo \(long); echo end"])
        _ = try h.cx(["run", p, "echo after"])
        for cols in [40, 23, 120, 80] {
            #expect(try h.cx(["block", "call", p, "resize", "cols=\(cols)", "rows=24"]).code == 0)
            #expect(try output(h, p, "--at", "1") == long + "\nend", "\(cols)")
            #expect(try output(h, p, "--at", "1", "--lines", "2") == long + "\nend", "\(cols)")
            #expect(try output(h, p) == "after", "\(cols)")
        }
    }

    @Test func whatIsClearedIsForgotten() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo gone"])
        _ = try h.cx(["run", p, "printf '\\e[H\\e[2J\\e[3J'; echo new"])
        #expect(try lines(h, p).count == 1)
        #expect(try output(h, p) == "new")
        _ = try h.cx(["run", p, "echo kept"])
        #expect(try lines(h, p).last == "echo kept" && output(h, p) == "kept")
        // Printed over, without the screen being cleared first.
        _ = try h.cx(["run", p, "printf '\\e[Hover\\e[J\\n'"])
        #expect(try lines(h, p).count == 1)
        #expect(try output(h, p) == "over")
        // Numbers aren't given twice.
        #expect(try commands(h, p).first?.number == 4)
    }

    /// Both are the library's: what it puts into the history is still there.
    @Test func clearingAtThePromptKeepsWhatTheHistoryHas() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo one"])
        _ = try h.cx(["key", p, "ctrl-l"])
        _ = try h.cx(["run", p, "echo two"])
        let all = try commands(h, p), screen = try h.text(p)
        for c in all { #expect(try screen.contains(output(h, p, "--at", "\(c.number)"))) }
        #expect(all.last?.command == "echo two" && (all.count == 2) == screen.contains("one"))
    }

    /// One that had the screen to itself is there only for what it left behind.
    @Test func fullScreenProgramsAreNoCommands() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo before"])
        try Harness.script("#!/bin/sh\nprintf '\\033[?1049h\\033[Hinside'; read x; printf '\\033[?1049l'; printf \"$1\"\n", at: h.dir.path + "/full")
        try h.send(p, "./full\n")
        try h.waitText(p, "inside")
        #expect(try lines(h, p) == ["echo before"])
        // Behind it, the rest can still be read.
        #expect(try output(h, p) == "before")
        let now = try h.cx(["output", p, "--at", "2"])
        #expect(now.code == 1)
        try h.send(p, "\n")
        try h.wait("the prompt") { try h.call(.init(op: .list)).panes?.first?.running == false }
        #expect(try lines(h, p) == ["echo before"])
        try h.send(p, "./full 'saved it\\n'\n")
        try h.waitText(p, "inside")
        try h.send(p, "\n")
        try h.waitText(p, "saved it")
        try h.wait("its end") { try commands(h, p).count == 2 }
        #expect(try output(h, p) == "saved it")
    }

    @Test func agentsAndOtherShellsAreNoCommands() throws {
        let h = try Harness(), p = try h.start().pane
        try h.send(p, "printf '\\e]9;conterm-agent:claude:prompt:\\a'; echo talk; sleep 0.3\n")
        try h.waitText(p, "talk")
        _ = try h.cx(["wait", p, "--timeout", "10"])
        #expect(try commands(h, p).isEmpty)
        // A program that reports how far it is stays one.
        _ = try h.cx(["run", p, "printf '\\e]7501;state=working\\e\\\\'; echo built"])
        #expect(try output(h, p) == "built")
        try h.send(p, "sh\necho in''side\n")
        try h.waitText(p, "\ninside")
        #expect(try lines(h, p).count == 1)
        try h.send(p, "exit\n")
        _ = try h.cx(["wait", p, "--timeout", "10"])
        _ = try h.cx(["run", p, "echo back"])
        #expect(try lines(h, p).count == 2 && output(h, p) == "back")
    }

    /// The line that led there is none, and what that shell reports is.
    @Test func whatAShellElsewhereReportsIsThere() throws {
        let h = try Harness()
        try Harness.script(#"""
        #!/bin/sh
        printf '\033]7;kitty-shell-cwd://elsewhere.test/srv\007\033]133;A\007box$ \033]133;B\007'
        read x
        printf '\033]133;C;cmdline_url=uname%%20-a\007Linux box\n\033]133;D;5\007\033]133;A\007box$ \033]133;B\007'
        read x
        """#, at: h.dir.path + "/far")
        try "ssh() { \(h.dir.path)/far }\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        let p = try h.start().pane
        try h.send(p, "ssh box\n")
        try h.waitText(p, "box$")
        try h.send(p, "uname -a\n")
        try h.waitText(p, "Linux box")
        let all = try commands(h, p)
        #expect(all.map(\.command) == ["uname -a"] && all.first?.status == 5 && all.first?.folder == nil)
        #expect(try output(h, p) == "Linux box")
        try h.send(p, "exit\n")
        #expect(try h.cx(["wait", p, "--timeout", "10"]).code == 0)
        _ = try h.cx(["run", p, "echo home"])
        #expect(try lines(h, p) == ["uname -a", "echo home"] && output(h, p) == "home")
    }

    @Test func anotherMachineIsAskedTheSameWay() throws {
        let n = try MachineTests.Net(), p = try n.h.start().pane
        _ = try n.h.cx(["run", p, "echo over; (exit 6)"])
        let list = try n.cx("-S", "ts://box", "commands", p)
        #expect(list.code == 0 && list.out.contains("$ echo over; (exit 6)  (status 6, "), "\(list.out)")
        #expect(try n.cx("-S", "ts://box", "output", p).out == "over")
    }

    @Test func aShellThatSaysNothingHasNone() throws {
        let h = try Harness()
        do { _ = try h.attach("plain-sh") }
        try h.send("plain-sh", "echo he''re\n")
        try h.waitText("plain-sh", "\nhere")
        #expect(try h.cx(["commands", "plain-sh"]).out == "")
        let r = try h.cx(["output", "plain-sh"])
        #expect(r.code == 1 && r.out.contains("no command that ended is known there"))
    }

    @Test(.enabled(if: CommandTests.bash != nil)) func bashIsReadAtItsPrompt() throws {
        let h = try Harness()
        let p = try h.cx(["new", "-e", "GHOSTTY_RESOURCES_DIR=\(Harness.resources)"], env: ["SHELL": try #require(CommandTests.bash), "HOME": h.dir.path]).out
        #expect(try h.cx(["wait", p, "--timeout", "20"]).code == 0)
        try h.send(p, "echo \"a  b\"; (exit 3)\r")
        try h.wait("the first") { try commands(h, p).first?.running == false }
        // Longer than a row.
        let long = "echo " + (1...40).map { "w\($0)" }.joined(separator: " ")
        try h.send(p, long + "\r")
        try h.wait("the second") { try commands(h, p).count == 2 && commands(h, p)[1].running == false }
        let all = try commands(h, p)
        #expect(all.map(\.command) == ["echo \"a  b\"; (exit 3)", long] && all.map(\.status) == [3, 0])
        #expect(try output(h, p, "--at", "1") == "a  b" && output(h, p) == String(long.dropFirst(5)))
    }

    @Test func onlySoManyAreKept() throws {
        let h = try Harness(), p = try h.start().pane
        try "for i in $(seq 1 230); do printf '\\033]133;C;cmdline_url=echo%%20%s\\007%s\\n\\033]133;D;0\\007\\033]133;A\\007$ \\033]133;B\\007\\n' $i $i; done\n"
            .write(toFile: h.dir.path + "/many", atomically: true, encoding: .utf8)
        _ = try h.cx(["run", p, "sh ./many"])
        try h.wait("all of them") { try lines(h, p).last == "echo 230" }
        let all = try commands(h, p)
        #expect(all.count == 200 && all.first?.command == "echo 31")
        for c in [all.first!, all[99], all.last!] { #expect(try output(h, p, "--at", "\(c.number)") == String(c.command!.dropFirst(5))) }
    }

    @Test func ofMoreThanTheHistoryHoldsTheEndIsKept() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo early"])
        _ = try h.cx(["run", p, "yes 0123456789012345678901234567890123456789 | head -60000; echo last"])
        #expect(try lines(h, p).count == 1)
        let r = try JSONDecoder().decode(JSON.self, from: Data(h.cx(["output", p, "--json"]).out.utf8)), text = try #require(r["text"]?.text)
        #expect(r["cut"]?.flag == true && text.hasSuffix("\nlast") && text.count > 100_000)
        #expect(try h.cx(["output", p, "--lines", "1"]).out.hasSuffix("last"))
    }

    @Test(arguments: [SIGKILL, SIGTERM]) func theNextServerKnowsThem(_ how: Int32) throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo one; (exit 4)"])
        _ = try h.cx(["run", p, "seq 1 2000"])
        _ = try h.cx(["run", p, "printf three"])
        try h.send(p, "echo four; read x; echo \"$x\"\n")
        try h.wait("the last to begin") { try output(h, p, "--at", "4") == "four" }
        let before = try commands(h, p)
        // Twice: the second one starts from a snapshot that the first made.
        for _ in 0..<2 {
            try h.replaceServer(how)
            try h.wait("the pane") { try h.call(.init(op: .list)).panes?.contains { $0.id == p } == true }
            let after = try commands(h, p)
            #expect(after.map(\.command) == before.map(\.command) && after.map(\.status) == before.map(\.status) && after.map(\.number) == [1, 2, 3, 4])
            #expect(after.map(\.began) == before.map(\.began) && after.prefix(3).map(\.seconds) == before.prefix(3).map(\.seconds))
            #expect(try output(h, p, "--at", "1") == "one")
            #expect(try output(h, p, "--at", "2") == (1...2000).map(String.init).joined(separator: "\n"))
            #expect(try output(h, p) == "three" && output(h, p, "--at", "4") == "four")
        }
        try h.send(p, "x\n")
        try h.wait("its end") { try commands(h, p).last?.running == false }
        #expect(try output(h, p) == "four\nx\nx")
        _ = try h.cx(["run", p, "echo five"])
        #expect(try commands(h, p).last?.number == 5 && output(h, p) == "five")
    }

    /// While it is replaced a program has the screen, and what is behind that can't
    /// be followed yet.
    @Test func theNextServerKnowsThemBehindAFullScreenProgram() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "seq 1 50"])
        try h.send(p, "printf '\\e[?1049hins''ide'; read x; printf '\\e[?1049l'; echo left\n")
        try h.waitText(p, "inside")
        for _ in 0..<2 {
            try h.replaceServer()
            try h.wait("the pane") { try h.call(.init(op: .list)).panes?.contains { $0.id == p } == true }
            #expect(try commands(h, p).map(\.number) == [1])
            #expect(try output(h, p) == (1...50).map(String.init).joined(separator: "\n"))
        }
        try h.send(p, "\n")
        try h.wait("its end") { try commands(h, p).count == 2 }
        #expect(try output(h, p, "--at", "1") == (1...50).map(String.init).joined(separator: "\n"))
        #expect(try output(h, p) == "left")
    }

    /// The shells are new after that, and the history is only text.
    @Test func afterTheShellsEndedNumbersGoOn() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "echo one"])
        _ = try h.cx(["run", p, "echo two"])
        try h.waitForDisk("panes", p, has: "\"commands\":2")
        try h.restart()
        // As an app brings its panes back.
        let fd = try #require(try CxSocket.connect(h.socket)), app = ServerTests.Attached(fd: fd)
        var r = Cx.Request(op: .attach, id: p)
        r.size = .init(cols: 80, rows: 24); r.env = h.zsh; r.cwd = h.dir.path
        _ = CxSocket.writeAll(fd, try Cx.frame(json: r))
        _ = try app.next()
        #expect(try h.text(p).contains("two") && commands(h, p).isEmpty)
        #expect(try h.cx(["run", p, "echo three"]).out == "three")
        #expect(try commands(h, p).map(\.number) == [3])
    }

    /// What a terminal is sent that begins to show a pane, and in it after each mark
    /// the number there and the line that follows, without colours.
    private func replay(_ h: Harness, _ p: String, _ size: Cx.Size = .init(cols: 80, rows: 24)) throws -> (data: Data, prompts: [(number: Int?, line: String)]) {
        let end = Data("\u{1b}[?2026l".utf8), all = try h.attach(p, size).until("\u{1b}[?2026l")
        let data = all[..<all.range(of: end)!.lowerBound]
        let parts = String(decoding: data, as: UTF8.self).components(separatedBy: "\u{1b}]133;R").dropFirst()
        return (Data(data), parts.map { part in
            let end = part.firstIndex(of: "\u{07}")!, rest = part[part.index(after: end)...]
            let line = rest.prefix { $0 != "\r\n" }.replacingOccurrences(of: "\u{1b}(\\[[0-9;?]*[A-Za-z]|H)", with: "", options: .regularExpression)
            return (part[..<end].hasPrefix(";aid=") ? Int(part[..<end].dropFirst(5)) : nil, line)
        })
    }

    @Test func aTerminalThatComesIsToldOfEachPrompt() throws {
        let h = try Harness()
        try "PS1='> '\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        try Harness.script("#!/bin/sh\nprintf '\\033[?1049h\\033[?1049l'\n", at: h.dir.path + "/full")
        let p = try h.start().pane, long = "echo " + (1...40).map { "w\($0)" }.joined(separator: " ")
        _ = try h.cx(["run", p, "true"])
        _ = try h.cx(["run", p, long])
        try h.send(p, "\r")
        try h.wait("an empty line") { try h.text(p).hasSuffix(">\n>") }
        // What was entered counts as running for a moment.
        try h.wait("the prompt") { try h.cx(["run", p, "./full"]).code == 0 }
        #expect(try h.cx(["run", p, "printf 'a\\n\\n\\n'"]).code == 0)
        // So that the size stays while others come and go.
        let wide = try h.attach(p)
        func check(_ when: String, _ size: Cx.Size = .init(cols: 80, rows: 24)) throws {
            let (data, prompts) = try replay(h, p, size)
            // One that left nothing has no number, nor has an empty line.
            #expect(prompts.map(\.number) == [1, 2, nil, nil, 4, 5], "\(when)")
            #expect(prompts.map(\.line) == ["> true", "> " + long, "> ", "> ./full", "> printf 'a\\n\\n\\n'", "> "], "\(when)")
            // The marks are all there is to it, and they print nothing.
            try data.write(to: h.dir.appendingPathComponent("replay"))
            let copy = "copy \(when)", shown = try h.attach(copy, size)
            try h.send(copy, "stty -echo; PS1=; clear; cat replay\n")
            try h.waitText(copy, "> printf")
            #expect(try h.text(copy).trimmingCharacters(in: .whitespacesAndNewlines) == h.text(p).trimmingCharacters(in: .whitespacesAndNewlines), "\(when)")
            _ = shown
        }
        try check("as it was")
        let small = Cx.Size(cols: 33, rows: 24)
        do {
            let narrow = try h.attach(p, small)
            try h.wait("the size") { try h.call(.init(op: .list)).panes?.first { $0.id == p }?.size.cols == 33 }
            // Its shell draws the prompt anew.
            usleep(300_000)
            try check("narrow", small)
            _ = narrow
        }
        try h.wait("the size") { try h.call(.init(op: .list)).panes?.first { $0.id == p }?.size.cols == 80 }
        usleep(300_000)
        try check("wide again")
        _ = wide
        try h.replaceServer()
        try h.wait("the pane") { try h.call(.init(op: .list)).panes?.contains { $0.id == p } == true }
        try check("with the next server")
        // While one runs its prompt is the last.
        try h.send(p, "sleep 30\r")
        try h.wait("it to begin") { try commands(h, p).last?.running == true }
        #expect(try replay(h, p).prompts.last.map { $0.number == 5 && $0.line == "> sleep 30" } == true)
    }

    @Test func aTerminalThatIsThereIsToldOfTheNext() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "true"])
        let a = try h.attach(p)
        _ = try a.until("\u{1b}[?2026l")
        for n in 2...4 {
            a.type("echo it''s$((\(n)))\r")
            let text = String(decoding: try a.until("\u{1b}]133;R;aid=\(n + 1)\u{07}"), as: UTF8.self)
            // Right behind what the shell says itself, when the command is over.
            let marks = text.components(separatedBy: "\u{1b}]133;").dropFirst()
            let i = try #require(marks.lastIndex { $0.hasPrefix("R") })
            #expect(text.contains("its\(n)\r\n") && marks[i - 1].hasPrefix("A") && (marks[i - 1].hasSuffix("\u{07}") || marks[i - 1].hasSuffix("\u{1b}\\")), "\(marks)")
        }
        #expect(try commands(h, p).map(\.number) == [1, 2, 3, 4])
    }

    @Test func withoutReportsNothingIsAdded() throws {
        let h = try Harness()
        let a = try h.attach("plain-sh")
        a.type("echo he''re\n")
        let d = try a.until("here")
        #expect(!String(decoding: d, as: UTF8.self).contains("133;") )
        #expect(try replay(h, "plain-sh").prompts.isEmpty)
    }

    @Test func eventsSayWhichItIs() throws {
        let h = try Harness(), p = try h.start().pane
        _ = try h.cx(["run", p, "true"])
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        _ = CxSocket.writeAll(fd, try Cx.frame(json: Cx.Request(op: .watch)))
        let listener = ServerTests.Attached(fd: dup(fd))
        _ = try listener.next()
        try h.send(p, "sleep 0.2; (exit 2)\n")
        var heard: [Cx.Event] = []
        while heard.count < 2, let (kind, d) = try listener.next() {
            guard kind == .event, let e = try? JSONDecoder().decode(Cx.Event.self, from: d), e.event == .command else { continue }
            heard.append(e)
        }
        try #require(heard.count == 2)
        #expect(heard.map { $0.ran?.number } == [2, 2] && heard.map { $0.ran?.running } == [true, false])
        #expect(heard[1].ran?.status == 2 && heard[1].exitCode == 2 && (heard[1].ran?.seconds ?? 0) >= 0.2)
    }

    /// What a server from before this answers, and one from before blocks.
    /// The first is asked once more whether that is a terminal.
    @Test(arguments: [("a terminal has no method “commands”; it has read, wait, send", 3), ("unreadable request", 2)])
    func anOlderMachineSaysSo(_ no: String, _ asked: Int) throws {
        let h = try Harness(), p = try h.start().pane, socket = h.dir.path + "/old"
        var list = Cx.Reply(ok: true)
        list.panes = try h.call(.init(op: .list)).panes
        nonisolated(unsafe) let old = try StreamTests.Listener(socket)
        let answers = list
        Thread.detachNewThread {
            for _ in 0..<asked {
                guard let fd = try? old.accepted() else { return }
                let c = ServerTests.Attached(fd: fd)
                guard let (_, d) = try? c.next(), let r = try? JSONDecoder().decode(Cx.Request.self, from: d) else { return }
                _ = (try? Cx.frame(json: r.op == .list ? answers : Cx.Reply(ok: false, error: no))).map { CxSocket.writeAll(fd, $0) }
            }
        }
        let r = try h.cx(["commands", p], env: ["CX_SOCKET": socket])
        #expect(r.code == 1 && r.out.contains("not supported by that machine's version"), "\(r.out)")
    }
}
