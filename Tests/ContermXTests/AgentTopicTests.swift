import Foundation
import Testing
@testable import ContermX

struct AgentTopicTests {
    @Test func aTitleNamesTheChat() {
        #expect(AgentTopic.inTitle("✳ Fix the login") == .some("Fix the login"))
        #expect(AgentTopic.inTitle("⠂ Fix the login") == .some("Fix the login"))
        #expect(AgentTopic.inTitle("✳ Claude Code") == .some(nil))
        // A shell's title is none of its business.
        #expect(AgentTopic.inTitle("~/code/api") == nil)
        #expect(AgentTopic.inTitle("vim main.go") == nil)
        #expect(AgentTopic.inTitle("") == nil)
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
