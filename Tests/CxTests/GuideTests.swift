#if os(macOS)
import CxCore
import Foundation
import Testing

/// The guide on the website, made from `guide` and `PLUGINS.md`.
@Suite struct GuideTests {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private func text(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    @Test func itsPagesAreCurrent() throws {
        let p = Process(), said = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-B", root.appendingPathComponent("scripts/build-guide.py").path, "--check"]
        p.standardError = said
        try p.run()
        let why = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0, "\(why)")
    }

    @Test func itNamesEveryCommand() throws {
        let page = try text("guide/commands.md"), code = try text("Sources/cx/main.swift")
        let usage = try #require(code.components(separatedBy: "let usage = \"\"\"\n").last?.components(separatedBy: "\n\"\"\"").first)
        // Two spaces, then the command, after the machine for those that need one.
        let names = Set(usage.matches(of: /(?m)^  (?:-S HOST )?([a-z]+)\b/).map { String($0.1) })
        #expect(names.count >= 40)
        let heads = page.split(separator: "\n").filter { $0.hasPrefix("##") }.joined(separator: " ")
        for n in names { #expect(heads.contains(try Regex("\\b\(n)\\b")), "\(n) is not in guide/commands.md") }
    }

    @Test func itNamesEveryAction() throws {
        let page = try text("guide/actions.md")
        for n in CxActions.builtin { #expect(page.contains("`\(n)`"), "\(n) is not in guide/actions.md") }
    }

    @Test func itNamesEveryToolAndRequest() throws {
        let tools = try text("Sources/cx/MCP.swift").matches(of: /Tool\(name: "(\w+)"/).map { String($0.1) }, mcp = try text("guide/mcp.md")
        for n in tools { #expect(mcp.contains("`\(n)`"), "\(n) is not in guide/mcp.md") }
        let ops = try #require(text("Sources/CxCore/Protocol.swift").firstMatch(of: /enum Op: [^{]*\{ case ([^}]*)\}/)).1
        let names = ops.replacing(/\/\/.*/, with: "").split { !$0.isLetter }, api = try text("guide/api.md")
        #expect(tools.count > 10 && names.count > 30)
        for n in names { #expect(api.contains("`\(n)`"), "\(n) is not in guide/api.md") }
    }

    /// Outside the guide, where nothing else holds the words to the code.
    @Test func theReadmeAndTheSiteAreTrue() throws {
        let readme = try text("README.md"), page = try text("docs/index.html"), script = try text("docs/site.js")
        #expect(try text("Sources/cx/main.swift").contains(") has no --json"))
        #expect(!readme.contains("every command takes `--json`"))
        // The notes of a release send Linux users to the README for this.
        #expect(readme.contains("(guide/linux.md#the-package)"))
        #expect(try text("guide/linux.md").contains("\n### The package\n"))
        // Signing in is for one machine, and lets nobody reach it.
        #expect(try text("guide/tailscale.md").contains("in once on each machine"))
        #expect(!page.contains("Sign in once"))
        for text in [readme, page, script] {
            for agent in ["Claude Code", "Codex", "opencode", "Gemini CLI"] { #expect(text.contains(agent), "\(agent)") }
        }
    }

    @Test func itNamesEveryFunctionOfLua() throws {
        let guide = try text("guide/lua-reference.md"), code = try text("Sources/cx/LuaPrelude.swift")
        let names = code.matches(of: /function (cx\.\w+)\(/).map { String($0.1) }
        #expect(names.count > 20)
        for n in Set(names) where n != "cx.block" { #expect(guide.contains("`\(n)("), "\(n) is not in guide/lua-reference.md") }
    }
}
#endif
