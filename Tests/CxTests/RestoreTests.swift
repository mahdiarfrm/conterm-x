import CxCore
import Foundation
import Testing

/// Coming back after the server, and every shell with it, was ended.
@Suite struct RestoreTests {
    typealias Harness = ServerTests.Harness

    func reattach(_ h: Harness, _ id: String) throws -> ServerTests.Attached {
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

    /// Also in a pane whose home is not the server's, as in a copy of the app
    /// for a test: the agent keeps its conversations in the pane's.
    @Test(arguments: [false, true]) func claudeResumesItsConversation(_ ownHome: Bool) throws {
        let other = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let h = try Harness(env: ownHome ? ["HOME": other.path] : [:]), p = try h.start().pane
        let id = UUID().uuidString.lowercased(), t = try h.conversation("\(id).jsonl")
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

    @Test(arguments: ["codex", "gemini", "opencode"]) func otherAgentsResumeTheirConversation(_ tool: String) throws {
        let h = try Harness(), p = try h.start().pane, id = UUID().uuidString.lowercased(), at = h.dir.path
        let (file, line, call) = switch tool {
        case "codex": ("rollout-2026-12-23T10-00-00-\(id).jsonl", "{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(id)\",\"cwd\":\"\(at)\"}}", "resume \(id)")
        case "gemini": ("session-2026-12-23T10-00-\(id.prefix(8)).jsonl", "{\"sessionId\":\"\(id)\"}\n{\"type\":\"user\"}\n{\"type\":\"user\"}", "--resume \(id)")
        default: ("", "", "--session ses_4aBc09")
        }
        let named = file.isEmpty ? "ses_4aBc09" : try h.conversation(file, of: tool)
        if !file.isEmpty { try (line + "\n").write(toFile: named, atomically: true, encoding: .utf8) }
        try "\(tool)() { echo \"RESUMED $* in $PWD\"; }\n".write(toFile: at + "/.zshrc", atomically: true, encoding: .utf8)
        try h.send(p, "printf '\\e]9;conterm-agent:\(tool):prompt:\(named)\\a\\e]7501;state=done:app=\(tool)\\a'; sleep 30\r")
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first?.agent == Cx.Agent(tool: tool, phase: .ready, transcript: named) }
        try h.restart()
        let a = try reattach(h, p)
        try h.wait("resume") { try h.text(p).replacingOccurrences(of: "\n", with: "").contains("RESUMED \(call) in") }
        _ = a
    }

    /// Nobody attaches here: the panes are to be back without a window.
    @Test func afterARebootEveryPaneStartsByItself() throws {
        let h = try Harness(), one = try h.start(), two = try h.start()
        let beside = try h.cx(["split", one.pane]).out
        let id = UUID().uuidString.lowercased(), t = try h.conversation("\(id).jsonl")
        try "{\"cwd\":\"\(h.dir.path)\"}\n".write(toFile: t, atomically: true, encoding: .utf8)
        // Without a window it is the login shell that starts.
        for f in [".zshrc", ".bashrc", ".bash_profile"] {
            try "claude() { echo \"RESUMED $*\"; }\n".write(toFile: h.dir.path + "/" + f, atomically: true, encoding: .utf8)
        }
        #expect(try h.cx(["run", two.pane, "echo KEPT-$((40+2))"]).code == 0)
        try h.send(beside, "printf '\\e]9;conterm-agent:claude:idle:\(t)\\a'; sleep 30\r")
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first { $0.id == beside }?.agent?.transcript == t }
        let wide = try h.attach(two.pane, .init(cols: 133, rows: 41))
        try h.waitForDisk("panes", two.pane, has: "133")
        try h.waitForDisk("panes", beside, has: id)
        _ = wide
        try h.reboot()
        try h.wait("panes") { Set(try h.call(.init(op: .list)).panes?.map(\.id) ?? []) == [one.pane, beside, two.pane] }
        #expect(try h.call(.init(op: .list)).panes?.first { $0.id == two.pane }?.size == .init(cols: 133, rows: 41))
        try h.waitText(two.pane, "KEPT-42")
        try h.wait("resume") { try h.text(beside).replacingOccurrences(of: "\n", with: "").contains("RESUMED --resume \(id)") }
        #expect(try h.call(.init(op: .sessions)).sessions?.map(\.live).sorted { $0! < $1! } == [1, 2])
    }

