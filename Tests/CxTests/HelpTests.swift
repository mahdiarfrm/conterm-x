import Foundation
import Testing
@testable import CxCore

/// `cx help` and `--help`.
@Suite struct HelpTests {
    private typealias Harness = ServerTests.Harness
    private static let head = "usage: cx [-S host] <command>\n\n"

    @Test func aCommandIsExplainedByItself() throws {
        let h = try Harness()
        let one = try h.cx(["help", "end"])
        #expect(one.out == Self.head + "  end <session>                   end a session and its shells")
        #expect(one.code == 0)
        for args in [["end", "--help"], ["end", "-h"], ["end", "some session", "--help"]] { #expect(try h.cx(args).out == one.out, "\(args)") }
        // With what is said below for the commands around it, and those that go on another machine.
        #expect(try h.cx(["tab", "--help"]).out.hasSuffix("    each also takes --cwd DIR and -e NAME=VALUE"))
        #expect(try h.cx(["help", "forward"]).out.contains("  -S HOST forward PORT --share"))
        #expect(try h.cx(["help", "redo"]) == h.cx(["help", "undo"]))
        #expect(try h.cx(["help"]).out.contains("\nMachines\n") && h.cx(["--help"]) == h.cx(["help"]))
    }

    @Test func aSecondWordNamesOnePart() throws {
        let h = try Harness(), all = try h.cx(["help", "block"]).out, open = try h.cx(["block", "open", "--help"]).out
        #expect(all.contains("  block list ") && open.contains("  block open ") && !open.contains("  block list "))
        #expect(try h.cx(["plugin", "install", "--help"]).out.contains("  plugin install "))
        // One that isn't a part of its own is no reason to say nothing.
        #expect(try h.cx(["help", "server", "logs"]) == h.cx(["help", "server"]))
    }

    @Test func aTypeOfBlockHasHelpToo() throws {
        let h = try Harness(home: true)
        #expect(try h.cx(["block", "new", "shelf"]).code == 0)
        let said = try h.cx(["shelf", "--help"])
        #expect(said.code == 0 && said.out.contains("  <type> <method> [value]...") && said.out.hasSuffix("cx block inspect shelf lists what it can do."), "\(said.out)")
    }

    /// Nothing is started, opened or typed for the question.
    @Test func askingDoesNothingElse() throws {
        let h = try Harness(), p = try h.start().pane
        #expect(try h.cx(["kill", p, "--help"]).code == 0 && h.cx(["new", "--help"]).code == 0)
        #expect(try h.call(.init(op: .list)).panes?.map(\.id) == [p])
        let none = h.dir.path + "/none", said = try h.cx(["help", "bogus"], env: ["CX_SOCKET": none + "/s"])
        #expect(said.code == 64 && said.out == "cx: unknown command bogus; cx help lists them")
        #expect(!FileManager.default.fileExists(atPath: none))
    }

    @Test func whatFollowsAScriptIsTheScripts() throws {
        let h = try Harness()
        try "print(arg[1])".write(toFile: h.dir.path + "/a.lua", atomically: true, encoding: .utf8)
        #expect(try h.cx(["do", h.dir.path + "/a.lua", "--help"]).out == "--help")
        #expect(try h.cx(["do", "--help"]).out.contains("  do -e <code>"))
        // And after `--` it is the command's.
        let p = try h.start("cat").pane
        #expect(try h.cx(["send", p, "--enter", "--", "--help"]).out.hasPrefix(Self.head) == false)
    }
}
