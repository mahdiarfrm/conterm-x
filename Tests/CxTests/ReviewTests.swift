import CxCore
import Foundation
import Testing

/// The changes of a repository as a block: what is listed, what is said about
/// a line, and how that gets to the agent.
@Suite struct ReviewTests {
    typealias Harness = ServerTests.Harness
    private static let hasGit = FileManager.default.isExecutableFile(atPath: "/usr/bin/git")

    // MARK: Lines

    private func lines(_ s: String) -> [String] {
        Changes(s).lines.map { l in
            let sign = switch l.kind { case .same: " "; case .added: "+"; case .removed: "-"; case .gap: "@\(l.skipped)" }
            return "\(l.old.map(String.init) ?? "")|\(l.new.map(String.init) ?? "")|\(sign)\(l.text)"
        }
    }

    @Test func linesHaveTheirNumbers() {
        let text = "@@ -1,2 +1,3 @@\n a\n+b\n c\n@@ -10,3 +11,2 @@ func total()\n x\n-y\n z\n\\ No newline at end of file\n"
        #expect(lines(text) == ["1|1| a", "|2|+b", "2|3| c", "||@7func total()", "10|11| x", "11||-y", "12|12| z"])
        let c = Changes(text)
        #expect(c.added == 1 && c.removed == 1 && c.starts == [1, 5])
    }

    /// Of a side without lines git names the line before.
    @Test func newAndDeletedFiles() {
        #expect(lines("@@ -0,0 +1,2 @@\n+a\n+\n") == ["|1|+a", "|2|+"])
        #expect(lines("@@ -1 +0,0 @@\n-a\n") == ["1||-a"])
        #expect(lines("@@ -5,0 +6 @@\n+new\n") == ["||@5", "|6|+new"])
        #expect(lines("") == [] && lines("nothing\nof it\n") == [])
    }

    /// Lines that look like something else, and text that stops in the middle.
    @Test func whatALineSaysIsNoHead() {
        #expect(lines("@@ -1,2 +1 @@\n--- a/x\n-@@ -1 +1 @@\n+++ b/x\n") == ["1||--- a/x", "2||-@@ -1 +1 @@", "|1|+++ b/x"])
        #expect(lines("@@ -1,9 +1,9 @@\n a\n+b\n") == ["1|1| a", "|2|+b"])
        #expect(lines("@@ -99999999999999999999,1 +1 @@\n+a\n") == [])
        #expect(lines("@@ -1,-1 +1 @@\n+a\n") == [])
    }

    private func marked(_ a: String, _ b: String) -> [String?] {
        Changes("@@ -1 +1 @@\n-\(a)\n+\(b)\n").lines.map { l in l.changed.map { String(Array(l.text)[$0]) } }
    }
    @Test func wordsThatChanged() {
        #expect(marked("let total = 1", "let total = 25") == ["1", "25"])
        #expect(marked("    return count", "    return counter") == ["count", "counter"])
        #expect(marked("call(a)", "call(a, b)") == ["", ", b"])
        // Two lines with little in common are just two lines.
        #expect(marked("    alpha beta", "    something else") == [nil, nil])
        #expect(marked("é = 1", "é = 2") == ["1", "2"])
        // Three for one stand for nothing.
        #expect(Changes("@@ -1 +1,2 @@\n-let a = 1\n+let a = 2\n+let b = 1\n").lines.allSatisfy { $0.changed == nil })
    }

    private func note(_ id: String, _ line: Int?, was: Bool = false) -> BlockView.Note {
        let all: [String: JSON?] = ["id": .text(id), "text": .text(id), "line": line.map { .integer($0) }, "was": was ? .flag(true) : nil]
        return try! JSONDecoder().decode(BlockView.Note.self, from: JSONEncoder().encode(JSON.object(some: all)))
    }
    @Test func notesAreBelowTheirLines() {
        //                0    1    2    3    4    5     6
        let c = Changes("@@ -1,2 +1,3 @@\n a\n+b\n c\n@@ -10,3 +11,2 @@\n x\n-y\n z\n")
        let all = c.places(of: [note("none", nil), note("b", 2), note("y", 11, was: true), note("z", 12), note("hidden", 7), note("after", 90)])
        #expect(all.mapValues { $0.map(\.id) } == [-1: ["none"], 1: ["b"], 5: ["y"], 6: ["z", "after"], 3: ["hidden"]])
        #expect(c.isAtItsLine(note("b", 2), below: 1) && !c.isAtItsLine(note("hidden", 7), below: 3) && !c.isAtItsLine(note("b", 2), below: 99))
    }

