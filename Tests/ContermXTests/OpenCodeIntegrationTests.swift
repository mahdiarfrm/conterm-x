import Foundation
import JavaScriptCore
import Testing
@testable import ContermX

/// The plugin as opencode loads it, with what it takes from Node made up.
@Suite struct OpenCodeIntegrationTests {
    /// What it writes to the terminal, and which signals it listens to.
    private func load(_ env: [String: String], then event: String) throws -> (written: [String], heard: [String]) {
        let js = try #require(JSContext())
        js.setObject(env, forKeyedSubscript: "env" as NSString)
        js.evaluateScript("""
            const written = [], heard = [];
            const process = { env, on: (name) => heard.push(name), exit: () => {} };
            const writeFileSync = (file, text) => written.push(file + " " + text);
            """)
        let plugin = OpenCodeIntegration.plugin.split(separator: "\n").filter { !$0.hasPrefix("import ") }.joined(separator: "\n")
            .replacingOccurrences(of: "export const contermAgent", with: "const contermAgent")
        js.evaluateScript(plugin)
        js.evaluateScript("contermAgent().then((p) => p.event && p.event({ event: \(event) }))")
        #expect(js.exception == nil, "\(js.exception?.toString() ?? "")")
        return (js.evaluateScript("written").toArray() as? [String] ?? [], js.evaluateScript("heard").toArray() as? [String] ?? [])
    }

    private let question = #"{ type: "message.updated", properties: { info: { role: "assistant", time: {} } } }"#

    @Test(arguments: ["CX_PANE", "CONTERM_PANE_ID"]) func itReportsInAPane(_ variable: String) throws {
        let (written, heard) = try load([variable: "p1"], then: question)
        #expect(written == ["start", "prompt"].map { "/dev/tty \u{1b}]9;conterm-agent:opencode:\($0)\u{07}" })
        #expect(heard == ["exit", "SIGINT", "SIGTERM"])
    }

    /// opencode loads it in other terminals too.
    @Test(arguments: [[:], ["CX_PANE": ""]]) func itDoesNothingOutsideAPane(_ env: [String: String]) throws {
        let (written, heard) = try load(env, then: question)
        #expect(written.isEmpty && heard.isEmpty)
    }
}
