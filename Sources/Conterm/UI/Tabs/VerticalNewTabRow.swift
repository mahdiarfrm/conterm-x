import SwiftUI

/// Full-width "New tab" row for the vertical sidebar. The entire row is
/// one click target, matching the full-width tab cards above it.
struct VerticalNewTabRow: View {
    /// #F1D500, the new-tab disc's signature yellow.
    static let discYellow = Color(red: 0.945, green: 0.835, blue: 0.0)

    var action: () -> Void
    @EnvironmentObject private var prefs: Preferences
    @State private var hovering = false

    /// The disc's accent (`newTabAccent`):
    /// the row's plus disc lights in the chosen color; mono keeps glass.
    private var colored: Bool { prefs.newTabAccent.isColored }
    private var discColor: Color { prefs.newTabAccent.fill ?? Self.discYellow }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.ui(8)) {
                Image(systemName: "plus")
                    .font(.system(size: Theme.ui(11), weight: .bold, design: .rounded))
                    .foregroundStyle(colored
                        ? Color.black
                        : (hovering ? Theme.textPrimary : Theme.textSecondary))
                    .frame(width: Theme.ui(22), height: Theme.ui(22))
                    .background(
                        Circle().fill(colored
                            ? discColor.opacity(hovering ? 1.0 : 0.92)
                            : (hovering ? Color.white.opacity(0.10) : .clear))
                    )
                    .overlay(
                        Circle().strokeBorder(
                            colored
                                ? (hovering ? Color.white.opacity(0.45) : Color.black.opacity(0.18))
                                : (hovering ? Color.white.opacity(0.35) : Theme.stroke),
                            lineWidth: 0.5)
                    )
                Text("New tab")
                    .font(.system(size: Theme.ui(12), weight: .medium, design: .rounded))
                    .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.ui(4))
            .padding(.horizontal, Theme.ui(6))
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? Color.white.opacity(0.06) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.Spring.snappy, value: hovering)
    }
}

/// Compact "new group" affordance beside the New-tab row (vertical
/// sidebar). Click: the current tab becomes a fresh group and the
/// rename/color editor opens. Drop a tab row on it: the dragged tab
/// becomes a fresh group, named automatically.
struct NewGroupButton: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var tabGroups: TabGroupStore
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        Button {
            guard let tab = state.selectedTab else { return }
            let g = tabGroups.create()
            withAnimation(Theme.Spring.soft) { tabGroups.assign(tab, to: g.id) }
            state.beginRenameGroup(g.id)
        } label: {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: Theme.ui(10.5), weight: .semibold))
                .foregroundStyle(hovering || targeted ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: Theme.ui(24), height: Theme.ui(24))
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hovering || targeted ? Color.white.opacity(0.10) : .clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            targeted ? Theme.highlight
                                     : (hovering ? Color.white.opacity(0.35) : Theme.stroke),
                            lineWidth: targeted ? 1.5 : 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay(TabDropCatcher(
            onTargeted: { targeted = $0 },
            onDropTab: { id in
                guard let tab = state.tabs.first(where: { $0.id == id }) else { return }
                let g = tabGroups.create()
                withAnimation(Theme.Spring.soft) { tabGroups.assign(tab, to: g.id) }
            }))
        .help("New group from current tab — or drop a tab here")
        .animation(Theme.Spring.snappy, value: hovering)
        .animation(Theme.Spring.snappy, value: targeted)
    }
}
