import CxCore
import AppKit
import Testing
@testable import ContermX

/// What tabs, sessions and machines go by.
struct PlacesTests {
    private func pane(_ title: String? = nil, cwd: String? = nil, agent: Cx.Agent.Phase? = nil, command: String? = nil) -> Cx.PaneInfo {
        var p = Cx.PaneInfo(id: UUID().uuidString, pid: 1, size: .init(cols: 80, rows: 24), attached: false,
                            cwd: cwd, title: title, created: Date())
        p.agent = agent.map { Cx.Agent(tool: "claude", phase: $0) }
        p.command = command
        p.running = command != nil || agent != nil
        return p
    }

    @Test func aShellIsNamedForWhatItDoes() {
        #expect(Elsewhere.about(pane("✳ Fix the login", cwd: "/w/site", agent: .ready)) == "Fix the login")
        #expect(Elsewhere.about(pane("Fix the login", cwd: "/w/site", agent: .ready)) == "Fix the login")
        #expect(Elsewhere.about(pane("✳ Claude Code", cwd: "/w/site", agent: .ready)) == "site")
        #expect(Elsewhere.about(pane("me@box:/w/site", cwd: "/w/site")) == "site")
        #expect(Elsewhere.about(pane(cwd: "/w/site", command: "npm run dev")) == "site")
        #expect(Elsewhere.about(pane(command: "KEY=secret /usr/bin/npm run dev")) == "npm run dev")
        #expect(Elsewhere.about(pane(cwd: "/Users/me")) == "~")
        #expect(Elsewhere.about(pane(cwd: "/home/me")) == "~")
        #expect(Elsewhere.about(pane(cwd: "/")) == "/")
    }

    @Test func aSessionIsNamedForItsForemostShell() {
        let all = [pane(cwd: "/w/site"), pane("✳ Later", agent: .ready), pane("✳ Now", agent: .attention)]
        var s = Cx.SessionInfo(id: "1", label: nil, title: "Terminal 3", cwd: nil, tabs: 3, panes: all.map(\.id), open: false)
        #expect(Elsewhere.title(of: s, all) == "Now and 2 more")
        #expect(Elsewhere.title(of: s, []) == "Terminal 3")
        s.tabs = 1
        #expect(Elsewhere.title(of: s, [all[0]]) == "site")
    }

    @MainActor @Test func aTabSaysItsMachineOnlyWhenThatIsAnotherThanTheWindows() {
        let p = Pane()
        #expect(p.awayHost == nil)
        p.remoteHost = "server"
        #expect(p.awayHost == "server")
        p.windowHost = "mini"
        p.remoteHost = "mini"
        #expect(p.awayHost == nil)
        p.remoteHost = "server"
        #expect(p.awayHost == "server")
    }

    @Test func aMachineIsKnownByItsModel() {
        #expect(MachineKind(mac: "Mac mini (2024)") == .mini)
        #expect(MachineKind(mac: "MacBook Air (13-inch, M3, 2024)") == .laptop)
        #expect(MachineKind(mac: "Mac Studio (2025)") == .studio)
        #expect(MachineKind(mac: "iMac (24-inch, 2023)") == .desktop)
        #expect(MachineKind(vendor: "Hetzner", product: "vServer", chassis: 1) == .cloud)
        #expect(MachineKind(vendor: "QEMU", product: "Standard PC", chassis: 1) == .cloud)
        #expect(MachineKind(vendor: "LENOVO", product: "20XW", chassis: 10) == .laptop)
        #expect(MachineKind(vendor: "Supermicro", product: "X11", chassis: 17) == .server)
        #expect(MachineKind(vendor: "", product: "", chassis: nil) == .server)
        #expect(MachineKind(name: "sibling-mac-mini") == .mini)
        #expect(MachineKind(name: "web-1") == nil)
    }

    @Test func aKindFromALaterVersionIsStillAMachine() throws {
        #expect(try JSONDecoder().decode([MachineKind].self, from: Data(#"["mini","watch"]"#.utf8)) == [.mini, .other])
    }

    @Test func onlyYourOwnMachinesConnectByThemselves() {
        func m(_ name: String, _ state: TailnetModel.Machine.State, own: Bool = true) -> TailnetModel.Machine {
            .init(name: name, os: "linux", state: state, isOwn: own)
        }
        let all = [m("mini", .ready), m("sams", .ready, own: false), m("closed", .closed), m("asleep", .offline),
                   m("gone", .offline), m("sent-away", .ready)]
        let found = AutoConnect.wanted(all, now: ["ts://asleep", "ts://sams", "ts://removed"], hidden: ["ts://sent-away"])
        #expect(found == ["ts://mini", "ts://asleep"])
    }

    @Test func eachWaitingAgentCountsOnce() {
        let hidden = pane(agent: .attention), both = pane(agent: .attention), closed = pane(agent: .attention)
        let all = [hidden, hidden, both, closed, pane(agent: .working), pane()]
        #expect(WaitingAgents.count(shown: [(both.id, true), ("x", false)], others: all, closed: [closed.id]) == 2)
        // The window has heard that it goes on; the list hasn't yet.
        #expect(WaitingAgents.count(shown: [(both.id, false)], others: all, closed: [closed.id]) == 1)
    }

    @MainActor @Test func everyKindHasASymbolThatExists() {
        for k in MachineKind.allCases { #expect(NSImage(systemSymbolName: k.symbol, accessibilityDescription: nil) != nil, "\(k)") }
    }
}
