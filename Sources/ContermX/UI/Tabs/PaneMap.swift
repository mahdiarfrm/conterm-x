import SwiftUI

/// Where the panes of a tab lie, for a picture of it.
@MainActor
enum PaneMap {
    /// Depth-first walk mirroring PaneTreeView's real layout: split the
    /// rect on the node's axis at its live fraction, with a hairline gap
    /// standing in for the divider. Fractions are clamped so a heavily
    /// lopsided split still shows both tiles.
    static func tiles(_ node: PaneNode, in rect: CGRect, gap: CGFloat) -> [(pane: Pane, rect: CGRect)] {
        var tiles: [(pane: Pane, rect: CGRect)] = []
        collect(node, in: rect, gap: gap, into: &tiles)
        return tiles
    }

    /// What the tab shows: only the pane that fills it, if one does.
    static func shown(_ tree: PaneTree, in rect: CGRect, gap: CGFloat) -> [(pane: Pane, rect: CGRect)] {
        guard let id = tree.zoomed, let node = tree.root.findLeaf(of: id) else { return tiles(tree.root, in: rect, gap: gap) }
        return tiles(node, in: rect, gap: gap)
    }

    private static func collect(_ node: PaneNode, in rect: CGRect, gap: CGFloat,
                                into tiles: inout [(pane: Pane, rect: CGRect)]) {
        switch node.kind {
        case .leaf(let pane):
            tiles.append((pane, rect))
        case .split(let axis, let first, let second):
            let f = CGFloat(max(0.18, min(0.82, node.firstFraction)))
            switch axis {
            case .horizontal:
                let usable = max(0, rect.width - gap)
                let firstRect = CGRect(x: rect.minX, y: rect.minY,
                                       width: usable * f, height: rect.height)
                let secondRect = CGRect(x: firstRect.maxX + gap, y: rect.minY,
                                        width: usable * (1 - f), height: rect.height)
                collect(first, in: firstRect, gap: gap, into: &tiles)
                collect(second, in: secondRect, gap: gap, into: &tiles)
            case .vertical:
                let usable = max(0, rect.height - gap)
                let firstRect = CGRect(x: rect.minX, y: rect.minY,
                                       width: rect.width, height: usable * f)
                let secondRect = CGRect(x: rect.minX, y: firstRect.maxY + gap,
                                        width: rect.width, height: usable * (1 - f))
                collect(first, in: firstRect, gap: gap, into: &tiles)
                collect(second, in: secondRect, gap: gap, into: &tiles)
            }
        }
    }
}
