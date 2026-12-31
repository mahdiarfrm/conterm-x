import SwiftUI

/// In the corner of a pane that fills its tab, for as long as it does: the tab's
/// panes in small, this one lit. The others are out of sight, so one that needs
/// the user says so here. A click brings them back.
struct ZoomChip: View {
    @ObservedObject var tree: PaneTree
    /// The strip at the pane's top is free for it.
    let hasRoom: Bool
    let act: () -> Void

    private var others: Int { tree.root.leaves().count - 1 }

    var body: some View {
        Button(action: act) {
            HStack(spacing: Theme.ui(7)) {
                PaneFigure(tree: tree, size: CGSize(width: Theme.ui(21), height: Theme.ui(14)))
                if hasRoom { Text("Zoomed").font(.system(size: Theme.ui(12), weight: .medium)).fixedSize() }
            }
            .padding(.horizontal, Theme.ui(hasRoom ? 11 : 8))
            .frame(height: Glass.chip)
            .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .paneChip()
        .help("\(others == 1 ? "Another pane is" : "\(others) other panes are") behind this one. Show all (⇧⌘↩)")
        .accessibilityLabel("Zoomed, \(others) more")
        .accessibilityHint("Shows all panes of the tab")
    }
}

/// The panes of a tab where they lie, the one that fills it lit.
private struct PaneFigure: View {
    @ObservedObject var tree: PaneTree
    let size: CGSize

    var body: some View {
        let tiles = PaneMap.tiles(tree.root, in: CGRect(origin: .zero, size: size), gap: Theme.ui(1.5))
        ZStack(alignment: .topLeading) {
            ForEach(tiles, id: \.pane.id) { t in
                Tile(pane: t.pane, isLit: t.pane.id == tree.zoomed)
                    .frame(width: t.rect.width, height: t.rect.height)
                    .offset(x: t.rect.minX, y: t.rect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private struct Tile: View {
        @ObservedObject var pane: Pane
        let isLit: Bool
        var body: some View {
            RoundedRectangle(cornerRadius: Theme.ui(2), style: .continuous)
                .fill(!isLit && pane.agent.phase == .attention && !pane.isCutOff ? Glass.attention : Color.primary.opacity(isLit ? 1 : 0.3))
        }
    }
}
