import CxCore
import Foundation
import Testing

/// The parts of `cx` that drive panes, through the real tools.
@Suite struct CommandTests {
    typealias Harness = ServerTests.Harness

    @Test func runReturnsOutputAndStatus() throws {
        let h = try Harness(), p = try h.start().pane
        let a = try h.cx(["run", p, "printf 'one\\ntwo\\n'; (exit 7)"])
        #expect(a.out == "one\ntwo" && a.code == 7)
        let b = try h.cx(["run", p, "true"])
        #expect(b.out == "" && b.code == 0)
        let c = try h.cx(["run", p, "--", "echo", "it's", "a b"])
        #expect(c.out == "it's a b")
        let several = try h.cx(["run", p, "for i in 1 2; do\necho n$i\ndone"])
        #expect(several.out == "n1\nn2")
        // Past one read, so a mark can fall anywhere in it.
        let long = try h.cx(["run", p, "seq 1 30000"])
        #expect(long.out.hasSuffix("29999\n30000") && long.out.hasPrefix("1\n2\n"))
    }

    @Test func runWorksWithoutPromptReports() throws {
        let h = try Harness()
        do { _ = try h.attach("plain-sh") }
        let r = try h.cx(["run", "plain-sh", "sleep 0.4; touch done"])
        // Ended, with nobody to say how: not to be taken for success.
        #expect(r.code == 125)
        #expect(FileManager.default.fileExists(atPath: h.dir.path + "/done"))
    }

    @Test func busyPaneIsRefusedAndTimesOut() throws {
        let h = try Harness(), p = try h.start("sleep 30").pane
        try h.wait("started") { try h.call(.init(op: .list)).panes?.first?.command == "sleep 30" }
        let r = try h.cx(["run", p, "echo no"])
        #expect(r.code == 1 && r.out.contains("busy: sleep 30"))
        #expect(try h.cx(["wait", p, "--timeout", "0.3"]).code == 124)
        #expect(try h.cx(["key", p, "ctrl-c"]).code == 0)
        #expect(try h.cx(["wait", p, "--timeout", "5"]).code == 0)
        #expect(try h.call(.init(op: .list)).panes?.first?.exitCode == 130)
    }

    @Test func waitSeesTextAndExit() throws {
        let h = try Harness(), p = try h.start("sleep 0.5; echo rea''dy").pane
        #expect(try h.cx(["wait", p, "--text", "ready", "--timeout", "10"]).code == 0)
        // Not at once: a pane that is gone before the wait begins isn't found.
        try h.send(p, "sleep 1; exit\n")
        #expect(try h.cx(["wait", p, "--exit", "--timeout", "10"]).code == 0)
    }

    @Test func everyAnswerIsJSONWhenAsked() throws {
        let h = try Harness()
        let p = try h.cx(["new", "work"]).out, session = try #require(h.call(.init(op: .sessions)).sessions?.first?.id)
        for words in [["label", p, "web"], ["send", "web", "true"], ["split", p], ["rename", session, "play"], ["config", "check"], ["server", "start"],
                      ["server", "logs"], ["skill", "--brief"], ["block", "close", "web"]] {
            let r = try h.cx(words + ["--json"])
            #expect(r.code == 0 && (try? JSONDecoder().decode(JSON.self, from: Data(r.out.utf8))) != nil, "\(words): \(r.out)")
        }
        #expect(try h.cx(["mcp", "--json"]).code == 64)
        // It is over when it says so.
        let r = try h.cx(["server", "stop", "--force", "--json"])
        #expect(try r.code == 0 && r.out.contains("true") && CxSocket.connect(h.socket) == nil)
    }

    @Test func optionsNobodyKnowsAreRefused() throws {
        let h = try Harness()
        let p = try h.start().pane
        for words in [["ls", "-l"], ["split", p, "-d"], ["wait", p, "-t"], ["ls", "-S", "box"]] {
            let r = try h.cx(words)
            #expect(r.code == 64 && r.out.contains("unknown option"), "\(words): \(r.out)")
        }
        #expect(try h.cx(["ls", "-S", "box"]).out.contains("before the command"))
        // What is text is not looked at, but for what looks like a typing error.
        #expect(try h.cx(["run", p, "echo", "x", "-n"]).out == "x -n" && h.cx(["send", p, "-n text"]).code == 0)
        #expect(try h.cx(["run", p, "true", "--timout", "3"]).code == 64)
    }

