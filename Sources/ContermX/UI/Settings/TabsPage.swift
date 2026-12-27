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
                SettingToggle(.showLayoutSwitcher, "Changes the layout from the toolbar. It is also in the View menu.")
            }
            Section("Horizontal layout") {
                SettingToggle(.tabNumbersOnly, "Each tab shows its status and number.")
                SettingToggle(.fitTabsToTitles, "Tabs are only as wide as their titles.")
                    .disabled(prefs.tabNumbersOnly)
            }
            Section {
                SettingToggle(.autoHideSidebar, "Move the pointer to the left edge to show it.")
            } header: {
                Text("Vertical layout")
            }
        }
    }
}

