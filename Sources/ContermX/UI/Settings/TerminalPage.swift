import SwiftUI

struct TerminalPage: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var fonts: FontCatalog

    var body: some View {
        Form {
            Section("Text") {
                SettingPicker(selection: Binding(get: { fonts.currentFamily }, set: { fonts.apply(family: $0) })) {
                    Text("System default").tag(String?.none)
                    Divider()
                    ForEach(families, id: \.self) { Text($0).tag(Optional($0)) }
                } label: {
                    SettingLabel(.fontFamily)
                }
                .id(SettingsEntry.ID.fontFamily)

                SettingStepper(id: .fontSize,
                               value: Binding(get: { fonts.currentSize }, set: { fonts.apply(size: $0) }),
                               range: FontCatalog.minSize...FontCatalog.maxSize) { "\(Int($0)) pt" }

                VStack(alignment: .leading, spacing: 4) {
                    Text("$ echo \"hello, world\"  → 1234567890")
                    Text("for i in 1 2 3; do echo $i; done    # AaBbCc").foregroundStyle(.secondary)
                }
                .font(FontCatalog.font(fonts.currentFamily, size: fonts.currentSize))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Font preview")
            }
            Section("Panes") {
                SettingToggle(.showPaneTitleBar, "The folder or host, and the pane's ⌥ number.")
            }

            Section("Programs and shells") {
                SettingToggle(.remoteArrowKeys,
                              "Turn on if arrows with ⇧, ⌥ or ⌃ do nothing there, mostly over ssh. ⇧ with an arrow then no longer selects text.")
                SettingSlider(id: .launchCommandDelay,
                              note: "In a new tab, opened to run ssh for example. Raise it if a slow shell misses the command.",
                              value: $prefs.launchCommandDelay, range: 0...3, step: 0.1) {
                    String(format: "%.1f s", $0)
                }
            }
            Section("Links") {
                SettingToggle(.pagesBeside,
                              "⌘-click on a localhost address opens it in a browser block. With ⇧⌘ it opens in your usual browser.")
            }
            Section("Neovim") {
                SettingToggle(.nativeEditor,
                              "Neovim blocks scroll smoothly and take the Mac's shortcuts. Off, they look as they do in any terminal.")
            }
            Section("Performance") {
                SettingToggle(.lowPowerRendering,
                              "Saves battery. Turn off if fast scrolling tears. Relaunch to apply fully.")
            }
        }
        // Not at launch: listing the fonts is slow.
        .onAppear { fonts.ensureLoaded() }
    }

    /// The current font even if it isn't in the list: still loading, or
    /// named by hand in the config.
    private var families: [String] {
        guard let current = fonts.currentFamily, !fonts.families.contains(current) else { return fonts.families }
        return [current] + fonts.families
    }
}
