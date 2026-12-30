import SwiftUI

extension Glass {
    /// "Needs you", the one colour for it wherever it is said.
    static let attention = Color(nsColor: attentionColor)
    static let attentionColor = NSColor(srgbRed: 1.0, green: 0.62, blue: 0.18, alpha: 1)
    /// A light and never text, so it can be a full red on both grounds.
    static let alarm = Color(nsColor: NSColor(srgbRed: 1.0, green: 0.16, blue: 0.14, alpha: 1))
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

/// The system's own glass, which answers the pointer. While the Mac saves
/// power, an agent at work gets a solid body instead: the system samples what
/// is under glass each time it changes, and a terminal that prints for hours
/// changes all the time.
private struct PaneChip<S: Shape>: ViewModifier {
    let tint: Color?
    let shape: S
    @Environment(\.overStreamingPane) private var streaming
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.controlActiveState) private var window
    @State private var saving = false

    func body(content: Content) -> some View {
        Group {
            if streaming, saving {
                content
                    .background(Color(red: 0.12, green: 0.13, blue: 0.15), in: shape)
                    .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false))
                    .environment(\.colorScheme, .dark)
            } else if #available(macOS 26, *), !opaque {
                // A terminal is flat and dark, and bare glass all but
                // vanishes on it; a breath of white gives it a body.
                // The system takes the colour out of glass in a window behind
                // others, where it is needed most.
                content.background(tint?.opacity(window == .inactive ? 0.4 : 0) ?? .clear, in: shape)
                    .contrasting(in: shape).glassEffect(.regular.tint(tint?.opacity(0.45) ?? .white.opacity(0.08)).interactive(), in: shape)
            } else {
                content.glassBubble(tint.map { .tinted($0) } ?? .plain, in: shape)
            }
        }
        .onReceive(SystemPressure.shared.$wantsLowAnimation) { saving = $0 }
    }
}

extension View {
    /// Names a piece of glass, so that it parts from its neighbours and joins
    /// them again as one body.
    @ViewBuilder func glassPart(_ name: String, in space: Namespace.ID) -> some View {
        if #available(macOS 26, *) {
            glassEffectID(name, in: space).glassEffectTransition(.matchedGeometry)
        } else {
            transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
        }
    }
}
