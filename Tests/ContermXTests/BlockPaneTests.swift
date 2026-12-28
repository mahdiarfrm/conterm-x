import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// Panes that show a block of another type than the terminal.
@MainActor @Suite struct BlockPaneTests {
    init() { _ = NSApplication.shared }

    @Test func aPlacedBlockIsKeptAsOne() throws {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        let shell = try #require(state.tabs.first?.paneTree.activePaneID), id = UUID()
        state.adopt(.init(pane: id.uuidString, beside: shell.uuidString, axis: .vertical, cwd: "/tmp", type: "files"))
        let pane = try #require(state.pane(id: id))
        #expect(pane.type == "files" && state.pane(id: shell)?.type == nil && pane.cwd == "/tmp")
        // Through the record, and in the words the server reads.
        let tree = try #require(state.tabs.first).paneTree.root.toSnapshot(scrollback: false)
        let data = try JSONEncoder().encode(tree)
        #expect(try JSONDecoder().decode(JSON.self, from: data)["second"]?["type"] == .text("files"))
        let back = PaneNode.from(snapshot: try JSONDecoder().decode(SessionStore.PaneTreeSnapshot.self, from: data))
        #expect(back.leaves().map(\.type) == [nil, "files"] && back.leaves().last?.id == id)
        // From before there were types, or from a server that names them all.
        #expect(Pane(type: "terminal").type == nil)
    }

    @Test func onlyOneTheUserAskedForIsGoneTo() throws {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        let shell = try #require(state.tabs.first?.paneTree.activePaneID), other = UUID()
        state.adopt(.init(pane: other.uuidString, beside: shell.uuidString, type: "files"))
        #expect(state.tabs.first?.paneTree.activePaneID == shell)
        let asked = UUID()
        state.awaited = asked
        state.adopt(.init(pane: asked.uuidString, beside: shell.uuidString, type: "files"))
        #expect(state.awaited == nil)
    }

    @Test func rowsAreNarrowed() throws {
        let m = BlockModel(id: UUID(), type: "files", host: nil)
        #expect(m.rows.isEmpty)
        m.filter = "x"
        #expect(m.rows.isEmpty && !m.ended)
    }

    /// A misspelt symbol would leave an empty space.
    @Test func everyIconHasASymbol() {
        for (icon, symbol) in BlockView.symbols {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(icon): \(symbol)")
        }
    }

    @Test func onlyWhatNeedsNothingCanBeANewTab() {
        var c = BlockContract(type: "x", about: "x")
        #expect(!c.canBeANewTab)
        c.streams = [BlockContract.terminalStream]
        #expect(c.canBeANewTab)
        c.takes = [.init("file", .text, "x")]
        #expect(c.canBeANewTab)
        c.takes = [.init("file", .text, "x", required: true)]
        #expect(!c.canBeANewTab)
        #expect(BlockModel.name(of: "files") == "Files")
    }
}
