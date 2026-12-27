#if os(macOS)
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

    @Test func itNamesEveryFunctionOfLua() throws {
        let guide = try text("guide/lua.md"), code = try text("Sources/cx/LuaPrelude.swift")
        let names = code.matches(of: /function (cx\.\w+)\(/).map { String($0.1) }
        #expect(names.count > 20)
        for n in Set(names) where n != "cx.block" { #expect(guide.contains("`\(n)("), "\(n) is not in guide/lua.md") }
    }
}
#endif
