import CxCore
import Foundation
import Testing
@testable import ContermX

struct AgentTopicTests {
    @Test func aTitleNamesTheChat() {
        #expect(AgentTitle.chat(in: "✳ Fix the login") == .some("Fix the login"))
        #expect(AgentTitle.chat(in: "⠂ Fix the login") == .some("Fix the login"))
        #expect(AgentTitle.chat(in: "✳ Claude Code") == .some(nil))
        // A shell's title is none of its business.
        #expect(AgentTitle.chat(in: "~/code/api") == nil)
        #expect(AgentTitle.chat(in: "vim main.go") == nil)
        #expect(AgentTitle.chat(in: "") == nil)
    }

    @Test func claudeNamesItsChatWithoutAMarkToo() {
        func topic(_ title: String, _ command: String? = nil) -> String?? { AgentTopic.inTitle(title, of: .claude, startedWith: command) }
        #expect(topic("Slow queries in the shop") == .some("Slow queries in the shop"))
        #expect(topic("⠂ Fix the login") == .some("Fix the login"))
        #expect(topic("Claude Code") == .some(nil))
        // What the shell had called the pane before.
        for t in ["~/code/api", "/srv", "me@mac:~/code/api", "claude --resume 42", "cd '/Users/me/api' && claude", "…/code/api/src"] { #expect(topic(t) == nil, "\(t)") }
        #expect(topic("cl", "cl") == nil)
        #expect(AgentTopic.inTitle("api", of: .codex) == nil)
    }

    private func topic(_ lines: String...) -> String? {
        AgentTopic.topic(in: [Data(lines.joined(separator: "\n").utf8)])
    }

    @Test func aTranscriptIsCalledWhatItSaysBest() {
        let meta = #"{"type":"user","isMeta":true,"message":{"content":"Caveat"}}"#
        let command = #"{"type":"user","message":{"content":"<command-name>/clear</command-name>"}}"#
        let ask = #"{"type":"user","message":{"content":[{"type":"text","text":"why is it slow\nmore"}]}}"#
        #expect(topic(meta, command, ask) == "why is it slow")
        let made = #"{"type":"ai-title","aiTitle":"Slow queries"}"#
        #expect(topic(ask, made) == "Slow queries")
        #expect(topic(ask, #"{"type":"custom-title","customTitle":"DB"}"#, made) == "DB")
        #expect(topic(#"{"type":"event_msg","payload":{"type":"user_message","message":"add tests"}}"#) == "add tests")
        #expect(topic("not json", #"{"type":"user","message":{"content":[{"type":"tool_result"}]}}"#) == nil)
    }
}
