import SwiftUI

extension View {
    /// Puts the view on what every palette, prompt and card over the window
    /// stands on: the system's Liquid Glass.
    func glassPanel(corner: CGFloat = Glass.panelCorner) -> some View {
        modifier(GlassPanel(corner: corner))
    }
}

struct GlassPanel: ViewModifier {
    let corner: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let panel = content.clipShape(shape).glassBubble(in: shape)
        if #available(macOS 26, *) {
            panel
        } else {
            // A material has no shadow of its own.
            panel.background(PanelShadow(shape: shape, strength: scheme == .dark ? 0.45 : 0.22))
        }
    }
}

/// A shadow around a panel and not under it, where the glass would pick it
/// up and darken.
private struct PanelShadow: View {
    let shape: RoundedRectangle
    let strength: Double
    private static let reach: CGFloat = 60

    var body: some View {
        shape.fill(Color.black.opacity(strength))
            .blur(radius: 22)
            .offset(y: 10)
            .mask {
                Rectangle()
                    .padding(-Self.reach)
                    .overlay(shape.blendMode(.destinationOut))
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

/// A card of content on a panel: the briefing, a review, an agent's record.
struct BriefingCard<Content: View>: View {
    var width: CGFloat = 680
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: width)
            .glassPanel()
    }
}
