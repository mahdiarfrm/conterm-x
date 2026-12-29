import Foundation
import Testing
@testable import ContermX

@MainActor struct PaneTopTests {
    /// The strip a terminal leaves at its top has to hold the pane's pill.
    @Test func theStripHoldsThePill() {
        #expect(CGFloat(Glass.paneTop) >= 6 + Glass.chip)
        #expect(Ghostty.App.firstwordText().contains("window-padding-y = \(Glass.paneTop),6"))
    }
}
