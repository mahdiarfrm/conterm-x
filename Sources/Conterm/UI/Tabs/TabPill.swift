import SwiftUI

/// A tab in the vertical layout's sidebar: a card with a map of its panes, its
/// title and where it is. The selection is drawn by TabBar, under the cards.
struct TabPill: View {
    @ObservedObject var tab: Tab
    let index: Int
    let isSelected: Bool
    var onSelect: () -> Void
    var onClose: () -> Void
    var onBeginRename: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            PaneMapThumb(tree: tab.paneTree, isSelected: isSelected, agentPhase: tab.agentPhase)
            VStack(alignment: .leading, spacing: Theme.ui(1.5)) {
                Text(tab.title.isEmpty ? "shell" : tab.title)
                    .font(.system(size: Theme.ui(13), weight: isSelected ? .semibold : .regular, design: .rounded))
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                SidebarTabMeta(tree: tab.paneTree, isSelected: isSelected)
            }
            Spacer(minLength: 0)
            badge
            Image(systemName: "xmark")
                .font(.system(size: Theme.ui(9), weight: .bold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: hovering ? 18 : 0)
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, Theme.ui(12))
        .padding(.vertical, Theme.ui(6))
        .background(
            RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous)
                .fill(Theme.selectionFill)
                .opacity(hovering && !isSelected ? 1 : 0)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous))
        // Selects on the press itself; the trailing zone is the X, which the
        // catcher covers.
        .overlay {
            ClickCatcher(onSingle: onSelect, onDouble: {},
                         trailingZoneWidth: hovering ? 24 : 0, onTrailingClick: onClose,
                         dragPayload: TabDrag.payload(for: tab.id), dragCornerRadius: Theme.pillCorner)
        }
        .contextMenu {
            Button("Rename…") { onBeginRename() }
            Button("Close Tab") { onClose() }
            Divider()
            TabGroupMenu(tab: tab)
        }
        // A nudge, not a scale: rows growing in a tight list read as jitter.
        .offset(x: hovering && !isSelected ? 3 : 0)
        .onHover { hovering = $0 }
        .animation(Theme.Spring.snappy, value: hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TabName(tab).full)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
        .accessibilityAction(named: "Close") { onClose() }
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    @ViewBuilder
    private var badge: some View {
        if index <= 9 {
            Text("⌘\(index)")
                .font(.system(size: Theme.ui(9.5), weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.ui(5)).padding(.vertical, Theme.ui(2))
                .background(Capsule().fill(Theme.selectionFill))
                .opacity(hovering || isSelected ? 1 : 0)
        }
    }
}
