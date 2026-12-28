import SwiftUI

struct TabsPage: View {
    @EnvironmentObject private var prefs: Preferences
    @State private var types: [String] = []

    var body: some View {
        Form {
            Section {
                SettingPicker(selection: $prefs.newTab) {
                    // One that is chosen and not there now stays to be seen.
                    ForEach([Pane.terminal] + Set(types + [prefs.newTab]).subtracting([Pane.terminal]).sorted(), id: \.self) {
                        Text(BlockModel.name(of: $0)).tag($0)
                    }
                } label: {
                    SettingLabel(.newTab, "What ⌘T shows. Files and any plugin that needs nothing to begin with can take the place of a terminal.")
                }
                .id(SettingsEntry.ID.newTab)
                .task { types = await BlockModel.typesToOpen() }
                SettingPicker(selection: $prefs.tabOrientation) {
                    ForEach(Preferences.TabOrientation.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingLabel(.tabLayout)
                }
                .pickerStyle(.segmented)
                .id(SettingsEntry.ID.tabLayout)
                SettingToggle(.showLayoutSwitcher, "Goes to the other layout from the toolbar. It is also in the View menu.")
            }
            Section(Preferences.TabOrientation.horizontal.label) {
                SettingToggle(.tabNumbersOnly, "Each tab shows its status and number.")
                SettingToggle(.fitTabsToTitles, "Tabs are only as wide as their titles.")
                    .disabled(prefs.tabNumbersOnly)
            }
            Section(Preferences.TabOrientation.vertical.label) {
                SettingToggle(.autoHideSidebar, "Move the pointer to the left edge to show it.")
            }
        }
    }
}
