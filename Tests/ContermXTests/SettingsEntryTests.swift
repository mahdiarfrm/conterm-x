import Testing
@testable import ContermX

@MainActor
struct SettingsEntryTests {
    @Test func everySettingHasOneEntry() {
        #expect(SettingsEntry.all.map(\.id.rawValue).sorted()
                == SettingsEntry.ID.allCases.map(\.rawValue).sorted())
    }

    @Test func everyPageCanBeFound() {
        #expect(Set(SettingsEntry.all.map(\.page)) == Set(SettingsPage.allCases))
    }

    @Test func searchFindsNewAndFormerNames() {
        func pages(_ q: String) -> Set<SettingsPage> {
            Set(SettingsEntry.all.filter { $0.matches(q) }.map(\.page))
        }
        #expect(pages("Low power") == [.terminal])
        #expect(pages("follow system") == [.theme])
        #expect(pages("integration").contains(.agents))
        #expect(pages("hotkeys") == [.shortcuts])
        #expect(SettingsEntry.search("frost", in: SettingsEntry.all).first?.id == .glassiness)
        // The query is lowercased; a keyword that isn't would never match.
        #expect(SettingsEntry.all.allSatisfy { $0.keywords == $0.keywords.lowercased() })
    }
}

@MainActor @Suite struct SettingsPanelTests {
    @Test func escClearsASearchBeforeItCloses() {
        let model = SettingsModel(), state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        model.terminal = state
        state.settingsOpen = true
        model.query = "font"
        model.escape()
        #expect(model.query.isEmpty && state.settingsOpen)
        model.escape()
        #expect(!state.settingsOpen)
    }
}
