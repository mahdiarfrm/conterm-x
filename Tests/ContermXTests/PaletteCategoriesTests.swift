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
            #expect(c.symbol == NamedSymbol.agents || NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil) != nil, "\(c.symbol)")
        }
    }

    /// What Settings can reorder and hide.
    @Test func everyListedCommandHasItsOwnIDAndASymbolThatExists() {
        let all = CommandPalette.catalog
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(Set(["session_history", "share_session", "copy_session"]).isSubset(of: all.map(\.id)))
        for c in all where ![RobotGlyph.iconName, TerraformMark.iconName].contains(c.icon) {
            #expect(NSImage(systemSymbolName: c.icon, accessibilityDescription: nil) != nil, "\(c.icon)")
        }
    }

    @Test func aCommandIsFoundByItsFormerName() {
        let c = Command(id: "x", icon: "x", title: "Close Window", also: "detach session", shortcut: "", run: {})
        #expect(c.matches("close") && c.matches("detach"))
        #expect(!c.matches("split"))
    }

    /// ↓ leaves the suggestions for the first row, ↑ goes back up from it.
    @Test func theKeysGoFromTheSuggestionsIntoTheList() {
        let list = PaletteList()
        list.suggested = 3
        list.inSuggestions = true
        #expect(list.stepAcross(-1) && list.suggestion == 2)
        #expect(list.stepAcross(1) && list.suggestion == 0)
        list.step(1)
        #expect(!list.inSuggestions && list.focused == 0)
        #expect(!list.stepAcross(1))
        list.step(1)
        #expect(list.focused == 1)
        list.step(-1)
        list.step(-1)
        #expect(list.inSuggestions && list.focused == 0)
        // Up from the suggestions is round to the last row.
        list.step(-1)
        #expect(!list.inSuggestions && list.focused == -1)
    }

    /// While one searches there are none, and ↑ goes round the list.
    @Test func withoutSuggestionsTheKeysStayInTheList() {
        let list = PaletteList()
        list.step(-1)
        #expect(!list.inSuggestions && list.focused == -1)
    }

    /// Fonts that only Ghostty carries are shown in one of the same width.
    @Test func aFontTheSystemLacksIsMonospaced() {
        #expect(FontCatalog.font("No Such Font", size: 12) == .system(size: 12, design: .monospaced))
        #expect(FontCatalog.font("Menlo", size: 12) == .custom("Menlo", fixedSize: 12))
    }

    @Test func theMarkIsConcentricWithItsPanel() {
        #expect(PaletteMetrics.rowRadius + PaletteMetrics.panelPadding == PaletteMetrics.corner)
    }
}
