import SwiftUI

/// Order and visibility of the ⌘K commands. The order is the user's own
/// picks, then every command they haven't moved, so a new release's commands
/// appear without rearranging.
struct PalettePage: View {
    @EnvironmentObject private var prefs: Preferences

    private typealias Item = (id: String, title: String, icon: String)

    var body: some View {
        let items = order
        Form {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item, at: index, last: items.count - 1)
                }
            } header: {
                Text("Commands in ⌘K")
            } footer: {
                HStack {
                    Text("Hidden commands keep their shortcuts.")
                    Spacer()
                    Button("Show all") { prefs.hiddenPaletteCommands = [] }
                        .disabled(prefs.hiddenPaletteCommands.isEmpty)
                    Button("Reset order") { prefs.paletteCommandOrder = [] }
                        .disabled(prefs.paletteCommandOrder.isEmpty)
                }
            }
        }
    }

    private func row(_ item: Item, at index: Int, last: Int) -> some View {
        let hidden = prefs.hiddenPaletteCommands.contains(item.id)
        return HStack(spacing: 10) {
            icon(item.icon).frame(width: 18)
            Text(item.title).foregroundStyle(hidden ? .secondary : .primary)
            Spacer()
            ControlGroup {
                Button("Move up", systemImage: "chevron.up") { move(item.id, by: -1) }
                    .disabled(index == 0)
                Button("Move down", systemImage: "chevron.down") { move(item.id, by: 1) }
                    .disabled(index == last)
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .fixedSize()
            Toggle("Show \(item.title)", isOn: Binding(get: { !hidden }, set: { show(item.id, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    @ViewBuilder
    private func icon(_ name: String) -> some View {
        switch name {
        case RobotGlyph.iconName:    RobotGlyph(color: .secondary, size: 14)
        case TerraformMark.iconName: TerraformGlyph(color: .secondary, size: 13)
        default: Image(systemName: name).foregroundStyle(.secondary)
        }
    }

    private var order: [Item] {
        let all = CommandPalette.catalog
        let picked = prefs.paletteCommandOrder.compactMap { id in all.first { $0.id == id } }
        let ids = Set(picked.map(\.id))
        return picked + all.filter { !ids.contains($0.id) }
    }

    private func move(_ id: String, by delta: Int) {
        var ids = order.map(\.id)
        guard let from = ids.firstIndex(of: id), ids.indices.contains(from + delta) else { return }
        ids.swapAt(from, from + delta)
        prefs.paletteCommandOrder = ids
    }

    private func show(_ id: String, _ on: Bool) {
        if on { prefs.hiddenPaletteCommands.remove(id) } else { prefs.hiddenPaletteCommands.insert(id) }
    }
}