    /// What is said stays with its line while the file goes on changing.
    @Test func aLineIsFoundAgain() {
        let old = Changes("@@ -1,2 +1,3 @@\n a\n+b\n c\n")
        func now(_ text: String, _ i: Int = 1) -> Int? { Changes(text).place(of: old.lines[i]) }
        #expect(now("@@ -1,2 +1,4 @@\n+new\n a\n+b\n c\n") == 2)
        // It says something else now, and is still the one that is meant.
        #expect(now("@@ -1,2 +1,3 @@\n a\n+bb\n c\n") == 1 && now("") == nil)
        // With no line of its kind left it goes to another, but to none that is hidden.
        #expect(now("@@ -9 +8,0 @@\n-z\n", 0) == 1)
    }

    @Test func aRemovedLineIsNamedAsItWas() throws {
        let c = Changes("@@ -4 +4 @@\n-old\n+new\n")
        var p = BlockView.Part(.changes)
        #expect(p.call(saying: "Why?", about: c.lines[1]) == nil)
        p.call = .init("comment", .object(["path": .text("a")])); p.into = "text"; p.at = "line"; p.was = "was"
        #expect(p.call(saying: "Why?", about: c.lines[1])?.args == .object(["path": .text("a"), "text": .text("Why?"), "line": .integer(4), "was": .flag(true)]))
        #expect(p.call(saying: "Why?", about: c.lines[2])?.args == .object(["path": .text("a"), "text": .text("Why?"), "line": .integer(4)]))
        // Lines that aren't shown are none to speak of.
        #expect(c.lines[0].kind == .gap && p.call(saying: "Why?", about: c.lines[0]) == nil)
    }

    // MARK: The block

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
    private func put(_ h: Harness, _ f: String, _ s: String) throws { try s.write(toFile: h.dir.path + "/repo/" + f, atomically: true, encoding: .utf8) }

