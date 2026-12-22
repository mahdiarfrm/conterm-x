import SwiftUI

extension Glass {
    /// "An agent needs you", on its chip and its pane's edge.
    static let attention = Color(red: 1.0, green: 0.62, blue: 0.18)
}

extension EnvironmentValues {
    /// The terminal under this view is printing for a long time: an agent
    /// is at work in it.
    @Entry var overStreamingPane = false
}

extension View {
    /// The body of everything that floats over a pane: the folder chip, the
    /// agent's, its tools', a command's result.
    func paneChip<S: Shape>(tint: Color? = nil, in shape: S = Capsule(style: .continuous)) -> some View {
        modifier(PaneChip(tint: tint, shape: shape))
    }
}

/// Glass, except over an agent at work. The system samples what is under
/// glass each time it changes: with three panes printing, their chips took
/// the app from 10% to 23% of a core, and an agent can print for hours. The
/// solid body looks like the glass does over a dark terminal, in both
/// appearances, so the change passes unnoticed.
private struct PaneChip<S: Shape>: ViewModifier {
    let tint: Color?
    let shape: S
    @Environment(\.overStreamingPane) private var streaming

    func body(content: Content) -> some View {
        if streaming {
            content
                .background(Color(red: 0.12, green: 0.13, blue: 0.15), in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false))
                .environment(\.colorScheme, .dark)
        } else {
            content.glassBubble(tint.map { .tinted($0) } ?? .plain, in: shape)
        }
    }
}
