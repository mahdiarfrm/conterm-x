import AppKit
import Testing
@testable import ContermX

@MainActor struct PaletteCategoriesTests {
    /// Each has a digit of its own, a list to lead to and a symbol to show.
    @Test func eachLeadsSomewhere() {
        let all = AppState.paletteCategories
        #expect(all.count <= 9)
        for (i, c) in all.enumerated() {
            // Without a list of its own it leads to the switcher.
            #expect(c.mode != .commands && (c.mode != nil || c.title == "Sessions"))
            #expect(!all[..<i].contains { $0.mode == c.mode })
            #expect(NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil) != nil, "\(c.symbol)")
        }
    }

    @Test func theMarkIsConcentricWithItsPanel() {
        #expect(PaletteMetrics.rowRadius + PaletteMetrics.panelPadding == PaletteMetrics.corner)
    }
}
