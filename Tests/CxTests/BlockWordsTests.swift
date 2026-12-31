import CxCore
import Foundation
import Testing

/// A type of block as a command: `cx files src`, `cx files select a.txt` and
/// `cx edit main.go:40`, which find the block that is meant by themselves.
@Suite struct BlockWordsTests {
    typealias Harness = ServerTests.Harness
    private static let ours = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/blocks").path

    private func harness(_ more: [String: String] = [:]) throws -> Harness {
        let h = try Harness(home: true)
        let dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.ours + "/files.lua", toPath: dir + "/files.lua")
        for (name, code) in more { try code.write(toFile: "\(dir)/\(name).lua", atomically: true, encoding: .utf8) }
        try FileManager.default.createDirectory(atPath: h.dir.path + "/work/sub", withIntermediateDirectories: true)
        for f in ["note.txt", "a=b.txt", "~odd", ".quiet", "sub/deep.txt"] { try "x".write(toFile: h.dir.path + "/work/" + f, atomically: true, encoding: .utf8) }
        return h
    }
    private func layout(_ h: Harness, _ session: String) throws -> [[String]] {
        try #require(h.call(.init(op: .session, id: session)).sessions?.first?.layout.flatMap(Arrangement.init)).tabs.map(\.panes)
    }

    @Test func theOneInTheTabIsUsed() throws {
        let h = try harness(), (pane, session) = try h.start(), work = h.real + "/work"
        func cx(_ words: String...) throws -> String { try h.cx(words, pane: pane).out }
        let id = try cx("files", "work")
        #expect(try layout(h, session) == [[pane, id]])
        #expect(try cx("files", "work/note.txt") == id && cx("files", "selected") == work + "/note.txt")
        // Without a word it is only gone to.
        #expect(try cx("files") == id && cx("files", "selected") == work + "/note.txt")
        #expect(try cx("files", "select", "work/sub", "work/~odd") == "sub" && cx("files", "selected") == work + "/sub\n" + work + "/~odd")
        #expect(try cx("files", "select", "work/a=b.txt") == "a=b.txt")
        #expect(try cx("files", "select", "work/none").contains("there is no " + work + "/none"))
        #expect(try cx("files", "select", "work/note.txt", "work/sub/deep.txt").contains("not all in one folder"))
        #expect(try cx("files", "select", "[]").isEmpty && cx("files", "selected").isEmpty)
        // A hidden one couldn't be seen selected.
        #expect(try cx("files", "work/.quiet") == id && h.cx(["files", "list"], pane: pane).out.contains(#""name":".quiet""#))
        // Out of a folder one is at it, as after going back.
        // The list is gone through from where it is.
        #expect(try cx("files", "work/sub") == id && cx("files", "go", "..") == h.real + "/work")
        #expect(try cx("files", "go", "nowhere").contains(h.real + "/work/nowhere: "))
        // What is changed is what the shell has by that name, and no other.
        #expect(try cx("files", "make", "new") == work + "/new" && cx("files", "trash", "new").contains(h.real + "/new: "))
        try "x".write(toFile: h.real + "/-dash", atomically: true, encoding: .utf8)
        #expect(try cx("files", "trash", "--", "-dash").isEmpty && !FileManager.default.fileExists(atPath: h.real + "/-dash"))
        #expect(try cx("files", "trash", #"{"paths":["work/new"]}"#).isEmpty && !FileManager.default.fileExists(atPath: work + "/new"))
        // Where a new one goes doesn't choose one.
        #expect(try cx("files", "trash", "work/note.txt", "-s", session).contains("-s is for opening one"))
        #expect(try cx("files", "close", "--new").contains("--new is for opening one"))
        // After the dashes it is a folder and no method.
        #expect(try cx("files", "--", "undo").contains(h.real + "/undo: ") && FileManager.default.fileExists(atPath: work + "/note.txt"))
        // Another tab has none, and gets its own.
        let other = try h.cx(["tab", "-s", session]).out, second = try h.cx(["files", "work"], pane: other).out
        #expect(second != id && UUID(uuidString: second) != nil)
        #expect(try layout(h, session) == [[pane, id], [other, second]])
        let new = try cx("files", "work", "--new")
        #expect(new != id && UUID(uuidString: new) != nil)
        #expect(try cx("files", "close").isEmpty && !layout(h, session)[0].contains(new) && layout(h, session)[0].contains(id))
    }

    @Test func aTypeStandsForTheNearest() throws {
        let h = try harness(), (one, session) = try h.start(), two = try h.cx(["tab", "-s", session]).out, third = try h.cx(["tab", "-s", session]).out
        #expect(try h.cx(["files", "selected"], pane: third).out.contains("cx files opens one"))
        let a = try h.cx(["files", "work"], pane: one).out
        // The only one there is, wherever that is.
        #expect(try h.cx(["files", "select", "work/note.txt"], pane: third).code == 0)
        #expect(try h.cx(["block", "call", "files", "selected", "--json"]).out.contains("note.txt"))
        let b = try h.cx(["files", "work/sub"], pane: two).out
        #expect(try h.cx(["files", "selected"], pane: one).out.hasSuffix("note.txt") && h.cx(["files", "selected"], pane: two).out.isEmpty)
        let no = try h.cx(["files", "selected"], pane: third)
        #expect(no.code == 3 && no.out.contains(a) && no.out.contains(b), "\(no)")
        // Typed outside of a pane it needs a place, unless one session is open.
        #expect(try h.cx(["files", "work"]).code == 64)
        #expect(try UUID(uuidString: h.cx(["files", "work", "-s", session]).out) != nil)
    }

    @Test func wordsBecomeValues() throws {
        let say = #"""
        return { api = 4, about = "Says what it was given.", takes = { { "path", "text", "P", path = true }, { "line", "integer", "L" } }, again = "open",
          state = { { "got", "text", "G" } },
          open = function(self, args) self:set { got = (args.path or "-") .. " " .. (args.line and math.tointeger(args.line) or "-") } end,
          methods = {
            open = { "O", takes = { { "path", "text", "P", path = true }, { "line", "integer", "L" } }, run = function(self, args) self:set { got = "again " .. (args.path or "-") .. " " .. (args.line and math.tointeger(args.line) or "-") } end },
            got = { "G", effect = "look", gives = { { "got", "text", "G" } }, run = function(self) return { got = self.state.got } end },
            say = { "S", takes = { { "n", "integer", "N" }, { "loud", "flag", "L" }, { "words", "text", "W", required = true } }, gives = { { "said", "text", "S" } },
              run = function(self, a) return { said = (a.n and math.tointeger(a.n) or "-") .. (a.loud and "!" or "") .. " " .. a.words } end } } }
        """#
        // One that has nothing to show is used in the same way.
        let h = try harness(["say": say]), pane = try h.start().pane
        func cx(_ words: String...) throws -> String { try h.cx(words, pane: pane).out }
        // A place in a file as compilers write it, and in one that is called so.
        let id = try cx("say", "main.go:40:2")
        #expect(try cx("say", "got") == "\(h.real)/main.go 40")
        try "x".write(toFile: h.dir.path + "/b:7", atomically: true, encoding: .utf8)
        #expect(try cx("say", "b:7") == id && cx("say", "got") == "again \(h.real)/b:7 -")
        #expect(try cx("say", "/etc/hosts", "3") == id && cx("say", "got") == "again /etc/hosts 3")
        #expect(try cx("say", "say", "2", "loud", "good", "day") == "2! good day")
        #expect(try cx("say", "say", "words=x=1", "loud=on") == "-! x=1" && cx("say", "say", "n=5", "a", "b=c") == "5 a b=c")
        #expect(try cx("say", "say", "loud", "n=5", "loud=no", "hi") == "5 hi")
        // A text that looks like an argument, where nothing else can be meant, and after the dashes.
        #expect(try cx("say", "say", "3", "port=8080") == "3 port=8080" && cx("say", "say", "3", "n=10") == "3 n=10")
        #expect(try cx("say", "say", "3", "--", "words=x", "loud", "--y") == "3 words=x loud --y")
        #expect(try cx("say", "say", "3", "- a") == "3 - a")
        #expect(try cx("say", "say", "x").contains("n must be a whole number") && cx("say", "say", "wrd=x").contains("say has no wrd; it has n, loud, words"))
        #expect(try cx("say", "say", #"{"words":"as json"}"#) == "- as json" && cx("say", "got", "x").contains("got takes no “x”"))
        #expect(try h.cx(["nosuch"], pane: pane).code == 64)
    }

    @Test func aContractSaysWhatItTakesAgain() throws {
        func problem(_ more: (inout BlockContract) -> Void) -> String? {
            var c = BlockContract(type: "x", about: "x")
            c.takes = [.init("path", .text, "P", path: true)]
            c.state = [.init("lost", .list, "L"), .init("n", .integer, "N")]
            c.methods = [.init("go", "G", .act, takes: [.init("path", .text, "P")]), .init("other", "O", .act, takes: [])]
            more(&c)
            return c.problem
        }
        #expect(problem { $0.again = "go"; $0.unsaved = .init(at: "lost", save: .init("other")) } == nil)
        #expect(problem { $0.again = "gone" }?.contains("which there is not") == true)
        #expect(problem { $0.again = "other" }?.contains("“path”") == true)
        #expect(problem { $0.unsaved = .init(at: "n", save: .init("other")) }?.contains("no list") == true)
        #expect(problem { $0.unsaved = .init(at: "lost", save: .init("none")) } != nil)
        let h = try harness(["old": #"return { api = 3, about = "x", again = "go", methods = { go = { "G", run = function() end } } }"#])
        #expect(try h.cx(["block", "inspect", "old"]).out.contains("write api = 4"))
    }

    @Test func aViewSaysWhereItIs() throws {
        let c = BlockContract(type: "x", about: "x", state: [.init("chosen", .list, "C"), .init("n", .integer, "N")], methods: [
            .init("go", "G", .act, takes: [.init("path", .text, "P")]), .init("pick", "P", .act, takes: [.init("ids", .list, "I")]), BlockView.method])
        func view(_ more: String, file: String = #""file":"/a","#) throws -> BlockView {
            try .init(JSONDecoder().decode(JSON.self, from: Data(#"{"title":"T","rows":[{"id":"a","title":"A",\#(file)"instead":{"method":"go"}}],\#(more)}"#.utf8)), of: c)
        }
        let v = try view(#""place":{"trail":[{"title":"~","call":{"method":"go","args":{"path":"/"}}}],"typed":"~","call":{"method":"go"},"into":"path"},"choose":{"call":{"method":"pick"},"into":"ids","at":"chosen"}"#)
        #expect(v.whereabouts == "~" && v.place?.trail.first?.title == "~" && v.choose?.at == "chosen" && v.rows?.first?.instead?.method == "go")
        #expect(throws: BlockFailure.self) { try view(#""place":{"trail":[{"title":"~","call":{"method":"none"}}]}"#) }
        #expect(throws: BlockFailure.self) { try view(#""place":{"trail":[],"typed":"~","call":{"method":"go"}}"#) }
        #expect(throws: BlockFailure.self) { try view(#""choose":{"call":{"method":"pick"},"into":"ids","at":"n"}"#) }
        #expect(throws: BlockFailure.self) { try view(#""choose":{"call":{"method":"go"},"into":"path","at":"chosen"}"#) }
        #expect(throws: BlockFailure.self) { try view(#""actions":[]"#, file: "") }
    }

    @Test(.enabled(if: TerminalBlockTests.nvim != nil)) func neovimIsEditedWith() throws {
        let code = try String(contentsOfFile: Self.ours + "/nvim.lua", encoding: .utf8), run = "start(self, \"nvim\")"
        try #require(code.contains(run))
        let h = try harness(["nvim": code.replacingOccurrences(of: run, with: "start(self, \"\(#require(TerminalBlockTests.nvim)) --clean\")")])
        let pane = try h.start().pane, file = h.dir.path + "/work/main.go"
        try "one\ntwo\nthree\n".write(toFile: file, atomically: true, encoding: .utf8)
        func cx(_ words: String...) throws -> (out: String, code: Int32) { try h.cx(words, pane: pane) }
        func files() throws -> [JSON] { try JSONDecoder().decode(JSON.self, from: Data(cx("nvim", "files", "--json").out.utf8))["files"]?.items ?? [] }
        let id = try cx("edit", "work/main.go:3", "work/note.txt").out
        #expect(UUID(uuidString: id) != nil)
        // The first of them is in front, at its line.
        #expect(try files().map { $0["file"]?.text?.hasSuffix("main.go") == true } == [true, false] && files().map { $0["shown"]?.flag } == [true, false])
        #expect(try cx("nvim", "command", "echo line('.')").out == "3" && cx("nvim", "lines", "2", "3").out == "two\nthree")
        if try cx("nvim", "command", "echo has('nvim-0.10')").out == "1" {
            #expect(try cx("nvim", "selected").out.contains("from: 3") && cx("nvim", "command", "normal! kVj").code == 0)
            #expect(try JSONDecoder().decode(JSON.self, from: Data(cx("nvim", "selected", "--json").out.utf8))["text"] == .text("two\nthree"))
            #expect(try cx("nvim", "command", "exe \"normal! \\<Esc>\"").code == 0)
        }
        // Somebody else writes to it, and it is there without a key.
        try "one\nTWO\nthree\n".write(toFile: file, atomically: true, encoding: .utf8)
        try h.wait("the new text") { try cx("nvim", "lines", "2", "2").out == "TWO" }
        #expect(try cx("nvim", "replace", "2", "2", "a \"b\" \\\\ 'c'\nd").code == 0)
        #expect(try cx("nvim", "lines").out == "one\na \"b\" \\\\ 'c'\nd\nthree")
        #expect(try cx("nvim", "replace", "9", "9", "x").out.contains("has the lines 1 to 4"))
        // In another file than the one in front, and a text that looks like an argument.
        #expect(try cx("nvim", "replace", "1", "1", "to=10", "file=work/note.txt").code == 0 && cx("nvim", "lines", "file=work/note.txt").out == "to=10")
        #expect(try cx("nvim", "lines", "1", "1").out == "one" && cx("nvim", "replace", "1", "1", "x", "file=work/none").out.contains("isn't open"))
        // A plugin's own text that is written like a file.
        #expect(try cx("nvim", "command", "new | setl buftype=acwrite | file plug://a/ | call setline(1, 'x')").code == 0)
        #expect(try cx("nvim", "quit").out.contains("plug://a/") && cx("nvim", "command", "bwipe!").code == 0)
        // What isn't saved is neither closed nor quit by the way, however soon.
        #expect(try cx("nvim", "close").out.contains("aren't saved: main.go, note.txt"))
        let quit = try cx("nvim", "quit")
        #expect(quit.code != 0 && quit.out.contains("aren't saved: main.go, note.txt"))
        #expect(try cx("nvim", "quit", "save").code == 0)
        try h.wait("its end") { try cx("nvim", "files").out.contains("cx nvim opens one") }
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "one\na \"b\" \\\\ 'c'\nd\nthree\n")
    }

    /// Without Neovim it says what to do, and goes on once there is one.
    @Test(.enabled(if: TerminalBlockTests.nvim != nil)) func aMissingNeovimIsExplained() throws {
        let code = try String(contentsOfFile: Self.ours + "/nvim.lua", encoding: .utf8), late = "/tmp/cxt-nvim-\(UUID().uuidString.prefix(8))"
        defer { unlink(late) }
        let h = try harness(["nvim": code.replacingOccurrences(of: "start(self, \"nvim\")", with: "start(self, \"\(late) --clean\")")]), pane = try h.start().pane
        let id = try h.cx(["edit", "work/note.txt"], pane: pane).out
        try h.waitText(id, "Then press Return.")
        #expect(try h.text(id).contains("Neovim is not installed here"))
        #expect(try h.cx(["nvim", "files"], pane: pane).out.contains("there is no nvim on this machine"))
        // Pressed too early, it says so again.
        try h.send(id, "\r")
        try h.wait("the advice again") { try h.text(id).contains("Then press Return.") && h.cx(["nvim", "files"], pane: pane).out.contains("there is no nvim") }
        // An app shows the terminal as long as there is nothing else.
        func streams() throws -> [String]? { try h.call(.init(op: .sessions)).sessions?.lazy.compactMap { $0.streams?[id] }.first }
        #expect(try streams() == [])
        #expect(symlink(try #require(TerminalBlockTests.nvim), late) == 0)
        try h.wait("Neovim") {
            if try h.text(id).contains("Then press Return.") { try h.send(id, "\r") }
            return try h.cx(["nvim", "files"], pane: pane).out.contains("note.txt")
        }
        #expect(try streams() == ["nvim"])
        let quit = try h.cx(["nvim", "quit"], pane: pane)
        #expect(quit.code == 0, "\(quit.out)")
    }

    /// As `EDITOR`: it comes back when the file has been closed.
    @Test(.enabled(if: TerminalBlockTests.nvim != nil)) func anEditorIsWaitedFor() throws {
        let code = try String(contentsOfFile: Self.ours + "/nvim.lua", encoding: .utf8)
        let h = try harness(["nvim": code.replacingOccurrences(of: "start(self, \"nvim\")", with: "start(self, \"\(#require(TerminalBlockTests.nvim)) --clean\")")])
        let pane = try h.start().pane
        final class Result: @unchecked Sendable { var code: Int32?; let lock = NSLock() }
        nonisolated(unsafe) let there = h
        // The line is said as programs say it to an editor.
        try "a\nb\nc\n".write(toFile: h.dir.path + "/work/message", atomically: true, encoding: .utf8)
        let r = Result(), q = DispatchQueue(label: "wait")
        q.async { let c = try? there.cx(["edit", "--wait", "--timeout", "30", "+2", "work/message"], pane: pane).code; r.lock.withLock { r.code = c ?? -1 } }
        try h.wait("Neovim") { try h.cx(["nvim", "files"], pane: pane).out.contains("message") }
        #expect(r.lock.withLock { r.code } == nil)
        #expect(try h.cx(["nvim", "command", "call setline('.', 'typed')"], pane: pane).code == 0 && h.cx(["nvim", "quit", "save=on"], pane: pane).code == 0)
        q.sync {}
        #expect(r.code == 0)
        #expect(try String(contentsOfFile: h.dir.path + "/work/message", encoding: .utf8) == "a\ntyped\nc\n")
    }
}
