import CxCore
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

    /// In a session of another machine the folder names a tab as it does here. With
    /// an `ssh` from there it is the machine, for as long as that runs, whatever the
    /// shells at both ends report.
    @Test(arguments: [nil, "ts://mini"]) func aTabIsWhereItsServerSays(_ machine: String?) throws {
        let (state, tab, pane) = try tab()
        pane.note(machine: machine)
        #expect(pane.hear(.init(folder: "/w/shop"), on: machine))
        #expect(TabName(tab).main == "shop" && pane.awayHost == nil && pane.cwdIsRemote == (machine != nil))
        #expect(pane.hear(.init(folder: "/w/shop", away: "me@10.0.0.7"), on: machine))
        #expect(TabName(tab).main == "10.0.0.7" && pane.awayHost == "10.0.0.7" && !pane.cwdIsRemote && pane.wentOn == nil)
        #expect(pane.hear(.init(folder: "/w/shop", away: "me@10.0.0.7", farFolder: "/srv/db"), on: machine))
        #expect(TabName(tab).main == "10.0.0.7" && TabName(tab).detail.isEmpty && pane.cwd == "/srv/db" && pane.cwdIsRemote)
        #expect(pane.hear(.init(folder: "/w/shop", away: "me@10.0.0.7", beyond: "db"), on: machine))
        #expect(TabName(tab).main == "db" && pane.wentOn == "db")
        // A list that was asked for before that is late.
        #expect(!pane.hear(.init(folder: "/w"), on: machine, listed: Pulse.now - 5))
        #expect(pane.hear(.init(folder: "/w/shop"), on: machine))
        #expect(TabName(tab).main == "shop" && pane.awayHost == nil && pane.cwd == "/w/shop" && pane.remoteDial == machine.flatMap(SSHDial.init(machine:)))
        // Its terminal comes after the word of where it is.
        pane.note(machine: machine)
        #expect(TabName(tab).main == "shop" && pane.awayHost == nil && pane.cwd == "/w/shop")
        _ = state
    }

    /// Lists of sessions that aren't open here call them the same.
    @Test func aPaneInAListIsCalledAsItsTabIs() {
        var p = Cx.PaneInfo(id: "P", pid: 1, size: .init(cols: 80, rows: 24), attached: true, cwd: "/w/shop", title: "me@web1: ~", created: Date())
        #expect(Elsewhere.about(p) == "shop")
        p.site = .init(folder: "/w/shop", away: "me@10.0.0.7", farFolder: "~")
        #expect(Elsewhere.about(p) == "10.0.0.7")
        p.site?.away = nil
        #expect(Elsewhere.about(p) == "shop")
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

    @Test func aTabIsCalledByItsFolder() throws {
        let (state, tab, pane) = try tab()
        pane.cwd = "/w/conterm-x"
        #expect(TabName(tab).main == "conterm-x" && TabName(tab).detail.isEmpty)
        let new = state.addTab(), its = try #require(new.paneTree.activePane)
        #expect(its.cwd == "/w/conterm-x")
        #expect(TabName(new).main == "conterm-x")
        // What is done in it tells the two apart.
        its.did = "swift build"
        #expect(TabName(new).main == "conterm-x" && TabName(new).detail == "swift build")
        #expect(TabName(new).full.contains("swift build"))
        its.cwd = "/w/shop"
        #expect(TabName(new).main == "shop")
        // An agent's chat says more than either, for as long as it is open.
        its.agentTopic = "Add shipping"; its.agent = AgentStatus(phase: .working, tool: .claude)
        #expect(TabName(new).main == "Add shipping" && TabName(new).detail == "shop")
        its.agent = .idle
        #expect(TabName(new).main == "shop")
    }

    @Test func aFreshSplitLeavesTheTabItsName() throws {
        let (state, tab, pane) = try tab()
        pane.cwd = "/w/shop"; pane.did = "npm run dev"
        state.splitSelected(direction: .horizontal)
        #expect(tab.paneTree.activePane !== pane)
        // Where the new one is its server has yet to say.
        tab.paneTree.activePane?.cwd = nil
        #expect(TabName(tab).main == "shop" && TabName(tab).detail == "npm run dev")
        // In a shell on another machine nobody knows what is done.
        tab.paneTree.activePane?.remoteHost = "server"
        #expect(TabName(tab).main == "server")
    }

    @Test func aTabFollowsWhatIsDoneInIt() async throws {
        let (state, tab, pane) = try tab()
        pane.cwd = "/w/shop"
        var told = 0
        func hear(_ line: String, over: Bool = false, code: Int32 = 0, did: String? = nil) { pane.hear(command: line, exit: over ? code : nil, did: did) { told += 1 } }
        hear("ls"); hear("ls", over: true)
        #expect(told == 0 && pane.did == nil)
        hear("git status", did: "git status"); hear("git status", over: true, did: "git status")
        #expect(TabName(tab).detail == "git status" && told == 1)
        // It takes the name once it has gone on for a moment.
        hear("swift build", did: "git status")
        #expect(TabName(tab).detail == "git status")
        try await Task.sleep(for: .seconds(1.3))
        #expect(TabName(tab).detail == "swift build" && told == 2)
        hear("swift build", over: true, did: "swift build")
        hear("git diff", did: "swift build"); hear("git diff", over: true, did: "swift build")
        try await Task.sleep(for: .seconds(1.3))
        #expect(TabName(tab).detail == "swift build" && told == 2)
        // No command at all, and in a new pane the first thing that was typed.
        hear("hunter2", did: "swift build"); hear("hunter2", over: true, code: 127, did: "swift build")
        #expect(TabName(tab).detail == "swift build" && told == 2)
        pane.did = nil
        hear("hunter2", did: "hunter2"); hear("hunter2", over: true, code: 127)
        #expect(pane.did == nil)
        _ = state
    }

    /// While it goes on the globe and the machine say so; once it is over the tab is
    /// what it was before.
    @Test(arguments: [nil, "ssh 10.0.0.7"]) func anSSHThatHasEndedNamesNoTab(_ older: String?) throws {
        let (state, tab, pane) = try tab()
        pane.cwd = "/w/shop"
        func hear(_ line: String, over: Bool = false, did: String? = nil) { pane.hear(command: line, exit: over ? 0 : nil, did: did) {} }
        hear("ssh 10.0.0.7", did: "ssh 10.0.0.7")
        pane.remoteHost = "10.0.0.7"
        #expect(TabName(tab).main == "10.0.0.7" && pane.awayHost == "10.0.0.7")
        hear("ssh 10.0.0.7", over: true, did: older)
        #expect(pane.comesHome(Cx.Reply(ok: true)) && pane.did == nil && pane.awayHost == nil)
        #expect(!TabName(tab).main.contains("10.0.0.7") && !TabName(tab).full.contains("10.0.0.7") && TabName(tab).main == "shop")
        hear("swift build", over: true, did: "swift build")
        hear("ssh 10.0.0.7", did: "ssh 10.0.0.7"); hear("ssh 10.0.0.7", over: true, did: "swift build")
        #expect(TabName(tab).detail == "swift build")
        _ = state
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