    /// Ended before the restart, by whomever, and still in the layout of a
    /// session that is open. And what a pane has now isn't lost to what was put
    /// away when it ended once.
    @Test func afterARebootOnlyWhatRanStarts() throws {
        let h = try Harness(), one = try h.start(), ended = try h.cx(["split", one.pane]).out, again = try h.cx(["split", one.pane]).out
        // As an app has it whose window is open.
        var r = Cx.Request(op: .put)
        r.session = try #require(try h.call(.init(op: .session, id: one.session)).sessions?.first)
        r.session?.open = true
        #expect(try h.call(r).ok)
        #expect(try h.cx(["run", again, "echo BEFORE-$((40+2))"]).code == 0)
        #expect(try h.cx(["kill", ended]).code == 0 && h.cx(["kill", again]).code == 0)
        try h.waitForDisk("ended", again)
        let back = try reattach(h, again), said = try h.cx(["run", again, "echo AFTER-$((40+3))"])
        #expect(said.code == 0, "\(said.out)")
        try h.wait("list") { (try? String(contentsOfFile: "\(h.socket)-running.json", encoding: .utf8)).map { $0.contains(again) && !$0.contains(ended) } ?? false }
        _ = back
        try h.reboot()
        try h.wait("panes") { Set(try h.call(.init(op: .list)).panes?.map(\.id) ?? []) == [one.pane, again] }
        try h.waitText(again, "AFTER-43")
        #expect(try !h.text(again).contains("BEFORE-42"))
    }

    /// The server from before an update runs until the machine restarts, and one
    /// older than 0.25.0 leaves no list of what ran.
    @Test func afterARebootAllStartIfNobodyWroteDownWhatRan() throws {
        let h = try Harness(), one = try h.start(), beside = try h.cx(["split", one.pane]).out
        try h.waitForDisk("panes", beside)
        try h.reboot { try FileManager.default.removeItem(atPath: "\(h.socket)-running.json") }
        try h.wait("panes") { Set(try h.call(.init(op: .list)).panes?.map(\.id) ?? []) == [one.pane, beside] }
    }

    /// Its windows close and open there without a word to the app here.
    @Test func aSessionShownElsewhereOpensHereAfterAReboot() throws {
        let h = try Harness(), left = try h.start().session, shown = try h.start().session
        func put(_ id: String, _ open: Bool?) throws {
            var r = Cx.Request(op: .put)
            r.session = try #require(try h.call(.init(op: .session, id: id)).sessions?.first)
            r.session?.openElsewhere = open
            r.elsewhere = true
            #expect(try h.call(r).ok)
        }
        func open() throws -> Set<String> { Set(try h.call(.init(op: .sessions)).sessions?.filter(\.open).map(\.id) ?? []) }
        try put(shown, true)
        // A phone shows no windows and says nothing of them.
        try put(shown, nil)
        try put(left, true)
        try put(left, false)
        #expect(try open().isEmpty)
        try h.restart()
        #expect(try open().isEmpty)
        try h.reboot()
        // Only a Mac has an app to open it in.
        #expect(try open() == (CxTools.isMac ? [shown] : []))
    }

