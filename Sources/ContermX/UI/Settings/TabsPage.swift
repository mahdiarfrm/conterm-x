import SwiftUI

struct TabsPage: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section {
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
