import SwiftUI

struct ThemePage: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        if let terminal = model.terminal { ThemeForm(front: terminal.keeper) }
    }
}

private struct ThemeForm: View {
    @EnvironmentObject private var themes: ThemeCatalog
    @EnvironmentObject private var prefs: Preferences
    /// The terminal window in front, which can have a theme of its own.
    @ObservedObject var front: AppState

    @State private var frontOnly = false
    /// Which of the light and dark themes a pick fills while matching macOS.
    @State private var editingLight = !ThemeCatalog.systemIsDark
    @State private var filter = ""

    var body: some View {
        Form {
            Section {
                SettingToggle(.themeFromConfig, "Your Ghostty settings decide, and the themes below are off.")
            }
            Group {
                Section {
                    SettingPicker(selection: $frontOnly) {
                        Text("All windows").tag(false)
                        Text("Front window").tag(true)
                    } label: {
                        Text("Apply to")
                        if frontOnly, let title = front.chosenTab?.title { Text("The window showing “\(title)”.") }
                    }
                    .pickerStyle(.segmented)
                    if frontOnly {
                        frontRows
                    } else if prefs.followSystemAppearance {
                        SlotPicker(editingLight: $editingLight, light: prefs.lightThemeID, dark: prefs.darkThemeID)
                    }
                } footer: {
                    if !frontOnly, !prefs.followSystemAppearance {
                        Text("For one theme in light mode and another in dark, choose Match macOS under Appearance.")
                    }
                }
                Section {
                    LabeledContent {
                        Text(selected ?? "None chosen")
                    } label: {
                        SettingLabel(.theme)
                    }
                    .id(SettingsEntry.ID.theme)
                    TextField("Filter", text: $filter, prompt: Text("Filter \(themes.themes.count) themes"))
                        .labelsHidden()
                    if themes.isLoading {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        ThemeGrid(themes: shown, selected: selected, pick: pick)
                    }
                }
            }
            .disabled(prefs.themeFromConfig)
        }
        .onAppear {
            // Not at launch: reading every theme is slow.
            themes.ensureLoaded()
            // A window with its own theme shouldn't offer a pick for all.
            frontOnly = front.theme.isOwn
        }
    }


    @ViewBuilder
    private var frontRows: some View {
        Toggle(isOn: Binding(get: { front.theme.followsSystem }, set: { on in
            if on { editingLight = !ThemeCatalog.systemIsDark }
            front.change { $0.follow(system: on) }
        })) {
            Text("Match macOS light and dark")
            Text("In this window only.")
        }
        if front.theme.followsSystem {
            SlotPicker(editingLight: $editingLight,
                       light: front.theme.light, dark: front.theme.dark)
        }
        if front.theme.isOwn {
            LabeledContent("This window has its own theme") {
                Button("Use the shared theme") { front.change { $0.pick(nil) } }
            }
        }
    }

    private var selected: String? {
        guard frontOnly else { return themes.selectedID(editingLight: editingLight, prefs: prefs) }
        guard front.theme.followsSystem else { return front.theme.fixed ?? themes.current }
        return editingLight ? front.theme.light : front.theme.dark
    }

    private func pick(_ theme: ThemeCatalog.Theme) {
        if !frontOnly {
            themes.pick(theme, editingLight: editingLight, prefs: prefs)
        } else if front.theme.followsSystem {
            front.change { $0.pick(theme.id, dark: !editingLight) }
        } else {
            front.change { $0.pick(theme.id) }
        }
    }

    private var shown: [ThemeCatalog.Theme] {
        filter.isEmpty ? themes.themes : themes.themes.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }
}

private struct SlotPicker: View {
    @Binding var editingLight: Bool
    let light: String?
    let dark: String?

    var body: some View {
        SettingPicker(selection: $editingLight) {
            Text("Light").tag(true)
            Text("Dark").tag(false)
        } label: {
            Text("Choose the theme for")
            Text("Light: \(light ?? "none"). Dark: \(dark ?? "none").")
        }
        .pickerStyle(.segmented)
    }
}

private struct ThemeGrid: View {
    let themes: [ThemeCatalog.Theme]
    let selected: String?
    let pick: (ThemeCatalog.Theme) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 12)], spacing: 12) {
            ForEach(themes) { theme in
                let on = theme.id == selected
                Button { pick(theme) } label: { ThemeSwatch(theme: theme, selected: on) }
                    .buttonStyle(.press)
                    .accessibilityLabel(theme.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// A small terminal in the theme's colours, so a theme is found by its look
/// and not by its name.
private struct ThemeSwatch: View {
    let theme: ThemeCatalog.Theme
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 5) {
            shape.fill(theme.background)
                .frame(height: 54)
                .overlay(alignment: .bottomLeading) {
                    Text("$ ls")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.foreground)
                        .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) {
                        ForEach(Array([theme.warn, theme.accent, theme.foreground].enumerated()), id: \.offset) {
                            Circle().fill($1).frame(width: 6, height: 6)
                        }
                    }
                    .padding(8)
                }
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 15.5, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                            .padding(-3.5)
                    }
                }
            Text(theme.name)
                .font(.caption)
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .help(theme.name)
    }
}
