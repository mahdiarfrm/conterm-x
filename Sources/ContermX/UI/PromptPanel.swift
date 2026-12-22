import AppKit
import SwiftUI

/// A small centred panel shaped like the system's alert: a short title, a
/// sentence, whatever is asked, and its buttons.
struct PromptPanel<Content: View, Buttons: View>: View {
    let title: String
    var message: String? = nil
    /// The app's icon over the title, for a question the app asks.
    var icon = false
    var width: CGFloat = 320
    @ViewBuilder let content: Content
    /// Capsules side by side, the default last.
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if icon {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .padding(.leading, -4)
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(Drop.display(14))
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message)
                    .font(Drop.display(12, .regular))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
            content
                .padding(.top, 14)
            HStack(spacing: 8) { buttons }
                .padding(.top, 18)
        }
        .padding(18)
        .frame(width: width)
        .glassPanel()
    }
}

/// The prompts' text input.
struct DropNameField: View {
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void
    let onExit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(Drop.display(13, .regular))
            .focused($focused)
            .onSubmit(onSubmit)
            .onExitCommand(perform: onExit)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            .onAppear {
                // Deferred and said twice: a synchronous set doesn't stick
                // when the window's first responder was just dropped.
                DispatchQueue.main.async { focused = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { focused = true }
            }
    }
}
