import CxCore
import Foundation
import Testing
@testable import ContermX

/// What is asked about before it ends.
struct RunningTests {
    private func pane(_ running: Bool?, _ command: String? = nil, type: String? = nil, agent: Cx.Agent? = nil) -> Cx.PaneInfo {
        var p = Cx.PaneInfo(id: UUID().uuidString, pid: 1, size: .init(cols: 80, rows: 24), attached: true,
                            cwd: nil, title: nil, created: Date())
        p.running = running; p.command = command; p.type = type; p.agent = agent
        return p
    }

    @Test func shellsAtTheirPromptAskNothing() {
        #expect(Running(onThisMac: []) == nil)
        #expect(Running(onThisMac: [pane(false, "make"), pane(false)]) == nil)
        #expect(Running(onThisMac: [pane(true, type: "files")]) == nil)
    }

    @Test func theOnlyOneIsNamedWithoutItsArguments() {
        #expect(Running(onThisMac: [pane(true, "npm run dev"), pane(false)])?.sentence == "npm is still running.")
        #expect(Running(onThisMac: [pane(true, "TOKEN=secret deploy --now")])?.sentence == "deploy is still running.")
        #expect(Running(onThisMac: [pane(true)])?.sentence == "A program is still running.")
        #expect(Running(onThisMac: [pane(true, "vim"), pane(true, "make")])?.sentence == "2 programs are still running.")
    }

    @Test func whatIsNotSavedIsSaidToo() {
        var editor = pane(true, type: "nvim")
        #expect(Running(onThisMac: [editor]) == nil)
        editor.unsaved = 1
        #expect(Running(onThisMac: [editor])?.sentence == "A file has changes that aren’t saved.")
        editor.unsaved = 2
        #expect(Running(onThisMac: [editor, pane(true, "make")])?.sentence == "make is still running. 2 files have changes that aren’t saved.")
    }

    @Test func whatIsNotKnownCountsAsRunning() {
        #expect(Running(onThisMac: nil) != nil)
        #expect(Running(onThisMac: [pane(nil)]) != nil)
    }
}
