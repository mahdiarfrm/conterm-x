import CxCore
import SwiftUI

/// The way to what a block shows. Each step of it can be gone to, and the last
/// one, where one is, can be typed over. `hidden`: how many of the first are in
/// a menu.
struct PlaceTrail: View {
    let place: BlockView.Place, hidden: Int
    let call: (BlockView.Call) -> Void
    let type: () -> Void

    var body: some View {
        HStack(spacing: Theme.ui(3)) {
            if hidden > 0 {
                Menu {
                    // The nearest first, as in the title of a window.
                    ForEach(Array(place.trail.prefix(hidden).enumerated().reversed()), id: \.offset) { s in
                        Button(s.element.title, systemImage: "folder") { call(s.element.call) }
                    }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(PlaceStep()).menuIndicator(.hidden).fixedSize()
                    .help("The folders around it").accessibilityLabel("The folders around it")
                chevron
            }
            ForEach(Array(place.trail.enumerated().dropFirst(hidden)), id: \.offset) { i, s in
                if i > hidden { chevron }
                if i < place.trail.count - 1 {
                    Button(s.title) { call(s.call) }.buttonStyle(PlaceStep()).fixedSize()
                } else if place.call != nil {
                    Button(s.title, action: type).buttonStyle(PlaceStep(isLast: true))
                        .help("Type where to go (⇧⌘G)").accessibilityHint("Lets you type where to go")
                } else { Text(s.title).fontWeight(.medium) }
            }
        }
        .lineLimit(1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.compact.right").font(.system(size: Theme.ui(9))).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

private struct PlaceStep: ButtonStyle {
    var isLast = false
    @State private var isOver = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(isLast ? .medium : .regular)
            .foregroundStyle(isLast || isOver ? .primary : .secondary)
            .padding(.horizontal, Theme.ui(4)).padding(.vertical, Theme.ui(2))
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : isOver ? 0.09 : 0), in: RoundedRectangle(cornerRadius: Theme.ui(5), style: .continuous))
            .contentShape(Rectangle())
            .onHover { isOver = $0 }
    }
}