    @Test func linksNameSessionsAndPanes() throws {
        let h = try Harness()
        let p = try h.cx(["new", "build box"]).out
        let s = try #require(try h.call(.init(op: .sessions)).sessions?.first?.id)
        let here = try #require(SessionLink(try h.cx(["link"], pane: p).out))
        #expect(here.session == s && here.pane == p && !here.machine.contains("."))
        #expect(SessionLink(try h.cx(["link", String(p.prefix(8))]).out) == here)
        let whole = try #require(SessionLink(try h.cx(["link", "build box"]).out))
        #expect(whole.session == s && whole.pane == nil)
        #expect(try h.cx(["open", SessionLink(machine: "other", session: UUID().uuidString).text]).code == 3)
        #expect(try h.cx(["link", "nothing"]).code != 0)
    }
    @Test func splitTabAndNewJoinSessions() throws {
        let h = try Harness()
        let first = try h.cx(["new", "build box"]).out
        let split = try h.cx(["split", "--down"], pane: first).out
        let tab = try h.cx(["tab", "-e", "GREETING=hi", "--", "echo $GREETING-$CX_PANE"], pane: first).out
        try h.waitText(tab, "hi-\(tab)")
        let all = try h.call(.init(op: .sessions)).sessions ?? []
        let s = try #require(all.first)
        #expect(all.count == 1 && s.label == "build box" && s.tabs == 2 && s.live == 3)
        #expect(s.panes == [first, split, tab] && s.added == nil && s.revision == 3)
        // An app that knows of no numbers saves a layout with only some of them.
        var layout = Cx.SessionInfo(id: s.id, label: s.label, title: "t", cwd: nil, tabs: 1, panes: [first, split], open: true)
        layout.layout = Data(#"{"frame":"","selectedIndex":0,"tabs":[{"title":"t","customTitle":false,"indexLabel":"Terminal 1","tree":{"kind":"split","axis":"vertical","fraction":0.5,"first":{"kind":"leaf","paneID":"\#(first)"},"second":{"kind":"leaf","paneID":"\#(split)"}}}]}"#.utf8)
        var put = Cx.Request(op: .put); put.session = layout
        #expect(try h.call(put).ok)
        let after = try #require(try h.call(.init(op: .sessions)).sessions?.first)
        #expect(after.panes == [first, split, tab] && after.tabs == 2)
        #expect(try h.cx(["rename", "build box", "ci"]).code == 0)
        #expect(try h.cx(["end", "ci"]).code == 0)
        try h.wait("ended") { try h.call(.init(op: .list)).panes?.isEmpty == true }
    }

    @Test func groupChangesWaitForTheApp() throws {
        let h = try Harness()
        let one = try h.cx(["new", "box"]).out, two = try h.cx(["tab"], pane: one).out
        func session() throws -> Cx.SessionInfo { try #require(try h.call(.init(op: .sessions)).sessions?.first) }
        let s = try session(), work = UUID().uuidString, home = UUID().uuidString
        func regroup(_ panes: [String]?, _ group: String?, _ name: String?) throws -> Cx.Reply {
            var r = Cx.Request(op: .regroup, id: s.id)
            r.regroup = .init(panes: panes, group: group, name: name)
            return try h.call(r)
        }
        #expect(try regroup([one, two], work, " Work ").ok)
        #expect(try regroup([two], home, "Home").ok)
        #expect(try regroup(nil, work, "Desk").ok)
        for bad in [try regroup(["nope"], work, "Work"), try regroup([], work, "Work"), try regroup([one], "x", "Work"),
                    try regroup([one], work, "  "), try regroup(nil, nil, "Work")] { #expect(!bad.ok) }
        let all = try #require(try session().regroups)
        #expect(all.map(\.name) == ["Work", "Home", "Desk"])
        let stored = try #require(try h.call(.init(op: .session, id: s.id)).sessions?.first?.layout.flatMap(Arrangement.init))
        #expect(stored.tabs.map(\.group) == [work, home])
        #expect(stored.groups == [.init(id: work, name: "Desk"), .init(id: home, name: "Home")])
        // An app that knows of no numbers names those it has.
        var put = Cx.Request(op: .put)
        put.session = try session()
        put.session?.revision = nil
        put.session?.settled = [all[0].id, all[2].id]
        #expect(try h.call(put).ok)
        #expect(try session().regroups == [all[1]] && session().settled == nil)
        put.session?.settled = all.map(\.id)
        #expect(try h.call(put).ok)
        #expect(try session().regroups == nil)
    }

    @Test func agentStatusComesFromTheTerminal() throws {
        let h = try Harness(), p = try h.start().pane, named = h.dir.path + "/.claude/projects/-t/a.jsonl"
        func agent() throws -> Cx.Agent? { try h.call(.init(op: .list)).panes?.first?.agent }
        // What a hook does, from a program that then keeps running.
        try h.send(p, "printf '\\e]9;conterm-agent:claude:prompt:\(named)\\a'; sleep 30\r")
        try h.wait("working") { try agent()?.phase == .working }
        #expect(try agent()?.transcript == named)
        #expect(try h.cx(["wait", p, "--agent", "--timeout", "0.3"]).code == 124)
        #expect(try h.cx(["report", "attention", p, "--tool", "claude"]).code == 0)
        #expect(try h.cx(["wait", p, "--agent", "--timeout", "5"]).out == "attention")
        // Killed without a word, it is gone once the prompt is back.
        #expect(try h.cx(["key", p, "ctrl-c"]).code == 0)
        try h.wait("cleared") { try agent() == nil }
    }

    /// A stand-in for Claude Code: it does what a line of the file `do` says. The
    /// order and the words are those of version 2.1.358.
    private struct Actor {
        let h: ServerTests.Harness, pane: String
        init(_ h: ServerTests.Harness) throws {
            self.h = h
            pane = try h.start().pane
            let file = h.dir.path + "/actor.sh"
            try "while IFS= read -r l; do printf \"$l\"; done\n".write(toFile: file, atomically: true, encoding: .utf8)
            try h.send(pane, "stty -echo; sh \(file)\r")
            try say(hook("start") + title("✳"))
            try h.wait("agent") { try phase == .ready }
        }
        func conversation(_ name: String) -> String { h.dir.path + "/.claude/projects/-t/\(name).jsonl" }
        func hook(_ word: String, _ name: String = "t") -> String { "\\033]9;conterm-agent:claude:\(word):\(conversation(name))\\a" }
        func title(_ mark: String) -> String { "\\033]2;\(mark) Fix the login\\a" }
        func say(_ s: String) throws { try h.send(pane, s + "\r") }
        var agent: Cx.Agent? { get throws { try h.call(.init(op: .list)).panes?.first { $0.id == pane }?.agent } }
        var phase: Cx.Agent.Phase? { get throws { try agent?.phase } }
        static let question = "\\033[H\\033[2J Do you want to proceed?\\n ❯ 1. Yes\\n   2. No\\n\\n esc to cancel\\n"
        static let clear = "\\033[H\\033[2J"
        func begin() throws {
            try say(title("◐") + hook("prompt"))
            try h.wait("working") { try phase == .working }
        }
        func ask() throws {
            try say(title("✳") + Self.question + hook("ask"))
            try h.wait("asks") { try phase == .attention }
            // For the server to have read it.
            usleep(600_000)
        }
    }

    @Test func anAnswerPutsAnAgentBackToWork() throws {
        let h = try Harness(), a = try Actor(h)
        try a.begin()
        try a.ask()
        // An agent of its own goes on meanwhile.
        try a.say("\\033]9;conterm-agent:claude:tool:start:t1:Bash:\\a")
        usleep(400_000)
        #expect(try a.phase == .attention)
        try a.say(Actor.clear + a.title("◑"))
        try h.wait("works on") { try a.phase == .working }
        try a.say(a.hook("idle") + a.title("✳"))
        try h.wait("is done") { try a.phase == .ready }
        usleep(1_500_000)
        #expect(try a.agent?.stopped == nil)
    }

    /// Of which no hook tells.
    @Test func aRefusalAndEscStopAnAgent() throws {
        let h = try Harness(), a = try Actor(h)
        try a.begin()
        try a.ask()
        try a.say(Actor.clear + "Interrupted")
        try h.wait("refused") { try a.phase == .ready && a.agent?.stopped == true }
        try a.begin()
        #expect(try a.agent?.stopped == nil)
        try a.say(a.title("✳"))
        try h.wait("stopped") { try a.phase == .ready && a.agent?.stopped == true }
    }

    /// Another hook answered: the title never came to rest.
    @Test func whatIsAllowedAtOnceIsNoQuestion() throws {
        let h = try Harness(), a = try Actor(h)
        try a.begin()
        try a.say(a.hook("ask"))
        usleep(500_000)
        #expect(try a.phase == .working)
        // Two at once: the second comes up with no word of its own.
        try a.ask()
        try a.say(Actor.clear + a.title("◐") + a.title("✳") + Actor.question)
        usleep(700_000)
        #expect(try a.phase == .attention)
    }

    /// An earlier version took waiting for a message for a question.
    @Test func theNextServerLooksAtWhatItTakesOver() throws {
        let h = try Harness(), a = try Actor(h)
        try a.say(a.hook("attention"))
        try h.wait("as told") { try a.phase == .attention }
        try h.replaceServer(SIGTERM)
        try h.wait("asks nothing") { try a.phase == .ready }
        #expect(try a.agent?.stopped == nil)
        try a.begin()
        try a.say(a.hook("waiting") + a.title("✳"))
        usleep(300_000)
        try h.replaceServer(SIGTERM)
        usleep(1_500_000)
        #expect(try a.phase == .working)
        try a.say(a.title("◐"))
        usleep(300_000)
        try a.ask()
        try h.replaceServer(SIGTERM)
        #expect(try a.phase == .attention)
        try a.say(Actor.clear + a.title("◑"))
        try h.wait("works on") { try a.phase == .working }
    }

    /// Some turn the mark in their title while they ask, too.
    @Test func anAgentThatNeverRestsIsAnsweredAsWell() throws {
        let h = try Harness(), a = try Actor(h)
        try a.begin()
        try a.say(Actor.question + a.hook("attention"))
        try h.wait("asks") { try a.phase == .attention }
        usleep(600_000)
        #expect(try a.phase == .attention)
        try a.say(Actor.clear + "on it")
        try h.wait("works on") { try a.phase == .working }
        try a.say(a.hook("attention"))
        try h.wait("asks again") { try a.phase == .attention }
        try a.say("\\033]9;conterm-agent:claude:tool:start:t2:Bash:\\a")
        try h.wait("runs it") { try a.phase == .working }
    }

    /// Claude Code says that it starts after it has shortened a conversation.
    @Test func startingAnewInATurnEndsNothing() throws {
        let h = try Harness(), a = try Actor(h)
        try a.begin()
        try a.say(a.hook("start"))
        usleep(500_000)
        #expect(try a.phase == .working)
        try a.say(a.title("✳"))
        try h.wait("is done") { try a.phase == .ready }
        #expect(try a.agent?.stopped == nil)
    }

    @Test func anAgentWithOthersAtWorkIsNotDone() throws {
        let h = try Harness(), a = try Actor(h)
        try a.begin()
        try a.say(a.hook("waiting") + a.title("✳"))
        usleep(1_800_000)
        #expect(try a.phase == .working)
        try a.say(a.title("◐") + a.hook("idle") + a.title("✳"))
        try h.wait("is done") { try a.phase == .ready }
        #expect(try a.agent?.stopped == nil)
    }

    /// In a terminal that asks for it, Claude Code tells its state itself
    /// (OSC 7501), and its title has no mark. The hooks come beside it, some late.
    @Test func whatAnAgentSaysItselfGoesBeforeItsHooks() throws {
        let h = try Harness(), a = try Actor(h)
        func own(_ state: String) -> String { "\\033]7501;state=\(state):app=claude-code\\a" }
        let tool = "\\033]9;conterm-agent:claude:tool:start:t1:Bash:\\a"
        try a.say(own("idle") + own("working") + a.hook("prompt"))
        try h.wait("working") { try a.phase == .working }
        #expect(try a.agent?.transcript == a.conversation("t"))
        try a.say(own("blocked:kind=question") + tool + a.hook("ask"))
        try h.wait("asks") { try a.phase == .attention }
        try a.say(tool)
        usleep(400_000)
        #expect(try a.phase == .attention)
        try a.say(own("working") + a.hook("ask"))
        try h.wait("works on") { try a.phase == .working }
        usleep(400_000)
        #expect(try a.phase == .working)
        try a.say(a.hook("idle") + own("done"))
        try h.wait("is done") { try a.phase == .ready }
        #expect(try a.agent?.stopped == nil)
        // An earlier version's hook says so of one that has nothing to do.
        try a.say(a.hook("attention"))
        usleep(400_000)
        #expect(try a.phase == .ready)
        try a.say(own("working") + own("blocked"))
        try h.wait("asks again") { try a.phase == .attention }
        try h.replaceServer(SIGTERM)
        #expect(try a.phase == .attention)
        try a.say(own("idle"))
        try h.wait("refused") { try a.phase == .ready && a.agent?.stopped == true }
        // Its turn is over though a server it has started runs on, which has a record
        // too; not so with agents that will wake it.
        func left(_ what: String) -> String { own("working:msg=\(Data((what + " still running").utf8).base64EncodedString())") }
        try a.say(own("working") + own("working:id=b1:title=c2VydmU="))
        try h.wait("works") { try a.phase == .working }
        try a.say(left("1 shell") + a.hook("idle"))
        try h.wait("is done, with a server") { try a.phase == .ready }
        #expect(try a.agent?.stopped == nil)
        try h.replaceServer(SIGTERM)
        #expect(try a.phase == .ready)
        try a.say(own("working") + "\\033]7501;state=clear:id=b1\\a")
        try h.wait("woken by its end") { try a.phase == .working }
        try a.say(left("1 shell, 2 agents"))
        usleep(400_000)
        #expect(try a.phase == .working)
        try a.say(own("done"))
        try h.wait("is done again") { try a.phase == .ready }
        // It ends one conversation and begins the next.
        try a.say(a.hook("end") + a.hook("start", "u"))
        try h.wait("the next one") { try a.agent?.transcript == a.conversation("u") }
        #expect(try a.phase == .ready)
        try a.say(own("working") + "\\033]7501;state=clear\\a")
        try h.wait("gone") { try a.agent == nil }
    }

    @Test func reportsCannotCarryEscapes() throws {
        let h = try Harness(), p = try h.start().pane
        #expect(try h.cx(["report", "working", p, "--tool", "x\u{07}\u{1b}]2;owned\u{07}"]).code == 0)
        try h.wait("reported") { try h.call(.init(op: .list)).panes?.first?.agent != nil }
        let info = try h.call(.init(op: .list)).panes?.first
        #expect(info?.agent?.tool == "x2owned" && info?.title?.contains("owned") != true)
    }

    @Test func watchersHearWhatHappens() throws {
        let h = try Harness()
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        _ = CxSocket.writeAll(fd, try Cx.frame(json: Cx.Request(op: .watch)))
        let made = try h.start("true")
        var parser = Cx.Parser(), kinds: [Cx.Event.Kind] = [], buf = [UInt8](repeating: 0, count: 4096)
        var ended = false
        while !ended {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 8000) > 0 else { throw CxSocket.Failure("no event; had \(kinds)") }
            let n = read(fd, &buf, buf.count)
            try #require(n > 0)
            parser.push(Data(buf[0..<n]))
            while let (kind, payload) = try parser.next() {
                guard kind == .event else { continue }
                let e = try JSONDecoder().decode(Cx.Event.self, from: payload)
                kinds.append(e.event)
                #expect(e.pane == made.pane)
                if e.event == .placed { #expect(e.session == made.session) }
                if e.event == .command, e.exitCode == 0 { ended = true }
            }
        }
        #expect(kinds == [.opened, .placed, .command, .command])
    }

    @Test func watchingAloneDoesNotHoldTheServer() throws {
        let h = try Harness(idle: "0.3")
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        _ = CxSocket.writeAll(fd, try Cx.frame(json: Cx.Request(op: .watch)))
        try h.wait("exit") { !h.process.isRunning }
    }

    @Test func skillInstallsAndLeavesOthersAlone() throws {
        let home = NSTemporaryDirectory() + "cxskill-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: home) }
        #expect(throws: (any Error).self) { try CxSkill.install(home: home) }
        try FileManager.default.createDirectory(atPath: home + "/.claude", withIntermediateDirectories: true)
        let file = home + "/.claude/skills/cx/SKILL.md"
        #expect(try CxSkill.install(home: home) == [file] && CxSkill.isInstalled(home: home))
        #expect(CxSkill.text.hasPrefix("---\nname: cx\n"))
        #expect(CxSkill.remove(home: home) == [file] && !CxSkill.isInstalled(home: home))
        try FileManager.default.createDirectory(atPath: home + "/.claude/skills/cx", withIntermediateDirectories: true)
        try "mine".write(toFile: file, atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try CxSkill.install(home: home) }
        #expect(CxSkill.remove(home: home).isEmpty)
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "mine")
        // From a shell of a test copy it goes into the home of that copy.
        let h = try Harness(), staged = home + "/staged"
        try FileManager.default.createDirectory(atPath: staged + "/.claude", withIntermediateDirectories: true)
        for (flag, said) in [("--install", "installed"), ("--remove", "removed")] {
            // The other keeps a mistake here out of the real one.
            let r = try h.cx(["skill", flag], env: ["CONTERM_USER_HOME": staged, "CFFIXED_USER_HOME": home + "/other"])
            #expect(r.code == 0 && r.out.contains("\(said) \(staged)/.claude/skills/cx/SKILL.md"), "\(r.out)")
        }
    }

    @Test func skillHookKeepsTheUsersOwnAndSpeaksOnlyInAPane() throws {
        let home = NSTemporaryDirectory() + "cxhook-\(UUID().uuidString)", fm = FileManager.default
        defer { try? fm.removeItem(atPath: home) }
        for d in [".claude", ".codex"] { try fm.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true) }
        let path = home + "/.claude/settings.json", file = HookFile(path)
        let mine = #"{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"a"}]}],"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"b"}]}]}}"#
        try mine.write(toFile: path, atomically: true, encoding: .utf8)
        let before = try #require(file.read()) as NSDictionary

        try CxSkill.install(home: home)
        try CxSkill.install(home: home)
        CxSkill.refresh(home: home)
        let start = (file.read()?["hooks"] as? [String: Any])?["SessionStart"] as? [[String: Any]]
        #expect(start?.count == 2 && start?.first?["matcher"] as? String == "startup")
        #expect(CxSkill.hookInCodex(home: home) != nil && file.has(CxSkill.hookMark, in: "SubagentStart"))
        let codex = (HookFile(home + "/.codex/hooks.json").read()?["hooks"] as? [String: [[String: Any]]])?["SessionStart"]
        #expect(((codex?.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String) == CxSkill.hook, "its words were trusted")
        let ask = (file.read()?["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]]
        #expect(ask?.filter { $0["matcher"] as? String == "Skill" }.count == 1)
        #expect(!HookFile(home + "/.codex/hooks.json").has(CxSkill.hookMark, in: "PreToolUse"))

        // Of an older version: only the skill was there.
        try mine.write(toFile: path, atomically: true, encoding: .utf8)
        CxSkill.refresh(home: home)
        #expect(file.has(CxSkill.hookMark, in: "SessionStart"))

        CxSkill.remove(home: home)
        #expect(try #require(file.read()) as NSDictionary == before && CxSkill.hookInCodex(home: home) == nil)
        CxSkill.refresh(home: home)
        #expect(!file.has(CxSkill.hookMark, in: "SessionStart"))

        try "not json".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try CxSkill.install(home: home) }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "not json")

        #expect(CxSkill.brief.utf8.count < 2700)
        func say(_ pane: String?, _ hook: String = CxSkill.claudeHook, _ call: String = "") throws -> String {
            let p = Process(), out = Pipe(), input = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", hook]
            p.standardInput = input
            // No server answers there, and it must not be the one of whoever tests.
            p.environment = ["PATH": ServerTests.Harness.bin + ":/usr/bin:/bin", "CX_PANE": pane ?? "", "CX_SOCKET": home + "/none", "HOME": home]
            p.standardOutput = out
            try p.run()
            try? input.fileHandleForWriting.write(contentsOf: Data(call.utf8))
            try? input.fileHandleForWriting.close()
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            #expect(p.terminationStatus == 0)
            return String(decoding: d, as: UTF8.self)
        }
        #expect(try say(nil).isEmpty)
        #expect(try say("ABCD") == CxSkill.brief && say("ABCD", CxSkill.hook) == CxSkill.brief)
        #expect(try say("ABCD", CxSkill.helperHook).contains("SubagentStart") && say(nil, CxSkill.helperHook).isEmpty)

        func call(_ skill: String) -> String { #"{"tool_name":"Skill","tool_input":{"skill":"\#(skill)"}}"# }
        #expect(try say("ABCD", CxSkill.guardHook, call("rex")).contains(#""permissionDecision":"deny""#))
        #expect(try say(nil, CxSkill.guardHook, call("rex")).isEmpty)
        for fine in [call("cx"), call("rexx"), "", "{}", #"{"tool_name":"Bash","tool_input":{"skill":"rex"}}"#] {
            #expect(try say("ABCD", CxSkill.guardHook, fine).isEmpty)
        }
    }

    @Test func aHookStaysWhereItWasTrusted() {
        func group(_ c: String) -> [String: Any] { ["hooks": [["type": "command", "command": c]]] }
        let now = HookFile.setting("new # m", mark: "# m", in: [group("old # m"), group("other"), group("twice # m")])
        #expect(now as NSArray == [group("new # m"), group("other")] as NSArray)
    }

    /// A shell with much to load gets its command once it is ready for it.
    @Test func runWaitsForASlowShell() throws {
        let h = try Harness()
        // Within the shell: a program it runs would show as busy.
        try "zmodload zsh/zselect; zselect -t 400\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        let r = try h.cx(["run", h.start().pane, "echo ready; false"])
        #expect(r.out == "ready" && r.code == 1)
    }

    @Test func splitStartsInItsNeighboursFolder() throws {
        let h = try Harness(), p = try h.start().pane
        try FileManager.default.createDirectory(atPath: h.dir.path + "/a b%20c", withIntermediateDirectories: true)
        #expect(try h.cx(["run", p, "cd 'a b%20c'"]).code == 0)
        try h.wait("folder") { try h.call(.init(op: .list)).panes?.first?.cwd == h.real + "/a b%20c" }
        let q = try h.cx(["split", p]).out
        #expect(try h.cx(["run", q, "pwd"]).out == h.real + "/a b%20c")
        // Another machine's folder is not one of ours.
        try h.send(p, "printf '\\e]7;file://elsewhere.example/srv\\a'; sleep 9\r")
        usleep(300_000)
        #expect(try h.call(.init(op: .list)).panes?.first { $0.id == p }?.cwd == h.real + "/a b%20c")
    }

    /// As from an app that an agent opened: its own settings stay behind, the
    /// rest comes along, and what is asked for by name is kept.
    @Test func aShellIsNotTheAgentsThatOpenedIt() throws {
        let h = try Harness(), p = try h.start().pane, new = UUID().uuidString
        let say = "echo \"<$NO_COLOR|$CLAUDECODE|$KEPT>\""
        try h.send(p, "NO_COLOR=1 CLAUDECODE=1 KEPT=yes \(Harness.bin)/cx attach \(new)\r")
        try h.wait("the new shell") { try h.call(.init(op: .list)).panes?.contains { $0.id == new } == true }
        #expect(try h.cx(["run", new, say]).out == "<||yes>")
        let asked = try h.cx(["new", "-e", "NO_COLOR=1"]).out
        #expect(try h.cx(["run", asked, "echo \"<$NO_COLOR>\""]).out == "<1>")
    }

    private static let bash = (["/opt/homebrew/bin/bash", "/usr/local/bin/bash"] + (CxTools.isMac ? [] : ["/bin/bash"])).first { FileManager.default.isExecutableFile(atPath: $0) }

    @Test(.enabled(if: bash != nil)) func bashReportsItsCommands() throws {
        let h = try Harness()
        try "export FROM_PROFILE=yes\n".write(toFile: h.dir.path + "/.bash_profile", atomically: true, encoding: .utf8)
        let p = try h.cx(["new", "-e", "GHOSTTY_RESOURCES_DIR=\(Harness.resources)"], env: ["SHELL": try #require(Self.bash), "HOME": h.dir.path]).out
        let r = try h.cx(["run", p, "echo $FROM_PROFILE; echo $HISTFILE; shopt -qo posix; echo $?; (exit 7)"])
        #expect(r.out == "yes\n\(h.dir.path)/.bash_history\n1")
        #expect(r.code == 7)
    }
}
