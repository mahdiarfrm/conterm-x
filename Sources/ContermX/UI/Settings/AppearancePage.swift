import SwiftUI

struct AppearancePage: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section {
                SettingPicker(selection: $prefs.brightness) {
                    Text("Light").tag(Preferences.Brightness.light)
                    Text("Dark").tag(Preferences.Brightness.dark)
                    Text("Match macOS").tag(Preferences.Brightness.matchMac)
                } label: {
                    SettingLabel(.lightGlass, brightnessNote)
                }
                .pickerStyle(.segmented)
                .id(SettingsEntry.ID.lightGlass)
                .id(SettingsEntry.ID.followSystemAppearance)

                SettingPicker(selection: $prefs.glassMode) {
                    Text("Glass").tag(Preferences.GlassMode.glass)
                    Text("Blur").tag(Preferences.GlassMode.blur)
                    Text("Solid").tag(Preferences.GlassMode.solid)
                } label: {
                    SettingLabel(.glassMode, prefs.glassMode == .glass
                                 ? "Glass uses more GPU and battery than Blur." : nil)
                }
                .pickerStyle(.segmented)
                .id(SettingsEntry.ID.glassMode)


                SettingSlider(id: .glassiness, note: prefs.glassMode == .solid
                              ? "A solid window hides all of it."
                              : "Raise it if what is behind the window distracts you.",
                              value: $prefs.glassiness, range: 0...1) { "\(Int(($0 * 100).rounded()))%" }
                    .disabled(prefs.glassMode == .solid)

                SettingToggle(.opaquePanes, prefs.glassMode == .solid
                              ? "A solid window has one anyway."
                              : "Turn on if the blurred desktop makes text hard to read.")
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
            Section {
                IconRow(selected: $prefs.appIcon).id(SettingsEntry.ID.appIcon)
            } header: {
                Text("App icon")
            } footer: {
                Text("In the Dock while Conterm X runs. Finder keeps the standard one.")
            }
        }
    }

    private struct IconRow: View {
        @Binding var selected: AppIcon

        var body: some View {
            HStack(spacing: 2) {
                ForEach(AppIcon.allCases) { icon in
                    let on = icon == selected
                    Button { selected = icon } label: {
                        VStack(spacing: 6) {
                            if let image = icon.image {
                                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(maxWidth: 58)
                            }
                            Text(icon.name)
                                .font(.caption.weight(on ? .semibold : .regular))
                                .lineLimit(1)
                                .foregroundStyle(on ? .primary : .secondary)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .glassFill(on, hovering: false, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel(icon.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var brightnessNote: String {
        switch prefs.brightness {
        case .matchMac: "Choose its two themes under Theme."
        case _ where prefs.themeFromConfig: "Match macOS uses two themes, not the colors in the config file."
        default: "Match macOS changes the theme too."
        }
    }
}
