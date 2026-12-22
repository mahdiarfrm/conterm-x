import SwiftUI

/// "Drop a tab here" target: rings the wrapped view in the target's
/// accent while a tab drag hovers it, and resolves the dragged tab's id
/// on release. Only `TabDrag`'s private type triggers it — foreign drags
/// (text, files) pass through untouched. The drop itself is handled by
/// the AppKit `TabDropCatcher` overlay (see its note on why not `.onDrop`).
struct TabDropTarget: ViewModifier {
    let accent: Color
    let corner: CGFloat
    let onTab: @MainActor (UUID) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay(TabDropCatcher(
                onTargeted: { targeted = $0 },
                onDropTab: onTab))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(accent, lineWidth: 1.5)
                    .opacity(targeted ? 0.9 : 0)
                    .allowsHitTesting(false)
            )
            .animation(Theme.Spring.snappy, value: targeted)
    }
}
