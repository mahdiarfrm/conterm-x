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

    @Test func whatLedToAPageStillDoes() {
        for p in SettingsPage.allCases { #expect(SettingsPage(named: p.rawValue) == p) }
        #expect(SettingsPage(named: "permissions") == .general)
        #expect(SettingsPage(named: "nope") == nil)
    }

    @Test func searchFindsNewAndFormerNames() {
        func pages(_ q: String) -> Set<SettingsPage> {
            Set(SettingsEntry.all.filter { $0.matches(q) }.map(\.page))
        }
        #expect(pages("Low power") == [.terminal])
        #expect(pages("follow system") == [.appearance])
        #expect(pages("integration").contains(.agents))
        #expect(pages("hotkeys") == [.shortcuts])
        // What each was called before 0.24.
        for (name, id) in [("frost", .glassiness), ("solid terminal", .opaquePanes), ("light tint", .lightGlass),
                           ("remote arrow keys", .remoteArrowKeys), ("launch command delay", .launchCommandDelay),
                           ("efficient rendering", .lowPowerRendering), ("tool bubbles", .agentToolBubbles), ("safe mode", .useDefaultConfig),
                           ("tab layout", .tabLayout), ("set up permissions", .permissions)] as [(String, SettingsEntry.ID)] {
            #expect(SettingsEntry.search(name, in: SettingsEntry.all).first?.id == id, "\(name)")
        }
        // The query is lowercased; a keyword that isn't would never match.
        #expect(SettingsEntry.all.allSatisfy { $0.keywords == $0.keywords.lowercased() })
    }
}

@Suite struct TypedMachineTests {
    /// What is typed becomes part of a command in a shell.
    @Test func onlyANameOrAnAddressIsConnectedTo() {
        for name in ["box", "me@box.example.com", "10.0.0.7", "fe80::1%en0"] { #expect(CommandPalette.way(toTyped: name) == .ssh) }
        #expect(CommandPalette.way(toTyped: "ts://studio") == .session)
        for no in ["", "-oProxyCommand=x", "box;ls", "$(ls)", "a b", "box|sh", "`id`", "ts://a b"] { #expect(CommandPalette.way(toTyped: no) == nil) }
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
