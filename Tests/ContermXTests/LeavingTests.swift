import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// Panes that are closed by the user, with something in them that may not be
/// saved. An editor on a machine that is cut off stands for one that says nothing.
@MainActor @Suite struct LeavingTests {
    private func shown() throws -> (AppState, Tab, shell: UUID, editor: Pane) {
        _ = NSApplication.shared
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        let tab = try #require(state.tabs.first), shell = tab.paneTree.activePaneID, id = UUID()
        state.adopt(.init(pane: id.uuidString, beside: shell.uuidString, type: "nvim", host: "box"))
        let pane = try #require(state.pane(id: id))
        pane.drawn = Date()
        pane.link = .lost
        return (state, tab, shell, pane)
    }
    private func question(_ state: AppState) async throws -> DropAlert {
        for _ in 0..<500 where state.dropAlert == nil { try await Task.sleep(for: .milliseconds(10)) }
        return try #require(state.dropAlert)
    }

    @Test func oneThatSaysNothingIsAskedAbout() async throws {
        let (state, tab, shell, editor) = try shown()
        state.leave(tab: tab, paneID: editor.id)
        // Pressed twice, it is still about the same one.
        state.leave(tab: tab, paneID: editor.id)
        let asked = try await question(state)
        #expect(asked.title == "Neovim doesn’t answer" && !asked.returnAnswers)
        #expect(tab.paneTree.root.leaves().count == 2)
        state.answerDropAlert()
        #expect(tab.paneTree.root.leaves().count == 2 && state.leaving.isEmpty)
        state.leave(tab: tab, paneID: editor.id)
        _ = try await question(state)
        state.answerDropAlert(0)
        #expect(tab.paneTree.root.leaves().map(\.id) == [shell] && state.tabs.contains { $0 === tab })
    }

    @Test func oneThatEndedMeanwhileTakesNothingWithIt() async throws {
        let (state, tab, shell, editor) = try shown()
        state.leave(tab: tab, paneID: editor.id)
        _ = try await question(state)
        state.closePane(tab: tab, paneID: editor.id, exited: true)
        state.answerDropAlert(0)
        #expect(tab.paneTree.root.leaves().map(\.id) == [shell] && state.tabs.contains { $0 === tab })
    }

    @Test func aTerminalIsClosedAtOnce() throws {
        let (state, tab, shell, editor) = try shown()
        state.leave(tab: tab, paneID: shell)
        #expect(tab.paneTree.root.leaves().map(\.id) == [editor.id] && state.dropAlert == nil)
    }

    /// The last pane of a window of its own leaves the tab to its home; closing
    /// the tab there ends it.
    @Test func aTabInAWindowOfItsOwnIsAskedAboutToo() async throws {
        let (home, tab, _, _) = try shown()
        home.addTab()
        let free = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false, showing: (tab, home))
        home.leaveBehind(tab)
        free.leave(tab: tab)
        #expect(try await question(free).title == "Neovim doesn’t answer")
        #expect(home.tabs.contains { $0 === tab })
    }

    @Test func theKeyGoesBackToWhatIsThere() throws {
        let (state, tab, shell, editor) = try shown(), files = UUID()
        state.adopt(.init(pane: files.uuidString, beside: shell.uuidString, type: "files"))
        tab.paneTree.focus(editor)
        tab.paneTree.focus(try #require(state.pane(id: files)))
        state.closePane(tab: tab, paneID: editor.id)
        state.toggleBlock("files")
        #expect(tab.paneTree.activePaneID == shell)
    }
}
