import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// What a pane does for its window while it is drawn as an editor.
@MainActor @Suite struct EditorPaneTests {
    private func shown() throws -> (AppState, Pane, EditorHost) {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false), id = UUID()
        state.adopt(.init(pane: UUID().uuidString))
        state.adopt(.init(pane: id.uuidString, streams: [EditorLink.stream]))
        let pane = try #require(state.pane(id: id))
        return (state, pane, makePaneEditor(pane: pane, state: state))
    }
    private final class Wire: EditorWire {
        var isStopped = false, typings = 0
        func send(_ d: Data) {}
        func typed() { typings += 1 }
        func resize(_ s: Cx.Size) {}
        func stop() { isStopped = true }
    }

    /// One in Neovim's own terminal reports like any other.
    @Test func anAgentInsideIsHeardOf() throws {
        let (state, pane, _) = try shown(), store = NotificationStore(system: false)
        state.notificationStore = store
        let tab = try #require(state.tabs.last), before = store.items.count
        state.agent(in: pane, .claude, .working)
        state.agent(in: pane, .claude, .attention)
        #expect(pane.agent.phase == .attention && tab.agentPhase == .attention)
        #expect(store.items.count == before + 1)
        state.agent(in: pane, .claude, .idle)
        #expect(pane.agent.phase == .idle)
    }

    /// Without a Neovim its pane is a terminal, and an editor once there is one.
    @Test func itIsDrawnAsWhatIsThere() throws {
        let (state, pane, _) = try shown()
        // The connection was refused before the list said why.
        pane.staysTerminal = true
        state.set(streams: [], of: pane)
        #expect(!pane.isEditor(state.prefs))
        state.set(streams: [EditorLink.stream], of: pane)
        #expect(pane.isEditor(state.prefs))
        // Asked for, the terminal stays.
        pane.staysTerminal = true
        state.set(streams: [EditorLink.stream], of: pane)
        #expect(!pane.isEditor(state.prefs))
    }

    /// Neovim would go on drawing for a viewer that nobody sees.
    @Test func aClosedTabLetsGoOfIt() throws {
        let (state, pane, host) = try shown(), wire = Wire()
        host.model.link?.stop()
        host.model.link = wire
        state.movePane(pane.id, beside: try #require(state.tabs.first?.paneTree.activePaneID))
        #expect(wire.isStopped && state.pane(id: pane.id) !== pane)
    }

    @Test func onlyKeysAreTyping() throws {
        let (_, _, host) = try shown(), wire = Wire()
        host.model.link = wire
        host.model.lua("return 1")
        #expect(wire.typings == 0)
        host.model.input("i")
        #expect(wire.typings == 1)
        host.close()
    }
}
