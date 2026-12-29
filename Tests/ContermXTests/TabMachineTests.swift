import CxCore
import Testing
@testable import ContermX

/// The symbol of the machine a tab's shell is on.
@Suite("Machines of tabs", .serialized)
@MainActor struct TabMachineTests {
    private let icons = MachineIcons.shared

    @Test func aMachineIsKnownByAnyOfItsNames() {
        for name in ["ts://mini", "me@mini.local", "Mini", "mini.tail1234.ts.net", "mini"] { #expect(MachineIcons.plain(name) == "mini", "\(name)") }
        #expect(MachineIcons.plain("root@203.0.113.7") == "203.0.113.7")
        #expect(MachineIcons.plain("fe80::1") == "fe80::1")
    }

    @Test func oneThatNothingIsKnownOfIsAServer() {
        #expect(icons.kind(reached: ["203.0.113.7"]) == .server)
        #expect(icons.kind(reached: ["build-7.example.com"]) == .server)
        #expect(icons.kind(reached: ["annas-macbook-air"]) == .laptop)
    }

    @Test func whatWasChosenForAMachineCountsForSSHToo() {
        icons.choose(.studio, for: "ts://render")
        defer { icons.choose(nil, for: "ts://render") }
        #expect(icons.kind(reached: ["me@render.local"]) == .studio)
        #expect(icons.kind(reached: ["renderer"]) == .server)
    }

    @Test func onlyAShellAwayFromItsWindowHasOne() {
        let pane = Pane()
        #expect(pane.awayMachine == nil)
        pane.remoteHost = "203.0.113.7"
        #expect(pane.awayMachine == .server)
        // The bar has that of the window already.
        pane.windowHost = "203.0.113.7"
        #expect(pane.awayMachine == nil)

        // An alias says more than what the machine calls itself.
        let far = Pane()
        far.remoteHost = "ip-10-0-0-7"
        far.remoteDial = SSHDial(host: "old-laptop")
        #expect(far.awayMachine == .laptop)

        let block = Pane(type: "files")
        block.remoteHost = "203.0.113.7"
        #expect(block.awayMachine == nil)
    }

    @Test func theTabHasRoomForItAndSaysTheName() {
        let tab = Tab(indexLabel: "Terminal 1", customTitle: "Build")
        let before = TabBubble.idealWidth(tab), pane = tab.paneTree.activePane
        pane?.cwd = nil
        pane?.remoteHost = "203.0.113.7"
        let name = TabName(tab), text = name.detail
        #expect(name.full.contains("203.0.113.7") && !text.isEmpty)
        #expect(TabBubble.idealWidth(tab) >= before + Theme.ui(25))
    }
}
