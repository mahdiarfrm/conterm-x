import SwiftUI

extension View {
    /// Puts the view on what every palette, prompt and card over the window
    /// stands on: a liquid drop when a `PanelPresenter` brings it, and plain
    /// glass elsewhere.
    func glassPanel(corner: CGFloat = Glass.panelCorner) -> some View {
        modifier(GlassPanel(corner: corner))
    }
}

/// How the presenter around a panel wants its drop.
struct PanelDrop: Equatable {
    /// False while it collapses.
    var open = true
    /// The scrim over the terminal, which the drop shows through itself.
    var dim = 0.0
    /// Comes up quickly and holds still, for what is opened many times a day.
    var calm = false
}

private struct PanelDropKey: EnvironmentKey {
    static let defaultValue: PanelDrop? = nil
}

extension EnvironmentValues {
    var panelDrop: PanelDrop? {
        get { self[PanelDropKey.self] }
        set { self[PanelDropKey.self] = newValue }
    }
}

struct GlassPanel: ViewModifier {
    let corner: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.panelDrop) private var drop
    @Environment(\.accessibilityReduceTransparency) private var opaque
    /// The drop has taken enough shape to carry its content.
    @State private var formed = false

    /// How far in from the edge the drop bends what is behind it. The shader
    /// rounds that bend to at least the bevel and 4 points, so a deeper one
    /// would turn the corner on a wider curve than the panel's own.
    static func bevel(corner: CGFloat) -> CGFloat {
        corner < Glass.panelCorner ? min(10, max(corner - 4, 6)) : min(34, corner - 4)
    }

    func body(content: Content) -> some View {
        // The drop's corners are plain arcs, and its content is cut to them.
        let onDrop = drop != nil && LiquidDrop.isAvailable
        let shape = RoundedRectangle(cornerRadius: corner, style: onDrop ? .circular : .continuous)
        if let drop, LiquidDrop.isAvailable {
            let shown = drop.open && formed
            content
                .clipShape(shape)
                .contrasting(in: shape)
                .opacity(shown ? 1 : 0)
                .animation(shown ? .easeOut(duration: 0.2) : .easeIn(duration: 0.08), value: shown)
                .background {
                    LiquidDrop(open: drop.open, cornerRadius: corner, light: scheme == .light, flat: opaque,
                               bevel: Self.bevel(corner: corner), calm: drop.calm, dispersion: 0,
                               sceneDim: Float(drop.dim))
                        .padding(-LiquidDropView.bleed)
                        // The drop has its own arrival. Animated in, its view
                        // would fly from the window's corner.
                        .transaction { $0.animation = nil }
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + (drop.calm ? 0.05 : 0.14)) { formed = true }
                }
        } else {
            content
                .clipShape(shape)
                // Bare glass takes on whatever is under it. The tint keeps text
                // readable over a terminal full of colour.
                .glassBubble(.tinted(scheme == .dark ? .black : .white), in: shape)
                .background(.thinMaterial, in: shape)
                .background(PanelShadow(shape: shape, strength: scheme == .dark ? 0.45 : 0.22))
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
