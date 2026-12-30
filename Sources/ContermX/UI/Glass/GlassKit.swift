import SwiftUI

/// The app's Liquid Glass: the system's own on macOS 26, a plain material
/// before it. Controls float in it; terminals never do, so text stays on a
/// solid ground.
///
/// - One `GlassGroup` around bubbles that sit together. It draws them in one
///   pass and lets them flow into each other as they move.
/// - No glass on glass. Inside a bubble, mark things with `glassFill`.
/// - Colour means status or a group, never decoration.
enum Glass {
    /// Control heights: a bubble in a bar, and a small one over a pane.
    static var bar: CGFloat { Theme.ui(32) }
    static var chip: CGFloat { Theme.ui(28) }
    /// The gap between bubbles, and between panes and the window's edge.
    static let gap: CGFloat = 8
    /// What a terminal leaves free at its top for the pane's pill, so the
    /// pill never lies on text, open or not.
    nonisolated static var paneTop: Int {
        guard showsPills else { return 6 }
        let scale = InstanceState.defaults.object(forKey: "conterm.uiScale") as? Double ?? 1
        return Int((28 * scale).rounded(.up)) + 12
    }
    nonisolated static var showsPills: Bool { InstanceState.defaults.object(forKey: "conterm.showPaneTitleBar") as? Bool ?? true }
    /// The window's corner, and what is concentric with it one gap in.
    static let windowCorner: CGFloat = 20
    static let paneCorner: CGFloat = windowCorner - gap
    static let panelCorner: CGFloat = 26

    enum Look: Equatable {
        /// A control at rest.
        case plain
        /// The chosen one of several.
        case selected
        /// A status or a group's colour.
        case tinted(Color)
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = Glass.gap
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension View {
    /// Puts the view in a bubble of glass.
    func glassBubble<S: Shape>(_ look: Glass.Look = .plain, in shape: S = Capsule(style: .continuous)) -> some View {
        modifier(GlassBubble(look: look, shape: shape))
    }

    /// A mark inside a bubble or panel: a row under the pointer, the current
    /// one. A fill, because glass on glass turns to mud.
    func glassFill<S: Shape>(_ on: Bool, hovering: Bool = false, in shape: S = Capsule(style: .continuous)) -> some View {
        background(shape.fill(on ? Theme.ink(0.14, strong: 0.3) : Theme.ink(hovering ? 0.08 : 0, strong: hovering ? 0.18 : 0)))
    }
}

private struct GlassBubble<S: Shape>: ViewModifier {
    let look: Glass.Look
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private var tint: Color? {
        switch look {
        case .plain: nil
        case .selected: Color.white.opacity(scheme == .dark ? 0.30 : 0.80)
        case .tinted(let c): c.opacity(scheme == .dark ? 0.45 : 0.35)
        }
    }

    func body(content: Content) -> some View {
        if #available(macOS 26, *), !opaque {
            content.contrasting(in: shape).glassEffect(.regular.tint(tint), in: shape)
        } else {
            content
                .contrasting(in: shape)
                .background(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.clear), in: shape)
                .background(opaque ? AnyShapeStyle(Theme.tabBed) : AnyShapeStyle(.regularMaterial), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 0.5).allowsHitTesting(false))
        }
    }
}

/// A round or pill button of symbols, bare: its bubble is drawn by whoever
/// groups it with others.
struct GlassButton: View {
    let symbol: String
    let help: String
    var count: Int = 0
    /// The count is of what waits for the user.
    var urgent = false
    var tint: Color? = nil
    var size: CGFloat = Glass.bar
    let action: () -> Void
    @State private var hovering = false
    @State private var presses = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button { presses += 1; action() } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .symbolEffect(.bounce, value: presses)
                .symbolEffect(.bounce, value: count)
                .foregroundStyle(tint ?? (hovering ? Color.primary : Color.primary.opacity(0.75)))
                .frame(width: size - 4, height: size - 4)
                // On the button's corner, so a count moves nothing beside it.
                .overlay(alignment: .topTrailing) {
                    if count > 0 { badge }
                }
                .animation(Theme.Spring.snappy, value: count)
            .glassFill(false, hovering: hovering)
            .padding(2)
            .contentShape(Capsule())
        }
        .buttonStyle(.pressIcon)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(count > 0 ? "\(help), \(count)" : help)
    }

    private var badge: some View {
        Text("\(count)")
            .font(.system(size: size * 0.27, weight: .bold))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(count)))
            .foregroundStyle(urgent || scheme == .dark ? Color.black : .white)
            .padding(.horizontal, size * 0.1)
            .frame(minWidth: size * 0.4, minHeight: size * 0.4)
            .background(urgent ? Glass.attention : scheme == .dark ? Color.white : .black, in: Capsule())
            .fixedSize()
            .transition(.scale.combined(with: .opacity))
    }
}
