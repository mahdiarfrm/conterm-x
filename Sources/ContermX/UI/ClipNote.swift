import SwiftUI

/// Says that a copy or a paste happened, or whatever else is worth a word,
/// beside the pane's folder and agent.
struct ClipNote: View {
    let clip: Pane.Clip
    /// The mark alone, where that says enough.
    var compact = false
    @State private var done = false

    var body: some View {
        PaneNote(text: compact && clip.symbol == nil ? nil : clip.label) {
            Image(systemName: clip.symbol ?? (done ? "checkmark" : clip.pasted ? "doc.on.clipboard" : "doc.on.doc"))
                .font(.system(size: Theme.ui(11), weight: .semibold))
                .foregroundStyle(clip.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Theme.ui(14))
        }
        // One note for one copy after another: it says so again in place.
        .task(id: clip.at) {
            done = false
            guard (try? await Task.sleep(for: .milliseconds(260))) != nil else { return }
            withAnimation { done = true }
        }
    }
}

/// Every plain button: it gives a little under the pointer and springs back.
struct PressStyle: ButtonStyle {
    var depth: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !still ? depth : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.08) : Theme.Spring.bouncy,
                       value: configuration.isPressed)
            // On release, together with what the button does: if that has a
            // sound of its own, this one gives way to it.
            .onChange(of: configuration.isPressed) { _, pressed in if !pressed { Sounds.play(.click) } }
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
    /// For a small round button, which has to give more to show it.
    static var pressIcon: PressStyle { PressStyle(depth: 0.86) }
}
