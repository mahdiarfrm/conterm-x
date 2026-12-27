import CxCore
import Testing
@testable import ContermX

struct SessionPanelTests {
    private func change(_ n: UInt64, undoes: UInt64? = nil, _ kind: LayoutChange.Kind = .place) -> LayoutChange {
        var c = LayoutChange(kind, "a", other: "b")
        c.revision = n
        c.undoes = undoes
        return c
    }

    @Test func whatAnAgentDidIsToldInWords() {
        #expect(SessionDetails.agentWords("claude attention") == "Claude needs you")
        #expect(SessionDetails.agentWords("codex working") == "Codex is working")
        #expect(SessionDetails.agentWords("claude ready") == "Claude is ready")
        #expect(SessionDetails.agentWords("something ready") == "Agent is ready")
        // One of a later server is shown as it is.
        #expect(SessionDetails.agentWords("claude thinking hard") == "claude thinking hard")
        #expect(SessionDetails.agentWords(nil) == "An agent")
    }

    @Test func anUndoOfAnUndoIsARedo() {
        let all = [change(1), change(2, undoes: 1, .remove), change(3, undoes: 2), change(4, undoes: 3, .remove)]
            .map { Cx.Moment(at: 0, number: $0.revision, change: $0) }
        #expect(all.map { SessionDetails.isRedo($0.change!, in: all) } == [false, false, true, false])
    }

    /// The list may start after what was undone, and one from another machine
    /// may say anything.
    @Test func whatIsMissingOrGoesRoundEnds() {
        #expect(!SessionDetails.isRedo(change(9, undoes: 8), in: []))
        let round = [change(5, undoes: 6), change(6, undoes: 5)].map { Cx.Moment(at: 0, change: $0) }
        #expect(!SessionDetails.isRedo(round[0].change!, in: round))
        #expect(!SessionDetails.isRedo(change(7, undoes: 7), in: round))
    }

    @Test func aMomentIsToldInWords() {
        let name = { (id: String) in id.uppercased() }
        #expect(change(1).words(name) == "opened A beside B")
        #expect(change(2, undoes: 1, .remove).words(name) == "undo: closed A")
        #expect(Cx.Moment(event: "command", pane: "a", text: "make\nmore", status: 2, seconds: 75).words(name)
            == "A  $ make  (status 2, 1m15s)")
        // A clock that was set while it ran.
        #expect(Cx.Moment(event: "command", seconds: -5).took == "0.0s")
        #expect(Cx.Moment(event: "command", seconds: .infinity).took != nil)
    }
}
