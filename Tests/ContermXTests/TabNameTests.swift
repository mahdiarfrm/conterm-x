import AppKit
import Testing
@testable import ContermX

@MainActor struct TabNameTests {
    init() { _ = NSApplication.shared }

    private func tab() throws -> (state: AppState, tab: Tab, pane: Pane) {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        if state.tabs.isEmpty { state.addTab() }
        let tab = try #require(state.selectedTab)
        return (state, tab, try #require(tab.paneTree.activePane))
    }

    @Test func aTabOnAnotherMachineIsNamedByItsFolder() throws {
        let (state, tab, pane) = try tab()
        withExtendedLifetime(state) {
            pane.cwd = "/srv/shop"; pane.remoteHost = "server"; pane.cwdIsRemote = true
            #expect(TabName(tab).main == "shop")
            #expect(TabName(tab).full.contains("server"))
            // Where it is over there isn't known.
            pane.cwdIsRemote = false
            #expect(TabName(tab).main == "server")
        }
    }

    @Test func theWorkNamesTheTabWhereverTheKeyboardIs() throws {
        let (state, tab, pane) = try tab()
        state.splitSelected(direction: .horizontal)
        let other = try #require(tab.paneTree.activePane)
        #expect(other !== pane)
        pane.agentTopic = "Add shipping"
        pane.agent = AgentStatus(phase: .attention, tool: .claude)
        #expect(TabName(tab).main == "Add shipping")
        // An agent that asks goes before one at work.
        other.agentTopic = "Write the notes"
        other.agent = AgentStatus(phase: .working, tool: .claude)
        #expect(TabName(tab).main == "Add shipping")
        pane.agent = .idle
        #expect(TabName(tab).main == "Write the notes")
    }

    @Test func aProgramWithoutAFolderNamesTheTab() throws {
        let (state, tab, pane) = try tab()
        withExtendedLifetime(state) {
            pane.cwd = nil
            #expect(TabName(tab).main == tab.title)
            pane.programTitle = "main.go"
            #expect(TabName(tab).main == "main.go")
            pane.cwd = "/srv/shop"
            #expect(TabName(tab).main == "shop")
        }
    }

    @Test func aBlockIsNamedByWhatItShows() throws {
        let (state, tab, _) = try tab()
        withExtendedLifetime(state) {
            let pane = Pane(type: "nvim"), tree = PaneTree()
            pane.cwd = nil
            tree.root = PaneNode(kind: .leaf(pane)); tree.activePaneID = pane.id
            tab.paneTree = tree
            #expect(TabName(tab).main == "Neovim")
            pane.programTitle = "main.go"
            #expect(TabName(tab).main == "main.go")
            tab.title = "Work"; tab.customTitle = true
            #expect(TabName(tab).main == "Work")
        }
    }
}
