import SwiftUI

/// A `DropAlert` in the window it was asked in: title, message, an optional
/// code set large, and the buttons, the first filled.
/// Esc answers the last button, Return the first, and Tab and Space reach each
/// of them, whatever the system's keyboard navigation is set to: the keys come
/// from `KeyRouter`, since no view here holds first responder.
struct DropAlertOverlay: View {
    @EnvironmentObject var state: AppState
    let alert: DropAlert
    /// VoiceOver goes along with Tab.
    @AccessibilityFocusState private var spoken: Int?

    /// Longer supporting text than this scrolls in a well rather than
    /// growing the card.
    private static let longDetail = 420

    var body: some View {
        QuestionCard(topic: alert.topic, tint: alert.tone == .neutral ? nil : alert.tone == .bad ? Drop.bad : Drop.warn,
                     title: alert.title, message: alert.message) {
            if alert.code != nil || hasDetail {
                VStack(alignment: .leading, spacing: 12) {
                    if let code = alert.code {
                        Text(code)
                            .font(Drop.mono(24, .medium))
                            .kerning(2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .dropWell()
                    }
                    if hasDetail { detailView(alert.detail ?? "") }
                }
            }
        } buttons: {
            ForEach(Array(alert.buttons.enumerated()).reversed(), id: \.offset) { i, title in
                DropButton(title: title, prominent: i == 0,
                           tint: i == 0 && alert.tone == .bad ? .red : nil) {
                    state.answerDropAlert(i)
                }
                .keyboardRing(state.dropAlertFocus == i, in: Capsule())
                .accessibilityFocused($spoken, equals: i)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onChange(of: state.dropAlertFocus) { _, i in spoken = i }
    }

    private var hasDetail: Bool { !(alert.detail ?? "").isEmpty }

    @ViewBuilder
    private func detailView(_ text: String) -> some View {
        let body = Text(text)
            .font(Drop.display(12, .regular))
            .foregroundStyle(.secondary)
            .lineSpacing(2)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        if text.count > Self.longDetail {
            ScrollView { body.padding(12) }
                .scrollIndicators(.never)
                .frame(height: 200)
                .dropWell()
        } else {
            body
        }
    }
}
