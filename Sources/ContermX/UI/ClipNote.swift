import SwiftUI

/// Says that a copy or a paste happened: a chip that pops up out of the pane
/// for a copy and drops into it for a paste, with a flash of the pane's edge.
struct ClipNote: View {
    @ObservedObject var pane: Pane
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown: Pane.Clip?
    @State private var flash = 0.0

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: Theme.paneCorner, style: .continuous)
                .strokeBorder(.white.opacity(flash), lineWidth: 1.5)
            if let shown {
                Chip(clip: shown)
                    .id(shown.at)
                    .padding(.bottom, 14)
                    .transition(still ? .opacity : shown.pasted ? Self.into : Self.outOf)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onChange(of: pane.clip) { _, clip in
            guard let clip else { withAnimation(Theme.Spring.snappy) { shown = nil }; return }
            withAnimation(still ? .default : Theme.Spring.bouncy) { shown = clip }
            guard clip.symbol == nil else { return }
            flash = 0.55
            withAnimation(.easeOut(duration: 0.55)) { flash = 0 }
        }
        .task(id: shown?.at) {
            guard let shown, !shown.stays,
                  (try? await Task.sleep(for: .seconds(shown.failed ? 6 : 1.1))) != nil else { return }
            withAnimation(Theme.Spring.snappy) { self.shown = nil }
        }
    }

    private static let outOf = AnyTransition.asymmetric(
        insertion: .offset(y: 22).combined(with: .scale(scale: 0.6)).combined(with: .opacity),
        removal: .offset(y: -10).combined(with: .opacity))
    private static let into = AnyTransition.asymmetric(
        insertion: .offset(y: -26).combined(with: .scale(scale: 1.15)).combined(with: .opacity),
        removal: .offset(y: 8).combined(with: .scale(scale: 0.7)).combined(with: .opacity))

    private struct Chip: View {
        let clip: Pane.Clip
        @State private var done = false

        var body: some View {
            PaneNote(text: clip.label) {
                Image(systemName: clip.symbol ?? (done ? "checkmark" : clip.pasted ? "doc.on.clipboard" : "doc.on.doc"))
                    .font(.system(size: Theme.ui(11), weight: .semibold))
                    .foregroundStyle(clip.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: Theme.ui(14))
            }
            .task {
                guard (try? await Task.sleep(for: .milliseconds(220))) != nil else { return }
                withAnimation { done = true }
            }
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
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
    /// For a small round button, which has to give more to show it.
    static var pressIcon: PressStyle { PressStyle(depth: 0.86) }
}
