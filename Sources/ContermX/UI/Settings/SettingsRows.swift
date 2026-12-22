import SwiftUI

/// A row's name and, where it needs one, a sentence under it. A grouped form
/// sets the second text small and grey.
struct SettingLabel: View {
    let id: SettingsEntry.ID
    var note: String?

    init(_ id: SettingsEntry.ID, _ note: String? = nil) {
        self.id = id
        self.note = note
    }

    var body: some View {
        Text(SettingsEntry.entry(id).title)
        if let note { Text(note) }
    }
}

struct SettingToggle: View {
    @EnvironmentObject private var prefs: Preferences
    let id: SettingsEntry.ID
    var note: String?

    init(_ id: SettingsEntry.ID, _ note: String? = nil) {
        self.id = id
        self.note = note
    }

    var body: some View {
        let entry = SettingsEntry.entry(id)
        Toggle(isOn: Binding(get: { entry.toggle.map { prefs[keyPath: $0] } ?? false },
                             set: { entry.set($0, in: prefs) })) {
            SettingLabel(id, note)
        }
        .id(id)
    }
}

/// A slider with its value beside it. Steps are applied to the value, not
/// given to the slider, which would draw a tick for each.
struct SettingSlider: View {
    let id: SettingsEntry.ID
    var note: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 0.01
    let shown: (Double) -> String

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { value }, set: { new in
                    let stepped = (new / step).rounded() * step
                    if stepped != value { value = stepped }
                }), in: range) { Text(SettingsEntry.entry(id).title) }
                .labelsHidden()
                .accessibilityValue(shown(value))
                .frame(width: 170)
                Text(shown(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        } label: {
            SettingLabel(id, note)
        }
        .id(id)
    }
}

/// A number that steps, its value next to the arrows.
struct SettingStepper: View {
    let id: SettingsEntry.ID
    @Binding var value: Double
    let range: ClosedRange<Double>
    let shown: (Double) -> String

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text(shown(value)).monospacedDigit()
                Stepper(SettingsEntry.entry(id).title, value: $value, in: range, step: 1)
                    .labelsHidden()
                    .accessibilityValue(shown(value))
            }
        } label: {
            SettingLabel(id)
        }
        .id(id)
    }
}

/// A row whose control is one button.
struct SettingButton: View {
    let id: SettingsEntry.ID
    var note: String?
    let button: String
    let action: () -> Void

    var body: some View {
        LabeledContent {
            Button(button, action: action)
        } label: {
            SettingLabel(id, note)
        }
        .id(id)
    }
}
