import SwiftUI

/// A question the app asks, on a wide drop: what it is about, the question
/// itself rolling up, what follows from it, and the answers at the right.
struct QuestionCard<Content: View, Buttons: View>: View {
    let topic: String
    var tint: Color? = nil
    let title: String
    let message: String
    @ViewBuilder let content: Content
    /// The default last.
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropEyebrow(topic, tint: tint)
                .rollUp(delay: 0)
                .padding(.bottom, 9)
            RollUpText(title, font: Drop.title(24), color: Theme.textPrimary, startDelay: 0.04, step: 0.02)
            Text(message)
                .font(Drop.display(12.5, .regular))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .rollUp(delay: 0.14)
            content
                .padding(.top, 22)
                .rollUp(delay: 0.20, blurs: false)
            HStack(spacing: 10) {
                Text("esc  ·  ↩")
                    .font(Drop.mono(11))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Spacer()
                buttons
            }
            .padding(.top, 24)
            .rollUp(delay: 0.26, blurs: false)
        }
        .padding(.horizontal, 32)
        .padding(.top, 34)
        .padding(.bottom, 30)
        .frame(width: Theme.ui(470))
        .glassPanel(corner: 40)
    }
}
