import SwiftUI

struct AppearancePage: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Picker(selection: $prefs.glassMode) {
                    Text("Glass").tag(Preferences.GlassMode.glass)
                    Text("Blur").tag(Preferences.GlassMode.blur)
                    Text("Solid").tag(Preferences.GlassMode.solid)
                } label: {
                    SettingLabel(.glassMode, prefs.glassMode == .glass
                                 ? "Glass uses more GPU and battery than Blur." : nil)
                }
                .pickerStyle(.segmented)
                .id(SettingsEntry.ID.glassMode)

                Picker(selection: $prefs.lightGlass) {
                    Text("Dark").tag(false)
                    Text("Light").tag(true)
                } label: {
                    Text("Tint")
                    if prefs.followSystemAppearance { Text("Follows macOS. Change this under Theme.") }
                }
                .pickerStyle(.segmented)
                .disabled(prefs.followSystemAppearance)
                .id(SettingsEntry.ID.lightGlass)

                SettingSlider(id: .glassiness, note: "Hides more of the desktop behind.",
                              value: $prefs.glassiness, range: 0...1) { "\(Int(($0 * 100).rounded()))%" }

                SettingToggle(.opaquePanes, prefs.glassMode == .solid
                              ? "Panes are always solid in a solid window."
                              : "Keep the window from showing through the terminal.")
                    .disabled(prefs.glassMode == .solid)
            }
            Section("Size and shape") {
                SettingSlider(id: .uiScale, note: "The terminal's text is set separately.",
                              value: $prefs.uiScale, range: 0.85...1.25, step: 0.05) {
                    "\(Int(($0 * 100).rounded()))%"
                }
                SettingSlider(id: .paneCornerRadius, value: $prefs.paneCornerRadius,
                              range: 0...24, step: 1) { "\(Int($0)) pt" }
            }
        }
    }
}
