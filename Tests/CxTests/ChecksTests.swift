import CxCore
import Foundation
import Testing

/// The commands that show whether something works: what is read from what they
/// print, when they run, and who waits for them.
@Suite struct ChecksTests {
    typealias Harness = ServerTests.Harness
    private static let hasGit = FileManager.default.isExecutableFile(atPath: "/usr/bin/git")
    private static let top = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path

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
    private func write(_ h: Harness, _ path: String, _ text: String) throws {
        let whole = h.dir.path + "/shop/" + path
        try FileManager.default.createDirectory(atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: whole, atomically: true, encoding: .utf8)
    }
    private func harness(git isGit: Bool = false, _ files: [String: String] = [:]) throws -> Harness {
        // The shell that the commands are run by, with a file of its own.
        let h = try Harness(home: true, env: ["SHELL": "/bin/sh"]), dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for f in ["checks.lua", "todo.lua", "review.lua"] { try FileManager.default.copyItem(atPath: Self.top + "/Resources/blocks/" + f, toPath: dir + "/" + f) }
        try write(h, "state", "good\n")
        for (f, text) in files { try write(h, f, text) }
        guard isGit else { return h }
        let shop = h.dir.path + "/shop"
        try git(shop, "init", "-q", "-b", "main"); try git(shop, "add", "."); try git(shop, "commit", "-qm", "first")
        return h
    }
    /// `cx checks …`, typed in the folder.
    private func checks(_ h: Harness, _ words: String..., at folder: String = "shop") throws -> (out: String, code: Int32) {
        try h.cx(["checks"] + words + ["--cwd", h.real + "/" + folder])
    }
    private func ask(_ h: Harness, _ q: BlockRequest) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try h.call(r)
    }
    private func open(_ h: Harness, _ type: String = "checks", beside: String? = nil) throws -> String {
        let r = try ask(h, .init(.open, type: type, folder: h.real + "/shop", beside: beside)), id = try #require(r.block, "\(r.error ?? "")")
        try h.wait("the block") { try state(h, id)["version"]?.integer ?? 0 > 0 }
        return id
    }
    private func state(_ h: Harness, _ id: String) throws -> [String: JSON] { try ask(h, .init(.list)).blocks?.first { $0.id == id }?.state.fields ?? [:] }
    private func phase(_ h: Harness, _ id: String) throws -> String { try state(h, id)["phase"]?.text ?? "" }
    @discardableResult private func call(_ h: Harness, _ id: String, _ method: String, _ args: [String: JSON] = [:]) throws -> JSON {
        let r = try ask(h, .init(.call, id: id, method: method, args: .object(args)))
        #expect(r.ok, "\(method): \(r.error ?? "")")
        return r.result ?? .null
    }
    private func view(_ h: Harness, _ id: String, of row: String? = nil) throws -> BlockView {
        try BlockView(call(h, id, "view", row.map { ["of": .text($0)] } ?? [:]), of: #require(ask(h, .init(.inspect, id: id)).contract))
    }
    private func rows(_ h: Harness, _ id: String) throws -> [String] { try (view(h, id).rows ?? []).map { "\($0.group ?? "")|\($0.title)|\($0.text ?? "")" } }

    private func says(_ h: Harness, _ pane: String, _ phase: String) throws { #expect(try h.cx(["report", phase, pane, "--tool", "claude"]).code == 0) }
    private func agent(_ h: Harness) throws -> String {
        let shell = try h.start().pane
        try h.send(shell, "cd shop; printf '\\e]9;conterm-agent:claude:start:/t.jsonl\\a'; cat\r")
        try h.wait("the agent") { try h.call(.init(op: .list)).panes?.first { $0.id == shell }?.agent != nil }
        return shell
    }

    // MARK: What tools print

    /// What each has really printed for a small shop with something wrong, and
    /// for one that can't be built.
    private static let printed: [(String, files: [String], sums: String, [String])] = [
        ("swift", ["Tests/ShopTests/BasketTests.swift", "Tests/ShopTests/OldTests.swift"], "2 passed, 3 failed, 2 skipped", [
            "OldTests › testThree  Tests/ShopTests/OldTests.swift:9 | XCTAssertEqual failed: (\"2\") is not equal to (\"6\") - three times two",
            "twoOfAKind  Tests/ShopTests/BasketTests.swift:9 | Expectation failed: b.total == 8 | b.total → 4",
            "What is written on the receipt (n → 2)  Tests/ShopTests/BasketTests.swift:11 | Expectation failed: n == 1 | n → 2"]),
        ("swift-broken", ["Sources/Shop/Basket.swift"], "", ["cannot convert value of type 'String' to specified type 'Int'  Sources/Shop/Basket.swift:7"]),
        ("jest", ["src/basket.js", "src/basket.test.js"], "2 passed, 2 failed, 2 skipped", [
            "Basket › two of a kind  src/basket.test.js:5 | Expected 8, received 4", "Basket › pays  src/basket.js:2 | TypeError: till is not a function"]),
        ("jest-broken", ["src/basket.js", "src/basket.test.js"], "1 passed", ["basket.test.js  src/basket.js:3 | Unexpected token"]),
        ("vitest", ["src/basket.js", "src/basket.test.js"], "2 passed, 2 failed, 2 skipped", [
            "Basket › two of a kind  src/basket.test.js:6 | expected 4 to be 8", "Basket › pays  src/basket.js:2 | TypeError: till is not a function"]),
        ("vitest-broken", ["src/basket.js", "src/basket.test.js"], "1 passed", [
            "src/basket.test.js  src/basket.js:3 | RolldownError: Parse failure: Parse failed with 1 error: | Unexpected token"]),
        ("pytest", ["basket.py", "tests/test_basket.py"], "2 passed, 4 failed, 1 skipped", [
            "test_till  tests/test_basket.py:17 | OSError: till is closed", "test_two  tests/test_basket.py:7 | both have to be paid | assert 4 == 8",
            "TestReceipt › test_lines[2]  tests/test_basket.py:11 | assert 2 == 1", "test_pay  basket.py:4 | RuntimeError: no till"]),
        ("pytest-broken", ["basket.py", "tests/test_basket.py"], "1 failed", ["tests/test_basket.py  basket.py:5 | SyntaxError: invalid syntax"]),
        ("go", ["basket/basket_test.go", "till/till_test.go", "other/basket_test.go"], "3 failed", [
            "TestTwo  basket/basket_test.go:12 | Total = 4, want 8 | both have to be paid", "TestReceipt › second_line  basket/basket_test.go:17 | is missing",
            "TestOpen  till/till_test.go:7 | assignment to entry in nil map"]),
        ("go-broken", ["basket/basket.go", "till/till_test.go"], "1 failed", [
            "cannot use \"x\" (untyped string constant) as int value in return statement  basket/basket.go:9", "TestOpen  till/till_test.go:7 | assignment to entry in nil map"]),
        ("cargo", ["src/lib.rs"], "1 passed, 2 failed, 1 skipped", ["tests › two  src/lib.rs:10 | left == right: both have to be paid | left 4, right 8", "tests › pays  src/lib.rs:13 | no till"]),
        ("cargo-broken", ["src/lib.rs"], "", ["mismatched types  src/lib.rs:18", "cannot find function `nope` in this scope  src/lib.rs:19"]),
    ]
    @Test(arguments: printed.map(\.0)) func whatAToolPrintsIsUnderstood(_ tool: String) throws {
        let (_, files, sums, wrong) = try #require(Self.printed.first { $0.0 == tool })
        let h = try harness(), root = h.real + "/shop"
        for f in files { try write(h, f, String(repeating: "a line\n", count: 30)) }
        let said = try String(contentsOfFile: Self.top + "/Tests/Samples/checks/\(tool).txt", encoding: .utf8).replacingOccurrences(of: "@ROOT@", with: root)
        try write(h, "said", said)
        #expect(try checks(h, "add", "cat said; exit 1").out == "1")
        #expect(try checks(h, "run").code == 1)
        let lines = try checks(h, "list").out.components(separatedBy: "\n")
        #expect(lines[1].hasPrefix("      fails, " + (sums.isEmpty ? "" : sums + ", ")) && lines[1].contains(/, \d+ s\b/), "\(lines[1])")
        var found: [String] = []
        for l in lines.dropFirst(2) { if l.hasPrefix("        ") { found[found.count - 1] += " | " + l.dropFirst(8) } else { found.append(String(l.dropFirst(6))) } }
        #expect(found == wrong)
    }
    /// What was expected is there once, and a table where it says more.
    @Test func theReasonIsBelowItsLine() throws {
        let h = try harness()
        try write(h, "src/basket.test.js", String(repeating: "a line\n", count: 30))
        let table = ["AssertionError: expected [ 1 ] to deeply equal [ 1, 2 ]", "", "- Expected", "+ Received", "", "  [", "    1,", "-   2,", "  ]"]
        for (tool, reason) in [("vitest", ["AssertionError: expected 4 to be 8"]), ("table", [table[0], "", "", "  [", "    1,", "-   2,", "  ]"])] {
            var said = try String(contentsOfFile: Self.top + "/Tests/Samples/checks/vitest.txt", encoding: .utf8)
            if tool == "table" { said = " FAIL  src/basket.test.js > Basket > two of a kind\n" + table.joined(separator: "\n") + "\n\n ❯ src/basket.test.js:6:28\n" }
            try write(h, "said", said)
            _ = try checks(h, "add", "cat said; exit 1")
            _ = try checks(h, "run")
            let id = try open(h)
            // Until what it printed is read, the first row is the command's own.
            func first() throws -> BlockView.Note? { try view(h, id, of: view(h, id).rows?.first?.id).parts?.first?.notes?.first }
            try h.wait("what fails") { try first() != nil }
            let note = try #require(try first())
            #expect(note.line == 6 && note.icon == "warning" && note.text.components(separatedBy: "\n").filter { !$0.isEmpty } == reason.filter { !$0.isEmpty }, "\(note.text)")
            _ = try ask(h, .init(.close, id: id))
        }
    }

    /// Colours, lines that are written over, and an end without one.
    @Test func whatIsMeantForATerminalIsReadToo() throws {
        let h = try harness()
        try write(h, "said", "\u{1b}]0;title\u{7}1/2\r2/2\r\u{1b}[31mstate:1:2: error: \u{1b}[1mit is wrong\u{1b}[0m")
        _ = try checks(h, "add", "cat said; exit 3"); _ = try checks(h, "run")
        #expect(try checks(h, "list").out.hasSuffix("      it is wrong  state:1"))
        #expect(try checks(h, "output", "1").out == "state:1:2: error: it is wrong")
        // It says what is wrong only when it fails.
        _ = try checks(h, "change", "1", "cat said")
        #expect(try checks(h, "run").code == 0 && !checks(h, "list").out.contains("it is wrong"))
    }

    // MARK: Commands

    @Test func theyRunAsInATerminal() throws {
        let h = try harness()
        try "echo noise; export SHOP=open; cd /\n".write(toFile: h.dir.path + "/.profile", atomically: true, encoding: .utf8)
        #expect(try checks(h, "list").out.hasPrefix("No command is set up here"))
        #expect(try checks(h, "run").code == 1)
        // A word with = isn't an argument, and what a shell reads in it stays.
        #expect(try checks(h, "add", #"echo "$SHOP $CI ${CX_BLOCK-none}"; a=1; [ -f state ] && exit $a"#).out == "1")
        #expect(try checks(h, "run").code == 1 && checks(h, "output", "1").out == "open true none")
        #expect(try checks(h, "add", "true").out == "2" && checks(h, "add", "true").out == "2")
        #expect(try checks(h, "run", "2").code == 0 && checks(h, "remove", "1").code == 0 && checks(h, "run").code == 0)
        #expect(try !checks(h, "list").out.contains("SHOP"))
        // One that is open hears at once of what is typed.
        let id = try open(h)
        #expect(try checks(h, "add", "false").out == "3" && checks(h, "run", "3").code == 1)
        #expect(try checks(h, "remove", "3").code == 0)
        _ = try ask(h, .init(.close, id: id))
        #expect(try checks(h, "undo").code == 0 && checks(h, "run").code == 1)
    }

    /// Whoever typed it is gone, and so is all that was begun for them.
    @Test func whatIsStoppedIsStoppedWhole() throws {
        let h = try harness(), mark = "7\(Int.random(in: 1000...9999)).5"
        func left() -> Int {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "ps -axo command 2>/dev/null | grep -c '^sleep \(mark)'"]
            p.standardOutput = pipe
            try? p.run()
            let n = Int(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            p.waitUntilExit()
            return n ?? -1
        }
        _ = try checks(h, "add", "sleep \(mark) & (trap '' TERM; sleep \(mark); true) & sleep \(mark)")
        let id = try open(h)
        try h.wait("all of it", timeout: 10) { left() == 3 }
        #expect(try phase(h, id) == "running" && view(h, id).rows?.first?.icon == "testing")
        try call(h, id, "stop")
        try h.wait("its end", timeout: 10) { left() == 0 }
        #expect(try phase(h, id) == "new")
        _ = try ask(h, .init(.close, id: id))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Harness.bin + "/cx"); p.arguments = ["checks", "run", "--cwd", h.real + "/shop"]
        p.environment = ["CX_SOCKET": h.socket, "HOME": h.dir.path, "PATH": "/usr/bin:/bin", "CONTERM_STATE_HOME": h.dir.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
        try h.wait("it again", timeout: 10) { left() == 3 }
        p.terminate(); p.waitUntilExit()
        try h.wait("its end again", timeout: 10) { left() == 0 }
    }

    /// A repository says how it is tested, and that is all it can do.
    @Test func whatIsFoundIsOnlySuggested() throws {
        let h = try harness([
            "Makefile": "test: all\n\ttouch ran\n", "web/package.json": #"{ "name": "x", "scripts": { "lint": "touch ../ran", "test": "vitest" } }"#, "web/yarn.lock": "",
            "old/package.json": #"{ "scripts": { "test": "echo \"Error: no test specified\" && exit 1" } }"#, "go.mod": "module x\n", "lib/go.mod": "module y\n",
            "a b/pyproject.toml": "[tool.pytest.ini_options]\n"])
        let shop = h.dir.path + "/shop"
        // Without git only the folder itself is looked at.
        let alone = try open(h)
        try h.wait("what is found") { try rows(h, alone) == ["Found Here|make test|", "Found Here|go test ./...|"] || rows(h, alone) == ["Found Here|go test ./...|", "Found Here|make test|"] }
        _ = try ask(h, .init(.close, id: alone))
        guard Self.hasGit else { return }
        try git(shop, "init", "-q", "-b", "main")
        let id = try open(h)
        try h.wait("what is found") { try view(h, id).rows?.count == 5 }
        #expect(try Set(view(h, id).rows?.map(\.title) ?? []) == ["make test", "go test ./...", "cd web && yarn test", "cd web && yarn lint", "cd 'a b' && pytest"])
        let pane = try agent(h)
        try says(h, pane, "working"); try says(h, pane, "ready")
        usleep(5_500_000)
        #expect(try phase(h, id) == "empty" && !FileManager.default.fileExists(atPath: shop + "/ran"))
        try call(h, id, "refuse", ["line": .text("cd web && yarn lint")])
        #expect(try view(h, id).rows?.count == 4 && view(h, id).rows?.first?.marking?.title == "Use")
        // Taken, it is run. Not every machine has make, so here is one.
        try write(h, "../bin/make", "#!/bin/sh\ntouch ran\n")
        #expect(chmod(h.dir.path + "/bin/make", 0o755) == 0)
        try "PATH=\"\(h.dir.path)/bin:$PATH\"\n".write(toFile: h.dir.path + "/.profile", atomically: true, encoding: .utf8)
        try call(h, id, "add", ["line": .text("make test"), "run": .flag(true)])
        try h.wait("it to run") { FileManager.default.fileExists(atPath: shop + "/ran") }
        #expect(try rows(h, id).first?.hasPrefix("Commands|make test|") == true)
    }

    // MARK: With an agent

    private static let test = "echo x >> ../ran; grep -q good state && exit; echo 'state:1:1: error: it is bad'; exit 1"
    private func ran(_ h: Harness) -> Int { ((try? String(contentsOfFile: h.dir.path + "/ran", encoding: .utf8)) ?? "").count / 2 }

    /// The file with all a command printed is outside of the agent's folder, and
    /// an agent that is sent there asks first whether it may read it.
    @Test(.enabled(if: hasGit)) func anAgentIsSentToTheFileOnlyForMore() throws {
        let h = try harness(git: true), pane = try agent(h)
        for line in ["false", "echo one; echo two; exit 3", "seq 1 30; exit 4"] { _ = try checks(h, "add", line) }
        let id = try open(h, beside: pane)
        try h.wait("what fails", timeout: 14) { try phase(h, id) == "failed" && view(h, id).detail?.hasPrefix("3 commands fail") == true }
        try call(h, id, "give")
        try h.waitText(pane, "(All that it printed: ")
        usleep(600_000)
        // What is typed is seen twice in the pane of this agent, which only repeats it.
        let all = try h.text(pane).replacingOccurrences(of: "\r", with: "").components(separatedBy: "This fails here: ").dropFirst()
        func about(_ line: String) throws -> String { try #require(all.first { $0.hasPrefix(line + "\n") }, "\(line) in \(all)") }
        let none = try about("false"), few = try about("echo one; echo two; exit 3"), many = try about("seq 1 30; exit 4")
        #expect(none.contains("It ended with status 1. It printed nothing.") && !none.contains("All that it printed"), "\(none)")
        #expect(few.contains("It ended with status 3. The last of what it printed:\none\ntwo") && !few.contains("All that it printed"), "\(few)")
        #expect(many.contains("\n29\n30") && !many.contains("\n10\n") && many.contains("(All that it printed: "), "\(many)")
    }

    @Test(.enabled(if: hasGit)) func theyRunWhenAnAgentIsDone() throws {
        let h = try harness(git: true), pane = try agent(h), shop = h.dir.path + "/shop", events = try BlockTests.Watch(h)
        _ = try checks(h, "add", Self.test)
        let id = try open(h, beside: pane)
        // Opened, it shows how things are.
        try h.wait("the first", timeout: 12) { try phase(h, id) == "passed" }
        #expect(try ran(h) == 1 && view(h, id).detail == "all pass · just now")
        // It breaks something, and says that it is done.
        try says(h, pane, "working")
        try write(h, "state", "bad\n")
        usleep(3_000_000)
        #expect(ran(h) == 1)
        try says(h, pane, "ready")
        try h.wait("what fails", timeout: 14) { try phase(h, id) == "failed" }
        #expect(try ran(h) == 2 && rows(h, id) == ["Failing|it is bad|", "Commands|\(Self.test)|"] && view(h, id).detail == "1 failure · just now")
        #expect(try view(h, id).actions?.first?.title == "Give It to Claude")
        // Its place is shown with why.
        let row = try #require(view(h, id).rows?.first), part = try #require(view(h, id, of: row.id).parts?.first)
        #expect(row.detail == "state:1" && part.kind == "changes" && part.text == "@@ -1,1 +1,1 @@\n bad\n" && part.notes?.first?.line == 1 && part.notes?.first?.text == "it is bad")
        try call(h, id, "give")
        try h.waitText(pane, "This fails here: echo x")
        try h.waitText(pane, "state, line 1")
        #expect(try view(h, id).actions?.first?.title == "Run Again")
        // It ends its turn without a change, and nothing has to run for that.
        try says(h, pane, "working"); try says(h, pane, "ready")
        let judged = try state(h, id)["judged"]
        try h.wait("a look at it", timeout: 14) { try state(h, id)["judged"] != judged }
        #expect(ran(h) == 2)
        // Something else, and it still fails.
        try says(h, pane, "working"); try write(h, "other", "x"); try says(h, pane, "ready")
        try h.wait("the third", timeout: 14) { try rows(h, id).first == "Still Failing|it is bad|" }
        try says(h, pane, "working"); try write(h, "state", "good again\n"); try says(h, pane, "ready")
        try h.wait("that it passes", timeout: 14) { try phase(h, id) == "passed" }
        // The same files in a commit are the same files.
        try says(h, pane, "working"); try git(shop, "add", "."); try git(shop, "commit", "-qm", "second"); try says(h, pane, "ready")
        let before = try state(h, id)["judged"]
        try h.wait("a look at that", timeout: 14) { try state(h, id)["judged"] != before }
        #expect(try ran(h) == 4 && state(h, id)["changed"]?.flag == false)
        // Off, it says only that this is no longer what was run.
        try call(h, id, "auto", ["on": .flag(false)])
        try says(h, pane, "working"); try write(h, "state", "bad\n"); try says(h, pane, "ready")
        try h.wait("that it has changed", timeout: 20) { try view(h, id).detail == "all pass · changed since" }
        #expect(ran(h) == 4)
        try call(h, id, "run")
        try h.wait("a run by hand", timeout: 8) { try phase(h, id) == "failed" }
        // What broke it is what changed since it passed.
        let review = try #require(call(h, id, "review")["pane"]?.text)
        try h.wait("the changes", timeout: 8) { try state(h, review)["files"]?.items.map { $0["path"]?.text } == ["state"] }
        _ = try ask(h, .init(.close, id: id))
        let told = try events.until("closed").filter { $0.name == "notice" }
        #expect(told.map { $0.data?["title"]?.text } == ["it is bad fails", "it is bad fails"] && told.allSatisfy { $0.data?["asks"]?.flag == true && $0.data?["pane"]?.text == id })
    }

    /// What it goes on to change isn't what is being looked at.
    @Test(.enabled(if: hasGit)) func anAgentThatGoesOnStopsThem() throws {
        let h = try harness(git: true), pane = try agent(h)
        _ = try checks(h, "add", "sleep 30")
        let id = try open(h, beside: pane)
        try h.wait("it to run", timeout: 12) { try phase(h, id) == "running" }
        try says(h, pane, "working")
        try h.wait("its end", timeout: 8) { try phase(h, id) == "new" }
        // By hand it is wanted all the same.
        try call(h, id, "run")
        usleep(3_000_000)
        #expect(try phase(h, id) == "running")
        // Typed anywhere it is the same run, and only one.
        let other = try open(h)
        try h.wait("the other to see it") { try phase(h, other) == "running" }
        try call(h, other, "stop")
        try h.wait("both to know") { try phase(h, id) == "new" && phase(h, other) == "new" }
    }

    /// The list goes on when what was done works.
    @Test(.enabled(if: hasGit)) func theListWaitsForThem() throws {
        let h = try harness(git: true), pane = try agent(h)
        _ = try checks(h, "add", Self.test)
        let id = try open(h, beside: pane), list = try open(h, "todo", beside: pane)
        try h.wait("the first", timeout: 12) { try phase(h, id) == "passed" }
        for s in ["Count twice", "Second"] { try call(h, list, "add", ["text": .text(s)]) }
        try call(h, list, "work")
        try h.waitText(pane, "cx todo done 1", timeout: 14)
        try says(h, pane, "working")
        try write(h, "state", "bad\n")
        try call(h, list, "tick", ["ids": .list([.text("1")])])
        try says(h, pane, "ready")
        try h.wait("why it waits", timeout: 16) { try view(h, list).detail == "Waits: the checks fail" }
        #expect(try !h.text(pane).contains("Second"))
        try says(h, pane, "working"); try write(h, "state", "good!\n"); try says(h, pane, "ready")
        try h.waitText(pane, "cx todo done 2", timeout: 20)
        #expect(ran(h) == 3)
    }

    /// After a restart it is all there, and what ran is over.
    @Test func itIsThereAfterARestart() throws {
        let h = try harness()
        _ = try checks(h, "add", Self.test); _ = try checks(h, "add", "[ -f ../ran ] && [ ! -f ../slow ] || sleep 30")
        try write(h, "state", "bad\n")
        let id = try open(h)
        try h.wait("what fails", timeout: 12) { try phase(h, id) == "failed" }
        let was = try rows(h, id)
        try write(h, "../slow", "")
        try call(h, id, "run", ["ids": .list([.text("2")])])
        try h.wait("it to run") { try phase(h, id) == "running" }
        try h.waitForDisk("blocks", id, has: "running")
        try h.restart(SIGKILL)
        try h.wait("what failed", timeout: 10) { try phase(h, id) == "failed" }
        #expect(try rows(h, id) == was)
        #expect(try view(h, id, of: view(h, id).rows?.first?.id).parts?.first?.kind == "changes")
    }

    /// Two folders have a command with the same number, and each its own failures.
    @Test func anotherFolderHasItsOwn() throws {
        let h = try harness(), there = h.real + "/kiosk"
        try FileManager.default.createDirectory(atPath: there, withIntermediateDirectories: true)
        _ = try checks(h, "add", "echo 'state:1:1: error: it is shut'; exit 1", at: "kiosk"); _ = try checks(h, "run", at: "kiosk")
        _ = try checks(h, "add", Self.test)
        try write(h, "state", "bad\n")
        let id = try open(h)
        try h.wait("what fails", timeout: 12) { try phase(h, id) == "failed" }
        #expect(try rows(h, id).first == "Failing|it is bad|")
        try call(h, id, "go", ["path": .text(there)])
        #expect(try rows(h, id).first == "Failing|it is shut|")
    }
}
