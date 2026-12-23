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
                .font(.custom(fonts.currentFamily ?? "Menlo", size: fonts.currentSize))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Font preview")
            }
            Section("Panes") {
                SettingToggle(.showPaneTitleBar, "The folder or host, and the pane's ⌥ number.")
            }
            Section("Quick terminal") {
                SettingToggle(.quickTerminal, "One terminal that slides down over any app. Its shell runs on while it is hidden.")
                QuickTerminalKeyRow()
            }
            Section("Remote shells") {
                SettingToggle(.remoteArrowKeys,
                              "Word and line jumps work in remote vim and tmux. ⇧ with an arrow no longer selects text.")
                SettingSlider(id: .launchCommandDelay,
                              note: "Raise it if a slow shell misses the command.",
                              value: $prefs.launchCommandDelay, range: 0...3, step: 0.1) {
                    String(format: "%.1f s", $0)
                }
            }
            Section("Performance") {
                SettingToggle(.lowPowerRendering,
                              "Redraw only when output changes. Fast scrolling may tear. Relaunch to apply fully.")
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
