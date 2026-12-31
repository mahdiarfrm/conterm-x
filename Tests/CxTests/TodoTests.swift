import CxCore
import Foundation
import Testing

/// The list of what there is to do: kept for its folder, open or not, and worked
/// through with an agent.
@Suite struct TodoTests {
    typealias Harness = ServerTests.Harness
    private static let hasGit = FileManager.default.isExecutableFile(atPath: "/usr/bin/git")

    private func git(_ dir: String, _ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir, "-c", "user.name=Demo", "-c", "user.email=demo@example.com"] + args
        p.environment = ["PATH": "/usr/bin:/bin", "HOME": dir]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0, "git \(args)")
    }
    private func harness(git isGit: Bool = false) throws -> Harness {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks", shop = h.dir.path + "/shop"
        let ours = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/Resources/blocks/"
        for d in [dir, shop + "/src"] { try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) }
        for f in ["todo.lua", "review.lua"] { try FileManager.default.copyItem(atPath: ours + f, toPath: dir + "/" + f) }
        guard isGit else { return h }
        try git(shop, "init", "-q", "-b", "main")
        try "a\nb\n".write(toFile: shop + "/basket.txt", atomically: true, encoding: .utf8)
        try git(shop, "add", "."); try git(shop, "commit", "-qm", "first")
        return h
    }
    /// `cx todo …`, typed in a folder.
    private func todo(_ h: Harness, _ words: String..., at folder: String = "shop", pane: String? = nil) throws -> String {
        let r = try h.cx(["todo"] + words + ["--cwd", h.real + "/" + folder], pane: pane)
        return r.out
    }
    private func ask(_ h: Harness, _ q: BlockRequest) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try h.call(r)
    }
    private func open(_ h: Harness, beside: String? = nil) throws -> String {
        let r = try ask(h, .init(.open, type: "todo", folder: h.real + "/shop", beside: beside)), id = try #require(r.block, "\(r.error ?? "")")
        try h.wait("the list") { try state(h, id)?["version"]?.integer ?? 0 > 0 }
        return id
    }
    private func state(_ h: Harness, _ id: String) throws -> JSON? { try ask(h, .init(.list)).blocks?.first { $0.id == id }?.state }
    private func items(_ h: Harness, _ id: String) throws -> [String] {
        try (state(h, id)?["items"]?.items ?? []).map { "\($0["id"]?.text ?? "") \($0["status"]?.text ?? "") \($0["text"]?.text ?? "")" }
    }
    @discardableResult private func call(_ h: Harness, _ id: String, _ method: String, _ args: [String: JSON] = [:]) throws -> JSON {
        let r = try ask(h, .init(.call, id: id, method: method, args: .object(args)))
        #expect(r.ok, "\(method): \(r.error ?? "")")
        return r.result ?? .null
    }
    private func view(_ h: Harness, _ id: String, of row: String? = nil) throws -> BlockView {
        try BlockView(call(h, id, "view", row.map { ["of": .text($0)] } ?? [:]), of: #require(ask(h, .init(.inspect, id: id)).contract))
    }
    private func rows(_ h: Harness, _ id: String) throws -> [String] {
        try (view(h, id).rows ?? []).map { "\($0.group ?? "")|\($0.title)|\($0.text ?? "")" }
    }

    // MARK: The list

    /// No block of it is open: what is written down is there all the same.
    @Test func itIsThereWithoutABlock() throws {
        let h = try harness()
        #expect(try todo(h, "list") == "Nothing is left to do")
        #expect(try todo(h, "add", "Prices", "in", "euros") == "1" && todo(h, "add", "x=1 is wrong") == "2")
        #expect(try todo(h, "add", "Softer sound", "first") == "3" && todo(h, "change", "3", "Softer", "sound").isEmpty && todo(h, "first", "3").isEmpty)
        #expect(try todo(h, "list") == "Next\n   3  Softer sound\n   1  Prices in euros\n   2  x=1 is wrong")
        // A folder in it has the same, one beside it its own.
        #expect(try todo(h, "add", "From inside", at: "shop/src") == "4")
        try FileManager.default.createDirectory(atPath: h.dir.path + "/shopping", withIntermediateDirectories: true)
        #expect(try todo(h, "list", at: "shopping") == "Nothing is left to do")
        #expect(try todo(h, "change", "1", "Prices in dollars").isEmpty && todo(h, "first", "4", "2").isEmpty && todo(h, "remove", "3").isEmpty)
        #expect(try todo(h, "list") == "Next\n   4  From inside\n   2  x=1 is wrong\n   1  Prices in dollars")
        #expect(try todo(h, "undo").isEmpty && todo(h, "tick", "4", "2").isEmpty && todo(h, "done", "1", "They", "are").isEmpty)
        #expect(try todo(h, "list") == "Next\n   3  Softer sound")
        #expect(try todo(h, "list", "all").hasSuffix("Done\n   1  Prices in dollars\n      They are\n   2  x=1 is wrong\n   4  From inside"))
        #expect(try todo(h, "done", "9").contains("there is no 9 on the list of shop") && todo(h, "add", " ").contains("say what there is to do"))
        #expect(try todo(h, "again", "2").isEmpty && todo(h, "clear").isEmpty && todo(h, "list", "all") == "Next\n   2  x=1 is wrong\n   3  Softer sound")
        // Each call was a block of its own, and none is left.
        #expect(try ask(h, .init(.list)).blocks?.isEmpty == true)
        try h.reboot()
        #expect(try todo(h, "list") == "Next\n   2  x=1 is wrong\n   3  Softer sound")
    }

    /// The numbers stay apart, and nothing is lost, however many write at once.
    @Test func manyWriteAtOnce() throws {
        let h = try harness(), id = try open(h)
        let done = DispatchGroup(), lock = NSLock()
        nonisolated(unsafe) var numbers: [String] = []
        nonisolated(unsafe) let there = h
        for i in 0..<8 {
            done.enter()
            Thread.detachNewThread {
                let n = (try? self.todo(there, "add", "thing \(i)")) ?? ""
                lock.withLock { numbers.append(n) }
                done.leave()
            }
        }
        done.wait()
        #expect(numbers.sorted() == (1...8).map(String.init))
        try h.wait("all of them") { try items(h, id).count == 8 }
        // Half an entry, of somebody who was cut off.
        let folder = try #require(FileManager.default.contentsOfDirectory(atPath: h.socket + "-kept/todo").first)
        #expect(folder.hasPrefix("shop-"))
        let file = try #require(FileHandle(forWritingAtPath: h.socket + "-kept/todo/\(folder)/journal.jsonl"))
        file.seekToEndOfFile(); file.write(Data(#"{"do":"add","text":"half"#.utf8)); try file.close()
        #expect(try todo(h, "add", "after it") == "9")
        #expect(try todo(h, "list").hasSuffix("   9  after it") && !todo(h, "list").contains("half"))
    }

    @Test(.enabled(if: hasGit)) func aRepositoryHasOneWhereverItIsCheckedOut() throws {
        let h = try harness(git: true)
        try git(h.dir.path + "/shop", "worktree", "add", "-q", h.dir.path + "/other", "-b", "other")
        #expect(try todo(h, "add", "Here") == "1" && todo(h, "add", "There", at: "other") == "2")
        #expect(try todo(h, "list", at: "shop/src") == "Next\n   1  Here\n   2  There")
    }

    // MARK: With an agent

    private func phase(_ h: Harness, _ pane: String, _ phase: String) throws { #expect(try h.cx(["report", phase, pane, "--tool", "claude"]).code == 0) }
    private func agent(_ h: Harness) throws -> String {
        let shell = try h.start().pane
        try h.send(shell, "cd shop; printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; cat\r")
        try h.wait("the agent") { try h.call(.init(op: .list)).panes?.first { $0.id == shell }?.agent != nil }
        return shell
    }

    @Test(.enabled(if: hasGit)) func anAgentGetsOneAfterTheOther() throws {
        let h = try harness(git: true), pane = try agent(h), id = try open(h, beside: pane)
        for s in ["Count twice", "Keep the old list?\nOr not", "Third"] { try call(h, id, "add", ["text": .text(s)]) }
        try h.wait("the agent") { try state(h, id)?["agent"]?["pane"]?.text == pane }
        #expect(try view(h, id).actions?.map(\.title) == ["Give to Claude"] && view(h, id).detail == "3 to do")
        try call(h, id, "work")
        try h.waitText(pane, "Count twice", timeout: 12)
        try h.waitText(pane, "cx todo done 1")
        try phase(h, pane, "working")
        try h.wait("it to be on it") { try rows(h, id) == ["On It|Count twice|", "Next|Keep the old list?|Or not", "Next|Third|"] }
        // What it changes meanwhile is known for this one, also what is new and what it commits.
        let shop = h.dir.path + "/shop"
        try "a\nc\nd\n".write(toFile: shop + "/basket.txt", atomically: true, encoding: .utf8)
        try git(shop, "commit", "-qam", "second")
        try "new\n".write(toFile: shop + "/new.txt", atomically: true, encoding: .utf8)
        #expect(try todo(h, "done", "1", "It counts", pane: pane).isEmpty)
        try "x\n".write(toFile: shop + "/later.txt", atomically: true, encoding: .utf8)
        try h.wait("that it is done") { try view(h, id).rows?.last?.detail == "+3 −1" }
        #expect(try rows(h, id).last == "Done|Count twice|It counts")
        // The repository has nothing of it.
        #expect(!FileManager.default.fileExists(atPath: shop + "/.git/index.lock"))
        // The next one waits until its turn is over.
        #expect(try !h.text(pane).contains("Or not"))
        try phase(h, pane, "ready")
        try h.waitText(pane, "cx todo done 2", timeout: 12)
        try phase(h, pane, "working")
        #expect(try todo(h, "ask", "2", "Keep", "or delete?", pane: pane).isEmpty)
        try h.wait("the question") { try rows(h, id).first == "Needs You|Keep the old list?|Keep or delete?" }
        #expect(try view(h, id).rows?.first?.actions?.first?.key == "enter" && view(h, id).detail?.hasSuffix(", 1 needs you") == true)
        // Nobody waits for the answer.
        try phase(h, pane, "ready")
        try h.waitText(pane, "cx todo done 3", timeout: 12)
        try phase(h, pane, "working")
        try call(h, id, "answer", ["id": .text("2"), "text": .text("Delete it")])
        #expect(try rows(h, id).contains("Next|Keep the old list?|Your answer: Delete it"))
        // It ends its turn and says nothing.
        try phase(h, pane, "ready")
        try h.wait("that it stopped", timeout: 12) { try rows(h, id).first == "Needs You|Third|Claude stopped and didn’t say that it is done" }
        #expect(try !h.text(pane).contains("Delete it") && view(h, id).rows?.first?.pane == pane)
        try call(h, id, "tick", ["ids": .list([.text("3")])])
        try h.waitText(pane, "The answer: Delete it", timeout: 12)
        // What was changed for the first, and nothing that came later.
        let review = try #require(call(h, id, "review", ["id": .text("1")])["pane"]?.text)
        try h.wait("the changes") { try state(h, review)?["version"]?.integer ?? 0 > 0 }
        #expect(try state(h, review)?["files"]?.items.map { $0["path"]?.text } == ["basket.txt", "new.txt"])
        #expect(try view(h, review).detail == "2 files · +3 −1 · Count twice" && view(h, review).actions?.map(\.title) == ["All Changes"])
        try call(h, review, "comment", ["path": .text("basket.txt"), "line": .integer(2), "text": .text("Why?")])
        try call(h, review, "go", ["since": .text("")])
        #expect(try state(h, review)?["to"] == nil && view(h, review).detail?.contains("since Claude began") == true)
    }

    /// "1" for yes has no Return after it. It is no text at the prompt, and the
    /// list goes on once the agent is ready again.
    @Test(.enabled(if: hasGit)) func anAnswerToTheAgentsQuestionIsNothingTyped() throws {
        let h = try harness(), pane = try agent(h), id = try open(h, beside: pane)
        try h.wait("the agent") { try state(h, id)?["agent"]?["pane"]?.text == pane }
        let a = try h.attach(pane)
        try phase(h, pane, "attention")
        a.type("1")
        usleep(400_000)
        try phase(h, pane, "working"); try phase(h, pane, "ready")
        try call(h, id, "work")
        try call(h, id, "add", ["text": .text("First")])
        try h.waitText(pane, "cx todo done 1", timeout: 14)
    }

    /// Something typed there would become a part of what is sent, and another
    /// agent than the one that was meant is left alone.
    @Test func itIsNotPushy() throws {
        let h = try harness(), pane = try agent(h), id = try open(h, beside: pane)
        try h.wait("the agent") { try state(h, id)?["agent"]?["pane"]?.text == pane }
        let a = try h.attach(pane)
        a.type("half a thou")
        try h.waitText(pane, "half a thou")
        try call(h, id, "work")
        try call(h, id, "add", ["text": .text("First")])
        try h.wait("why it waits", timeout: 12) { try view(h, id).detail == "Waits: something is typed there that wasn't sent" }
        #expect(try !h.text(pane).contains("First") && rows(h, id) == ["Next|First|"])
        a.type("ght\r")
        try h.waitText(pane, "cx todo done 1", timeout: 12)
        #expect(try todo(h, "change", "1", "Other words").contains("Claude is on it already"))
        // Taken by hand it is the same one until it is done.
        #expect(try todo(h, "add", "Second") == "2" && todo(h, "next", pane: pane).hasPrefix("First\n\n(Number 1 on the list of shop."))
        // The agent ends, and another one is started in its place. It has the first
        // until then, or it would be given the second. Return comes after the text,
        // and before that nothing ends at a sign for it.
        try h.wait("its line") { try h.text(pane).components(separatedBy: "cx todo done 1").count > 2 }
        a.type("\u{4}")
        try h.wait("its end") { try h.call(.init(op: .list)).panes?.first?.running == false }
        #expect(try todo(h, "done", "1").isEmpty)
        try h.wait("that nobody takes them", timeout: 12) { try view(h, id).actions?.map(\.title) == ["Clear Done"] }
        try h.send(pane, "printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; cat\r")
        try h.wait("the other", timeout: 12) { try view(h, id).actions?.map(\.title) == ["Give to Claude", "Clear Done"] }
        #expect(try !h.text(pane).contains("Second"))
    }

    /// A question is told once, whether the list is open twice or nowhere.
    @Test func aQuestionIsToldOnce() throws {
        let h = try harness(), pane = try agent(h), events = try BlockTests.Watch(h)
        #expect(try todo(h, "add", "First") == "1" && todo(h, "add", "Second") == "2")
        #expect(try todo(h, "ask", "1", "Which?", pane: pane).isEmpty)
        let id = try open(h, beside: pane), other = try open(h)
        #expect(try todo(h, "ask", "2", "Why?", pane: pane).isEmpty)
        for i in [id, other] { try h.wait("the question") { try rows(h, i).contains("Needs You|Second|Why?") } }
        _ = try ask(h, .init(.close, id: other))
        let all = try events.until("closed").filter { $0.name == "notice" }
        #expect(all.map { $0.data?["text"]?.text } == ["Which?", "Why?"] && all.allSatisfy { $0.data?["title"]?.text == "Claude has a question" && $0.data?["asks"]?.flag == true })
        #expect(all.first?.data?["pane"]?.text == pane && [id, other].contains(all.last?.data?["pane"]?.text ?? ""))
    }

    @Test func aTerminalDrawsItToo() throws {
        let h = try harness(), id = try open(h)
        let p = try h.start("cx attach \(id)").pane, a = try h.attach(p, .init(cols: 90, rows: 20))
        try h.waitText(p, "write it down here")
        a.type("a"); try h.waitText(p, "Add something to do")
        a.type("Water the beds\r")
        try h.waitText(p, "Next")
        try h.waitText(p, "Water the beds")
        a.type("\r"); try h.waitText(p, "Edit  Water the beds")
        a.type(" and the pots\r")
        try h.wait("the change") { try items(h, id) == ["1 next Water the beds and the pots"] }
    }
}
