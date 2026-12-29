import Testing
import Foundation
@testable import ContermX

/// Which panes start in the folder of the one before, as far as it doesn't
/// depend on who reads the config.
@MainActor
struct WorkingDirectoryInheritTests {

    @Test func eachContextReadsItsOwnKey() {
        let inherit = Ghostty.App.InheritWorkingDirectory(
            window: true, tab: false, split: true)
        #expect(inherit.applies(to: .window))
        #expect(!inherit.applies(to: .tab))
        #expect(inherit.applies(to: .split))
    }

    /// The pane's context is what libghostty picks the key from, so a
    /// pane born as a tab must not report itself as a window.
    @Test func newTabPaneCarriesTheTabContext() throws {
        let state = AppState(prefs: Preferences(),
                             ghostty: nil,
                             showLaunchOverlay: false)
        let tab = state.addTab()
        let pane = try #require(tab.paneTree.root.leaves().first)
        #expect(pane.surfaceContext == .tab)
    }

    @Test func splitPaneCarriesTheSplitContext() {
        let tree = PaneTree()
        #expect(tree.split(axis: .horizontal))
        let panes = tree.root.leaves()
        #expect(panes.count == 2)
        #expect(panes.first?.surfaceContext == .window)
        #expect(panes.last?.surfaceContext == .split)
    }
}