    /// Anything that isn't an ID would be typed into the shell.
    @Test func whatIsNotAnIDIsNotTyped() throws {
        let h = try Harness(), p = try h.start().pane
        try "opencode() { echo RESUMED; }\n".write(toFile: h.dir.path + "/.zshrc", atomically: true, encoding: .utf8)
        try h.send(p, "printf '\\e]9;conterm-agent:opencode:idle:ses_1;id\\a'; sleep 30\r")
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first?.agent == Cx.Agent(tool: "opencode", phase: .ready) }
        // As a server saved it that took any name.
        try h.restart { try h.saved(p, transcript: "ses_1;id") }
        let a = try reattach(h, p)
        try h.send(p, "echo READY\r")
        try h.wait("shell") { try h.text(p).contains("\nREADY") }
        #expect(try !h.text(p).contains("RESUMED"))
        _ = a
    }

    /// A file that was unpacked or fetched says which folder to go to, and whatever
    /// prints it can name it: neither is a conversation of the agent.
    @Test(arguments: ["elsewhere", "around", "another's", "its own report"]) func aForgedConversationIsNotTaken(_ how: String) throws {
        let h = try Harness(), p = try h.start().pane, id = UUID().uuidString.lowercased(), at = h.dir.path
        _ = try h.conversation("x.jsonl")
        let forged = switch how {
        case "around": at + "/.claude/projects/-work/../../../\(id).jsonl"
        case "another's": try h.conversation("rollout-2026-12-23T10-00-00-\(id).jsonl", of: "codex")
        default: at + "/\(id).jsonl"
        }
        try "{\"cwd\":\"\(at)\"}\n".write(toFile: forged, atomically: true, encoding: .utf8)
        try "claude() { echo RESUMED; }\n".write(toFile: at + "/.zshrc", atomically: true, encoding: .utf8)
        let own = how == "its own report" ? "\\e]7501;state=working:app=claude-code\\a" : ""
        try h.send(p, "printf '\(own)\\e]9;conterm-agent:claude:prompt:\(forged)\\a'; sleep 30\r")
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first?.agent?.phase == .working }
        usleep(300_000)
        #expect(try h.call(.init(op: .list)).panes?.first?.agent == Cx.Agent(tool: "claude", phase: .working))
        try h.restart { try h.saved(p, transcript: forged) }
        let a = try reattach(h, p)
        try h.send(p, "echo READY\r")
        try h.wait("shell") { try h.text(p).contains("\nREADY") }
        #expect(try !h.text(p).contains("RESUMED"))
        _ = a
    }

    /// What an agent prints on the way doesn't take its conversation from it.
    @Test func aForgedConversationLeavesTheRealOne() throws {
        let h = try Harness(), p = try h.start().pane, real = try h.conversation("\(UUID().uuidString.lowercased()).jsonl")
        func agent() throws -> Cx.Agent? { try h.call(.init(op: .list)).panes?.first?.agent }
        try h.send(p, "printf '\\e]9;conterm-agent:claude:start:\(real)\\a\\e]9;conterm-agent:claude:prompt:/etc/x.jsonl\\a'; sleep 30\r")
        try h.wait("agent") { try agent()?.phase == .working }
        #expect(try agent()?.transcript == real)
    }

    @Test func aConversationIsWhereItsAgentKeepsThem() {
        func ok(_ path: String, _ tool: String = "claude", home: String = "/Users/me") -> Bool { AgentConversation.accepts(path, of: tool, home: home) }
        #expect(ok("/Users/me/.claude/projects/-work/a.jsonl") && ok("/Users/me/.claude/projects/-work/a.jsonl", home: "/Users/me/"))
        #expect(ok("/Users/me/.codex/sessions/2026/12/23/rollout-a.jsonl", "codex") && ok("/Users/me/.codex/archived_sessions/rollout-a.jsonl", "codex"))
        #expect(ok("/Users/me/.gemini/tmp/work/chats/session-a.jsonl", "gemini"))
        #expect(ok("ses_4aBc09", "opencode"))
        for path in ["", "a.jsonl", ".claude/projects/a.jsonl", "/a.jsonl", "/Users/you/.claude/projects/-work/a.jsonl",
                     "/Users/me/.claude/projects/-work/a.txt", "/Users/me/.claude/projects.jsonl", "/Users/me/.claude/projects-old/a.jsonl",
                     "/Users/me/.claude/projects/../../a.jsonl", "/Users/me/.claude/projects/./a.jsonl", "/Users/me/.claude/projects//a.jsonl",
                     "/Users/me/.claude/projects/a\u{0}.jsonl", "/Users/me/.claude/projects/\u{15}touch a\r.jsonl", "/Users/me/.claude/projects/..\u{301}/../../a.jsonl",
                     "/Users/me/.codex/sessions/a.jsonl", "ses_4aBc09"] {
            #expect(!ok(path), "\(path.debugDescription)")
        }
        #expect(!ok("/.claude/projects/a.jsonl", home: "") && !ok("/Users/me/.pi/a.jsonl", "pi") && !ok("/Users/me/.claude/projects/-work/a.jsonl", "opencode"))
        for id in ["ses_1;id", "ses_\u{e9}", "/ses_1", "ses_" + String(repeating: "a", count: 61)] { #expect(!ok(id, "opencode")) }
    }

    /// Quotes don't hold for the line editor, which takes a Ctrl-U for one.
    @Test(arguments: ["folder", "id"]) func aTranscriptCannotTypeKeys(_ what: String) throws {
        let h = try Harness(), p = try h.start().pane, id = UUID().uuidString.lowercased(), at = h.dir.path
        let key = "\\u0015touch \(at)/typed\\r"
        let tool = what == "id" ? "gemini" : "codex", named = try h.conversation("rollout-2026-12-23T10-00-00-\(id).jsonl", of: tool)
        try (what == "id" ? "{\"sessionId\":\"\(id)\\u0000\(key)\"}\n{\"type\":\"user\"}\n{\"type\":\"user\"}\n"
            : "{\"payload\":{\"cwd\":\"\(at)\(key)\"}}\n").write(toFile: named, atomically: true, encoding: .utf8)
        try "\(tool)() { echo RESUMED; }\n".write(toFile: at + "/.zshrc", atomically: true, encoding: .utf8)
        try h.send(p, "printf '\\e]9;conterm-agent:\(tool):prompt:\(named)\\a\\e]7501;state=done:app=\(tool)\\a'; sleep 30\r")
        try h.wait("agent") { try h.call(.init(op: .list)).panes?.first?.agent?.transcript == named }
        try h.restart()
        let a = try reattach(h, p)
        try h.send(p, "echo READY\r")
        try h.wait("shell") { try h.text(p).contains("\nREADY") }
        #expect(try !h.text(p).contains("RESUMED") && !FileManager.default.fileExists(atPath: at + "/typed"))
        _ = a
    }

    /// A disk that is full for a while.
    @Test(.enabled(if: geteuid() != 0, "root may write anywhere")) func whatCouldNotBeSavedIsTriedAgain() throws {
        let h = try Harness(), s = try h.start(), dir = h.socket + "-sessions", file = dir + "/" + s.session + ".json"
        try h.wait("the record") { FileManager.default.fileExists(atPath: file) }
        chmod(dir, 0o500)
        defer { chmod(dir, 0o700) }
        var r = Cx.Request(op: .rename, id: s.session)
        r.label = "kept after all"
        #expect(try h.call(r).ok)
        #expect(try h.call(.init(op: .session, id: s.session)).sessions?.first?.label == "kept after all")
        usleep(500_000)
        #expect(try !String(contentsOfFile: file, encoding: .utf8).contains("kept after all"))
        chmod(dir, 0o700)
        try h.wait("the second try") { (try? String(contentsOfFile: file, encoding: .utf8))?.contains("kept after all") == true }
    }

    /// As a Mac goes down: the programs first, then the server.
    @Test func aBlockWhoseProgramDiesFirstIsStillOne() throws {
        let h = try Harness(finish: "30", home: true), file = h.dir.path + "/runs.lua"
        try "return { about = \"Runs\", terminal = function() return \"echo up-$$; cat\" end }".write(toFile: file, atomically: true, encoding: .utf8)
        let s = try h.start(), id = try h.cx(["block", "open", file, "--beside", s.pane]).out
        try h.waitText(id, "up-")
        let pid = try #require(try h.call(.init(op: .list)).panes?.first { $0.id == id }?.pid)
        kill(pid, SIGKILL)
        try h.wait("its end") { try h.call(.init(op: .list)).panes?.contains { $0.id == id } == false }
        try h.restart(SIGKILL)
        var r = Cx.Request(op: .block)
        r.block = .init(.list)
        #expect(try h.call(r).blocks?.first { $0.id == id }?.type == "runs")
    }

    /// The program of a block whose record is damaged goes on.
    @Test func anUnreadableBlockCostsNoProgram() throws {
        let h = try Harness(home: true), file = h.dir.path + "/runs.lua"
        try "return { about = \"Runs\", terminal = function() return \"echo up; cat\" end }".write(toFile: file, atomically: true, encoding: .utf8)
        let id = try h.cx(["block", "open", file]).out, record = h.socket + "-blocks/" + id + ".json"
        try h.waitText(id, "up")
        try h.wait("its record") { FileManager.default.fileExists(atPath: record) }
        let pid = try #require(try h.call(.init(op: .list)).panes?.first { $0.id == id }?.pid)
        try h.replaceServer { try? Data("{".utf8).write(to: URL(fileURLWithPath: record)) }
        usleep(500_000)
        #expect(kill(pid, 0) == 0)
        #expect(try h.call(.init(op: .list)).panes?.contains { $0.id == id } == true)
        #expect(FileManager.default.fileExists(atPath: record))
        kill(pid, SIGKILL)
    }

    /// What it had can't be told, so nothing is thrown away for it.
    @Test func anUnreadableSessionCostsNoHistory() throws {
        let h = try Harness(), s = try h.start()
        try h.send(s.pane, "echo KEPT''THIS\r"); try h.waitText(s.pane, "KEPTTHIS")
        let session = h.socket + "-sessions/" + s.session + ".json", pane = h.socket + "-panes/" + s.pane + ".json"
        try h.wait("the record") { FileManager.default.fileExists(atPath: session) }
        let good = try #require(FileManager.default.contents(atPath: session))
        #expect(try h.call({ var r = Cx.Request(op: .stop); r.on = true; return r }()).ok)
        try h.wait("its end") { !FileManager.default.fileExists(atPath: h.socket) && FileManager.default.fileExists(atPath: pane) }
        try Data("{".utf8).write(to: URL(fileURLWithPath: session))
        try h.restart()
        #expect(FileManager.default.fileExists(atPath: pane))
        try good.write(to: URL(fileURLWithPath: session))
        try h.restart()
        _ = try reattach(h, s.pane).until("KEPTTHIS")
    }

    @Test func endedPanesAreNotKept() throws {
        let h = try Harness(), p = try h.start(), q = try h.cx(["split", p.pane]).out
        try h.wait("both saved") { try h.call(.init(op: .list)).saved?.count == 2 }
        try h.wait("the file") { FileManager.default.fileExists(atPath: h.dir.path + "/s-panes/\(q).json") }
        let mode = try FileManager.default.attributesOfItem(atPath: h.dir.path + "/s-panes/\(q).json")[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try h.cx(["run", q, "exit"]).code == 1)
        try h.wait("forgotten") { try h.call(.init(op: .list)).saved == [p.pane] }
        try h.restart()
        #expect(try h.call(.init(op: .end, id: p.session)).ok)
        #expect(try h.call(.init(op: .list)).saved == [])
        try h.wait("the files to go") { try FileManager.default.contentsOfDirectory(atPath: h.dir.path + "/s-panes").isEmpty }
    }
}

private extension ServerTests.Harness {
    /// The path of a conversation, where that agent keeps them.
    func conversation(_ file: String, of tool: String = "claude") throws -> String {
        let folder = dir.path + (["codex": "/.codex/sessions/2026/12/23", "gemini": "/.gemini/tmp/work/chats"][tool] ?? "/.claude/projects/-work")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return folder + "/" + file
    }

    /// Writes into what was saved of a pane which conversation its agent was in.
    func saved(_ pane: String, transcript: String) throws {
        let file = URL(fileURLWithPath: "\(socket)-panes/\(pane).json")
        var all = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var agent = try #require(all["agent"] as? [String: Any])
        agent["transcript"] = transcript
        all["agent"] = agent
        try JSONSerialization.data(withJSONObject: all).write(to: file, options: .atomic)
    }
}