    private func harness() throws -> Harness {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks", repo = h.dir.path + "/repo"
        let ours = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/Resources/blocks/"
        for d in [dir, repo + "/sub"] { try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) }
        for b in ["review.lua", "files.lua"] { try FileManager.default.copyItem(atPath: ours + b, toPath: dir + "/" + b) }
        try git(repo, "init", "-q", "-b", "main")
        try put(h, "main.txt", (1...30).map { "line \($0)\n" }.joined())
        try put(h, "old.txt", "a\nb\nc\nd\ne\n"); try put(h, "gone.txt", "x\n")
        try git(repo, "add", "."); try git(repo, "commit", "-qm", "first")
        return h
    }
    private func ask(_ h: Harness, _ q: BlockRequest) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try h.call(r)
    }
    private func open(_ h: Harness, _ args: [String: JSON] = [:], beside: String? = nil) throws -> String {
        let q = BlockRequest(.open, type: "review", args: .object(args), folder: h.real + "/repo", beside: beside)
        let r = try ask(h, q), id = try #require(r.block, "\(r.error ?? "")")
        try h.wait("the changes") { try state(h, id)?["version"]?.integer ?? 0 > 0 || state(h, id)?["problem"] != nil }
        return id
    }
    private func state(_ h: Harness, _ id: String) throws -> JSON? { try ask(h, .init(.list)).blocks?.first { $0.id == id }?.state }
    @discardableResult private func call(_ h: Harness, _ id: String, _ method: String, _ args: [String: JSON] = [:]) throws -> JSON {
        let r = try ask(h, .init(.call, id: id, method: method, args: .object(args)))
        #expect(r.ok, "\(method): \(r.error ?? "")")
        return r.result ?? .null
    }
    private func refusal(_ h: Harness, _ id: String, _ method: String, _ args: [String: JSON] = [:]) throws -> String {
        let r = try ask(h, .init(.call, id: id, method: method, args: .object(args)))
        #expect(!r.ok, "\(method) was done")
        return r.error ?? ""
    }
    private func view(_ h: Harness, _ id: String, of row: String? = nil) throws -> BlockView {
        try BlockView(call(h, id, "view", row.map { ["of": .text($0)] } ?? [:]), of: #require(ask(h, .init(.inspect, id: id)).contract))
    }
    private func files(_ h: Harness, _ id: String) throws -> [String] {
        try (state(h, id)?["files"]?.items ?? []).map {
            "\($0["status"]?.text ?? "") \($0["path"]?.text ?? "") +\($0["added"]?.integer ?? -1) -\($0["removed"]?.integer ?? -1)"
        }
    }

    @Test(.enabled(if: hasGit), arguments: BlockGitTests.Trap.all) func aRepositoryStartsNoProgramOfItsOwn(_ trap: BlockGitTests.Trap) throws {
        let h = try harness()
        try BlockGitTests.plant(trap, in: h.dir.path + "/repo", file: "old.txt", dir: h.dir.path)
        let id = try open(h)
        #expect(!FileManager.default.fileExists(atPath: h.dir.path + "/ran"))
        let found = try files(h, id)
        if trap.reads { #expect(found.contains { $0.hasPrefix("M old.txt ") }, "\(found)") }
    }

    @Test(.enabled(if: hasGit)) func everyKindOfChange() throws {
        let h = try harness(), repo = h.dir.path + "/repo"
        try put(h, "main.txt", (1...30).map { $0 == 20 ? "line twenty\n" : "line \($0)\n" }.joined() + "more\n")
        try git(repo, "mv", "old.txt", "a new name.txt")
        try FileManager.default.removeItem(atPath: repo + "/gone.txt")
        try put(h, "sub/fresh \"ü\".txt", "one\ntwo")
        try put(h, "-- a.txt", ""); try put(h, ".gitignore", "*.log\n"); try put(h, "no.log", "x")
        try Data([0, 1, 2]).write(to: URL(fileURLWithPath: repo + "/data.bin"))
        try FileManager.default.createSymbolicLink(atPath: repo + "/link", withDestinationPath: "/etc/passwd")
        let id = try open(h)
        #expect(try files(h, id) == ["A -- a.txt +0 -0", "A .gitignore +1 -0", "R a new name.txt +0 -0", "A data.bin +0 -0", "D gone.txt +0 -1",
                                     "A link +0 -0", "M main.txt +2 -1", "A sub/fresh \"ü\".txt +2 -0"])
        let v = try view(h, id)
        #expect(v.title == "repo" && v.detail == "8 files · +5 −2 · not committed", "\(v.detail ?? "")")
        #expect(v.rows?.first { $0.title == "main.txt" }?.detail == "+2 −1")
        let main = try view(h, id, of: "main.txt"), text = try #require(main.parts?.first?.text)
        #expect(main.parts?.first?.kind == "changes" && Changes(text).lines.map(\.text).contains("line twenty"))
        #expect(try view(h, id, of: "link").note == "A link" && view(h, id, of: "data.bin").note == "This is no text" && view(h, id, of: "-- a.txt").note == "Empty file")
        #expect(try view(h, id, of: "a new name.txt").detail?.hasSuffix("renamed from old.txt") == true)
        #expect(try Changes(#require(view(h, id, of: "sub/fresh \"ü\".txt").parts?.first?.text)).lines.map(\.text) == ["one", "two"])
        #expect(try Changes(#require(view(h, id, of: "gone.txt").parts?.first?.text)).lines.map(\.old) == [1])
        // What git is asked leaves nothing behind.
        #expect(!FileManager.default.fileExists(atPath: repo + "/.git/index.lock"))
    }

    /// Without a Neovim its file is shown in the file manager.
    @Test(.enabled(if: hasGit)) func aFileIsShownWhereItIs() throws {
        let h = try harness()
        try put(h, "main.txt", "changed\n")
        let id = try open(h)
        let files = try #require(call(h, id, "show", ["path": .text("main.txt")])["pane"]?.text)
        #expect(try ask(h, .init(.list)).blocks?.first { $0.id == files }?.type == "files")
        try h.wait("the file") { try self.state(h, files)?["selected"]?.items.compactMap(\.text) == ["main.txt"] }
        try FileManager.default.removeItem(atPath: h.dir.path + "/repo/gone.txt")
        try h.wait("the change") { try self.files(h, id).contains { $0.hasPrefix("D gone.txt") } }
        #expect(try refusal(h, id, "show", ["path": .text("gone.txt")]).contains("is deleted"))
    }

    @Test(.enabled(if: hasGit)) func commentsFollowTheirLine() throws {
        let h = try harness()
        try put(h, "main.txt", (1...30).map { $0 == 20 ? "line twenty\n" : "line \($0)\n" }.joined())
        let id = try open(h)
        let a = try #require(call(h, id, "comment", ["path": .text("main.txt"), "line": .integer(20), "text": .text(" Say 20. ")])["id"]?.text)
        try call(h, id, "comment", ["path": .text("main.txt"), "line": .integer(20), "was": .flag(true), "text": .text("Why?")])
        // One that nobody has changed can be meant as well.
        try call(h, id, "comment", ["path": .text(h.real + "/repo/main.txt"), "line": .integer(2), "text": .text("And this?")])
        #expect(try refusal(h, id, "comment", ["path": .text("main.txt"), "line": .integer(99), "text": .text("x")]).contains("main.txt has no line 99"))
        #expect(try refusal(h, id, "comment", ["path": .text("../../etc/passwd"), "line": .integer(1), "text": .text("x")]).contains("not in the repository"))
        #expect(try refusal(h, id, "comment", ["path": .text("main.txt"), "line": .integer(1), "text": .text(" \n")]).contains("say something"))
        let text = try #require(call(h, id, "comments")["text"]?.text)
        #expect(text == """
            I have looked at your changes. 3 comments:

            1. main.txt, line 20
            > line twenty
            Say 20.

            2. main.txt, line 20 as it was before
            > line 20
            Why?

            3. main.txt, line 2
            > line 2
            And this?
            """)
        func notes() throws -> [BlockView.Note] { try #require(view(h, id, of: "main.txt").parts?.first?.notes) }
        #expect(try notes().map(\.line) == [20, 20, 2] && notes().map(\.was) == [nil, true, nil])
        // Two lines more above it, and it goes with its own.
        try put(h, "main.txt", "new\nnew\n" + (1...30).map { $0 == 20 ? "line twenty\n" : "line \($0)\n" }.joined())
        try h.wait("the comment to follow", timeout: 12) { try notes().map(\.line) == [22, 20, 4] }
        // The line has become another.
        try put(h, "main.txt", (1...30).map { "line \($0)\n" }.joined() + "end\n")
        try h.wait("the line to be gone", timeout: 12) { try notes().map(\.line) == [nil, nil, 2] }
        #expect(try notes()[0].detail == "The line has changed: line twenty")
        try call(h, id, "change", ["id": .text(a), "text": .text("Never mind")])
        #expect(try notes()[0].text == "Never mind")
        try call(h, id, "remove", ["id": .text(a)])
        #expect(try notes().count == 2)
    }

    @Test(.enabled(if: hasGit)) func seenUntilItChangesAgain() throws {
        let h = try harness()
        try put(h, "main.txt", "short\n"); try put(h, "z.txt", "z\n"); try put(h, "b.txt", "b\n")
        let id = try open(h)
        func seen() throws -> [String] { try (view(h, id).rows ?? []).filter { $0.icon == "check" }.map(\.title) }
        #expect(try call(h, id, "seen", ["paths": .list([.text("main.txt")])])["row"]?.text == "z.txt")
        #expect(try call(h, id, "seen", ["paths": .list([.text("z.txt")])])["row"]?.text == "b.txt")
        #expect(try seen() == ["main.txt", "z.txt"])
        #expect(try call(h, id, "seen", ["paths": .list([.text("b.txt")])])["row"] == nil)
        #expect(try view(h, id).detail?.hasSuffix("all seen") == true)
        try put(h, "z.txt", "zz\n")
        try h.wait("it to be new again", timeout: 12) { try seen() == ["b.txt", "main.txt"] }
        try call(h, id, "seen", ["paths": .list([.text("b.txt")]), "on": .flag(false)])
        #expect(try seen() == ["main.txt"])
        // It is kept with the block.
        try h.restart()
        try h.wait("the next one") { try state(h, id) != nil }
        try h.wait("the same", timeout: 12) { try seen() == ["main.txt"] }
    }

    /// An agent that commits has still changed what it did.
    @Test(.enabled(if: hasGit)) func commitsSinceTheAgentBegan() throws {
        let h = try harness(), repo = h.dir.path + "/repo", shell = try h.start().pane
        // The reflog knows whole seconds.
        usleep(1_100_000)
        try h.send(shell, "cd repo; printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; cat\r")
        func info() throws -> Cx.PaneInfo? { try h.call(.init(op: .list)).panes?.first { $0.id == shell } }
        try h.wait("the agent") { try info()?.agent != nil }
        #expect(try abs((info()?.began ?? 0) - Date().timeIntervalSince1970) < 10)
        usleep(1_100_000)
        try put(h, "main.txt", "short\n")
        try git(repo, "commit", "-qam", "second")
        try put(h, "new.txt", "n")
        let id = try open(h, beside: shell)
        #expect(try files(h, id) == ["M main.txt +1 -30", "A new.txt +1 -0"])
        #expect(try state(h, id)?["agent"]?["pane"]?.text == shell && view(h, id).detail?.hasSuffix("since Claude began") == true)
        let only = try #require(view(h, id).actions?.first { $0.title == "Commits Too" })
        #expect(only.on == true)
        try call(h, id, "commits", ["on": .flag(false)])
        try h.wait("only what isn't committed") { try files(h, id) == ["A new.txt +1 -0"] }
        // Seen, it is only news that is of interest.
        try call(h, id, "commits", ["on": .flag(true)])
        try h.wait("all of it") { try files(h, id).count == 2 }
        try put(h, "main.txt", "short\nagain\n")
        try h.wait("another change", timeout: 12) { try files(h, id).first == "M main.txt +2 -30" }
        func ticks() throws -> [Bool]? { try view(h, id).rows?.filter { $0.group == nil }.map { $0.icon == "check" } }
        try call(h, id, "reviewed")
        #expect(try files(h, id) == ["M main.txt +1 -0", "A new.txt +1 -0"] && ticks() == [true, true])
        #expect(try state(h, id)?["ahead"]?.flag == false && view(h, id).detail?.hasSuffix("all seen") == true)
        try call(h, id, "go")
        #expect(try files(h, id).count == 2)
        // To commit it changes nothing about that, and what comes later is still found.
        try git(repo, "add", "-A")
        try git(repo, "commit", "-qm", "third")
        try h.wait("the commit", timeout: 12) { try state(h, id)?["ahead"]?.flag == true }
        #expect(try files(h, id) == ["M main.txt +1 -0", "A new.txt +1 -0"] && ticks() == [true, true])
        // What nobody can have seen isn't marked, though it is committed by now.
        try put(h, "late.txt", "l\n")
        try git(repo, "add", "-A")
        try git(repo, "commit", "-qm", "fourth")
        try call(h, id, "reviewed")
        #expect(try files(h, id) == ["A late.txt +1 -0", "M main.txt +1 -0", "A new.txt +1 -0"] && ticks() == [false, true, true])
        #expect(try view(h, id).detail?.hasSuffix("since your review") == true)
        try call(h, id, "reviewed")
        let none = try view(h, id)
        #expect(try files(h, id) == [] && none.detail == "Nothing has changed since your review" && none.rows?.map(\.title) == ["fourth", "third", "second", "first"])
        try call(h, id, "go", ["since": .text("main~3")])
        #expect(try files(h, id).count == 3 && state(h, id)?["since"]?.text == "main~3")
        #expect(try refusal(h, id, "go", ["since": .text("nowhere")]).contains("no commit or branch “nowhere”"))
        #expect(try refusal(h, id, "go", ["since": .text("--output=/tmp/x")]).contains("no commit or branch"))
        #expect(try refusal(h, id, "go", ["path": .text("/")]).contains("/ is in no git repository"))
        #expect(try files(h, id).count == 3)
    }

    @Test(.enabled(if: hasGit)) func whatWasCommittedBefore() throws {
        let h = try harness(), repo = h.dir.path + "/repo"
        try git(repo, "mv", "old.txt", "a new name.txt")
        try put(h, "main.txt", "short\n")
        try git(repo, "commit", "-qam", "second\n\nAnd why.")
        try put(h, "main.txt", "short\nagain\n")
        let id = try open(h)
        try h.wait("the commits") { try view(h, id).rows?.count == 3 }
        let rows = try #require(view(h, id).rows), commit = rows[1]
        #expect(rows.map(\.title) == ["main.txt", "second", "first"] && rows.map(\.group) == [nil, "Commits", "Commits"])
        #expect(try call(h, id, "history")["commits"]?.items.map { $0["what"]?.text } == ["second", "first"])
        // Beside the list: what it says of itself, and its files.
        #expect(try call(h, id, "select", ["paths": .list([.text(commit.id)])])["row"]?.text == commit.id)
        try h.wait("what it did") { try view(h, id, of: commit.id).parts != nil }
        let look = try view(h, id, of: commit.id)
        #expect(look.title == "second" && look.detail?.hasPrefix("2 files · Demo · ") == true && look.parts?.first?.text == "And why.")
        #expect(look.parts?.last?.rows?.map { "\($0.title) \($0.detail ?? "")" } == ["a new name.txt +0 −0", "main.txt +1 −30"])
        // Opened, it is shown as any other changes are.
        let open = try #require(commit.call)
        _ = try ask(h, .init(.call, id: id, method: open.method, args: open.args))
        #expect(try files(h, id) == ["R a new name.txt +0 -0", "M main.txt +1 -30"])
        let then = try view(h, id)
        #expect(then.back?.method == "back" && then.rows?.count == 2 && then.detail?.hasSuffix(" second") == true && then.actions?.isEmpty == true)
        // Asked for what is there now, or told to go back, it does.
        #expect(try call(h, id, "back")["row"]?.text == commit.id)
        #expect(try files(h, id) == ["M main.txt +1 -0"] && view(h, id).back == nil && state(h, id)?["to"] == nil)
        // The first of all was compared with nothing.
        try call(h, id, "commit", ["commit": .text("HEAD~1")])
        #expect(try files(h, id) == ["A gone.txt +1 -0", "A main.txt +30 -0", "A old.txt +5 -0"])
        try call(h, id, "go")
        #expect(try files(h, id) == ["M main.txt +1 -0"] && view(h, id).back == nil)
        #expect(try refusal(h, id, "back").contains("what is there now"))
        for bad in ["nowhere", "--output=/tmp/x"] { #expect(try refusal(h, id, "commit", ["commit": .text(bad)]).contains("no commit “\(bad)”")) }
        // One that is made meanwhile comes first.
        try git(repo, "commit", "-qam", "third")
        try h.wait("the new one", timeout: 12) { try view(h, id).rows?.map(\.title) == ["third", "second", "first"] }
        #expect(try view(h, id).detail == "Nothing has changed")
    }

    @Test(.enabled(if: hasGit)) func commentsGoToTheAgent() throws {
        let h = try harness(), shell = try h.start().pane
        try put(h, "main.txt", "short\n")
        let id = try open(h, beside: shell)
        try call(h, id, "comment", ["path": .text("main.txt"), "line": .integer(1), "text": .text("Longer,\nplease.")])
        #expect(try view(h, id).actions?.first?.title == "Copy 1 Comment")
        #expect(try call(h, id, "copy")["copy"]?.text?.hasSuffix("main.txt, line 1\n> short\nLonger,\nplease.") == true)
        #expect(try view(h, id, of: "main.txt").parts?.first?.notes?.first?.detail == "Copied" && refusal(h, id, "copy").contains("no new comments"))
        let said = try #require(try state(h, id)?["comments"]?.items.first?["id"]?.text)
        try call(h, id, "change", ["id": .text(said), "text": .text("Longer,\nplease.")])
        #expect(try refusal(h, id, "send").contains("no agent works in this repository"))
        // To a shell it would be a command.
        #expect(try refusal(h, id, "send", ["to": .text(shell)]).contains("No agent runs in it"))
        try h.send(shell, "cd repo; printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; cat\r")
        try h.wait("the agent") { try state(h, id)?["agent"]?["pane"]?.text == shell }
        #expect(try view(h, id).actions?.first?.title == "Send 1 Comment to Claude")
        // Nor is it an answer.
        #expect(try h.cx(["report", "attention", shell, "--tool", "claude"]).code == 0)
        #expect(try refusal(h, id, "send").contains("Claude has asked something"))
        #expect(try h.cx(["report", "ready", shell, "--tool", "claude"]).code == 0)
        #expect(try !h.text(shell).contains("please."))
        try h.wait("it to rest") { try state(h, id)?["agent"]?["phase"]?.text == "ready" }
        #expect(try call(h, id, "send")["count"]?.integer == 1)
        try h.waitText(shell, "I have looked at your changes. One comment:")
        try h.waitText(shell, "please.")
        #expect(try view(h, id).actions?.map(\.title) == ["Mark Reviewed"] && view(h, id, of: "main.txt").parts?.first?.notes?.first?.detail == "Sent")
        #expect(try refusal(h, id, "send").contains("no new comments"))
        try put(h, "main.txt", "a longer one\n")
        try h.wait("what came of it", timeout: 12) { try view(h, id, of: "main.txt").parts?.first?.notes?.first?.detail == "Changed since" }
        try call(h, id, "clear")
        #expect(try state(h, id)?["comments"]?.items.isEmpty != false)
    }

    @Test(.enabled(if: hasGit)) func aTerminalDrawsItToo() throws {
        let h = try harness()
        try put(h, "main.txt", (1...30).map { $0 == 20 ? "line twenty\n" : "line \($0)\n" }.joined())
        let id = try open(h)
        try call(h, id, "comment", ["path": .text("main.txt"), "line": .integer(20), "text": .text("Why not 20?")])
        let p = try h.start("cx attach \(id)").pane, a = try h.attach(p, .init(cols: 90, rows: 30))
        try h.waitText(p, "main.txt  +1 −1")
        a.type(" "); try h.waitText(p, "  20 + line twenty")
        try h.waitText(p, "▏ Why not 20?")
        #expect(try h.text(p).contains("  20 - line 20") && h.text(p).contains("⋯ 16 lines"))
        // On the first line that is shown, which is 17.
        a.type("\r"); try h.waitText(p, "About line 17")
        a.type("Here\r")
        try h.wait("the comment") { try state(h, id)?["comments"]?.items.last?["line"]?.integer == 17 }
        try h.waitText(p, "▏ Here")
        // No agent is there: they are for the clipboard of this terminal.
        try h.waitText(p, "1 Copy 2 Comments")
        a.type("1"); try h.waitText(p, "Copied")
        _ = a
    }

    /// Text that would end the paste and go on as if it was typed.
    @Test func whatIsSaidStaysInItsPaste() throws {
        let h = try Harness(home: true), p = try h.start().pane
        let file = h.dir.path + "/got"
        try h.send(p, "stty raw -echo; printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; dd bs=1 count=30 of=\(file) 2>/dev/null; stty sane\r")
        try h.wait("the agent") { try h.call(.init(op: .list)).panes?.first?.agent != nil }
        #expect(try ask(h, .init(.call, id: p, method: "say", args: .object(["text": .text("a\u{1b}[201~\rb\tc\nd\u{9b}")]))).ok)
        let want = "\u{1b}[200~a[201~b\tc\nd\u{1b}[201~\r"
        try h.wait("what it got") { (try? Data(contentsOf: URL(fileURLWithPath: file)))?.count ?? 0 >= want.utf8.count || (try? h.cx(["send", p, "x"])) == nil }
        #expect(try String(decoding: Data(contentsOf: URL(fileURLWithPath: file)), as: UTF8.self).hasPrefix(want))
    }
}
