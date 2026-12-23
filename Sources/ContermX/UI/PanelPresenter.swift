import SwiftUI

/// Presents something that floats over the window: a drop swells into place,
/// collapses when dismissed, and is unmounted once gone. Without Metal it
/// comes and goes with a short scale and fade.
///
/// The panel is mounted from the first frame, so a text field inside it can
/// take focus at once and no keystroke is lost. On the way out it is
/// disabled, which makes a field give up first responder instead of holding
/// it for a view that is leaving.
struct PanelPresenter<Item: Equatable, Panel: View>: View {
    let item: Item?
    var alignment: Alignment = .center
    var insets = PanelInsets.centred
    /// Scrim behind the panel; a click on it dismisses. Zero still takes the
    /// click. Nil lays nothing over the window, so what is under the panel
    /// stays usable.
    var dim: Double? = 0.12
    var calm = true
    let onDismiss: () -> Void
    @ViewBuilder let panel: (Item) -> Panel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Item?
    @State private var open = false
    /// Bumped on every open and close, so a deferred step can't act on a
    /// later one.
    @State private var generation = 0
    /// One presentation. Reopening during the way out gets a fresh panel
    /// instead of the leaving one.
    @State private var session = 0

    var body: some View {
        Group {
            if let shown {
                ZStack(alignment: alignment) {
                    if let dim {
                        Color.black.opacity(dim)
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .onTapGesture(perform: onDismiss)
                            .opacity(open ? 1 : 0)
                    }
                    panel(shown)
                        .id(session)
                        .disabled(item == nil)
                        .padding(insets)
                        .environment(\.panelDrop, PanelDrop(open: open, dim: dim ?? 0, calm: calm))
                        .scaleEffect(open || reduceMotion || LiquidDrop.isAvailable ? 1 : 0.96, anchor: anchor)
                        .opacity(open || LiquidDrop.isAvailable ? 1 : 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .animation(reduceMotion ? nil : open ? Theme.Spring.crisp : .easeOut(duration: 0.12),
                           value: open)
            }
        }
        .onAppear { if let item { present(item) } }
        .onChange(of: item) { _, new in
            if let new { present(new) } else { dismiss() }
        }
    }

    private var anchor: UnitPoint {
        switch alignment {
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .top: .top
        default: .center
        }
    }

    private func present(_ new: Item) {
        generation += 1
        let gen = generation
        shown = new
        guard !open else { return }
        session += 1
        // Mounted closed for one frame, so there is a state to open from.
        DispatchQueue.main.async {
            if gen == generation { open = true }
        }
    }

    private func dismiss() {
        generation += 1
        let gen = generation
        open = false
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.05 : LiquidDrop.isAvailable ? 0.3 : 0.14)) {
            if gen == generation { shown = nil }
        }
    }
}

/// The margins panels keep from the window's edges.
enum PanelInsets {
    /// Equal top and bottom, so the centre is the window's.
    static let centred = EdgeInsets(top: 44, leading: 0, bottom: 44, trailing: 0)
    /// Under the right end of the bar and a gap inside the pane there, one
    /// inset for all that drop from it.
    static let popover = EdgeInsets(top: 54 + Glass.gap, leading: 0, bottom: 24,
                                    trailing: 2 * Glass.gap)
    /// Over the sidebar's bottom row, where its bell is.
    static let sidebarPopover = EdgeInsets(top: 0, leading: 16, bottom: 52, trailing: 0)
}
