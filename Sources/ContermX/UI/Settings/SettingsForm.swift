import SwiftUI

/// The grouped form with corners that follow the panel's. The system's own
/// style has a fixed, much smaller radius. Reading a form's sections needs
/// macOS 15; before it, the system's style is used.
struct SettingsFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 15, *) {
            SettingsForm(content: configuration.content)
                .labeledContentStyle(SettingsRowStyle())
                .toggleStyle(SettingsToggleStyle())
                .textFieldStyle(.plain)
                .buttonBorderShape(.capsule)
                .tint(.gray)
        } else {
            Form(configuration).formStyle(.grouped)
        }
    }
}

extension FormStyle where Self == SettingsFormStyle {
    static var settings: SettingsFormStyle { .init() }
}

@available(macOS 15, *)
private struct SettingsForm<Content: View>: View {
    let content: Content

    static var inset: CGFloat { 12 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sections: content) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if !section.header.isEmpty {
                            section.header
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, 14)
                        }
                        if !section.content.isEmpty { card(section.content) }
                        if !section.footer.isEmpty {
                            section.footer
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 14)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, Self.inset)
        }
    }

    private func card(_ rows: SubviewsCollection) -> some View {
        VStack(spacing: 0) {
            ForEach(subviews: rows) { row in
                if row.id != rows.first?.id { Divider().padding(.horizontal, 14) }
                row
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }
        }
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Glass.panelCorner - Self.inset, style: .continuous))
    }
}

/// Name and note on the left, the control on the right.
private struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 16) {
            SettingsRowLabel(label: configuration.label)
            Spacer(minLength: 0)
            configuration.content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct SettingsToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 16) {
            SettingsRowLabel(label: configuration.label).accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

/// The first text is the name, any others the note under it.
private struct SettingsRowLabel<Label: View>: View {
    let label: Label

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if #available(macOS 15, *) {
                Group(subviews: label) { parts in
                    parts.first
                    ForEach(parts.dropFirst()) {
                        $0.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// A picker as a row: only the system's grouped form splits a picker's label
/// from its control.
struct SettingPicker<Value: Hashable, Options: View, Label: View>: View {
    @Binding var selection: Value
    @ViewBuilder let options: Options
    @ViewBuilder let label: Label

    init(selection: Binding<Value>, @ViewBuilder content: () -> Options, @ViewBuilder label: () -> Label) {
        _selection = selection
        options = content()
        self.label = label()
    }

    var body: some View {
        LabeledContent {
            Picker(selection: $selection) { options } label: { label }
                .labelsHidden()
                .fixedSize()
        } label: {
            label
        }
    }
}
