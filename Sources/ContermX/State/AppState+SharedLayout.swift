import AppKit
import CxCore
import SwiftUI

/// The layout as every window of a session shares it, on this Mac or another:
/// what others changed arrives here one change at a time, and is carried out.
extension AppState {
    func regroup(_ r: Cx.Regroup, in store: TabGroupStore = .shared) {
        guard !settledRegroups.contains(r.id) else { return }
        settledRegroups.append(r.id)
        withAnimation(Theme.Spring.snappy) {
            let group = store.take(r)
            for t in tabs where t.paneTree.root.leaves().contains(where: { r.panes?.contains($0.id.uuidString) == true }) {
                store.assign(t, to: group)
            }
        }
        CxServer.layoutChanged()
    }

    /// Takes over a change the server told of. After a gap it asks for what is
    /// missing: changes only make sense in their order.
    func take(_ c: LayoutChange) {
        guard c.revision > layoutRevision else { return }
        if c.by == windowID, c.revision == layoutRevision + 1 { layoutRevision = c.revision; return }
        guard c.revision == layoutRevision + 1 else {
            SessionStore.forgetSent(sessionID.uuidString)
            return CxServer.layoutChanged()
        }
        carryOut(c)
    }

    /// All that the server says this window lacks to be at `number`. If it has
    /// come further since, by the changes themselves, there is nothing to do.
    func take(_ all: [LayoutChange], upTo number: UInt64? = nil) {
        let before = layoutRevision
        for c in all where c.revision > before { carryOut(c) }
        layoutRevision = max(layoutRevision, number ?? 0)
    }

    func carryOut(_ c: LayoutChange) {
        layoutRevision = c.revision
        let id = c.pane.flatMap(UUID.init(uuidString:)), other = c.other.flatMap(UUID.init(uuidString:))
        let tab = id.flatMap { id in tabs.first { $0.paneTree.root.findLeaf(of: id) != nil } }
        switch c.kind {
        case .place: if let p = c.placement { adopt(p) }
        case .move: if let id { movePane(id, beside: other, down: c.axis == .vertical) }
        case .swap: if let id, let other { tab?.paneTree.swap(id, other) }
        case .resize:
            if let id, let d = c.direction.flatMap({ PaneTree.Direction(rawValue: $0.rawValue) }), let step = c.step {
                tab?.paneTree.resize(id, d, by: step)
            }
        case .remove: if let id, let tab { closePane(tab: tab, paneID: id, exited: true) }
        case .group: if let r = c.regroup { regroup(r) }
        case .arrange: if let t = c.tree { arrange(t, near: id) }
        case .divide: if let id, let other, let share = c.share { tab?.paneTree.divide(id, other, at: share) }
        case .title: if let tab { if let t = c.title { renameTab(tab, to: t) } else { tab.customTitle = false; tab.refreshTitleFromMetadata() } }
        case .order:
            if let tab, let to = c.index, let from = tabs.firstIndex(where: { $0 === tab }) {
                withAnimation(Theme.Spring.snappy) { tabs.insert(tabs.remove(at: from), at: min(max(to, 0), tabs.count)) }
            }
        case .name: sessionLabel = c.title
        case .other: break
        }
        CxServer.layoutChanged()
    }

    func arrange(_ outline: JSON, near id: UUID?) {
        let panes = Arrangement.Node.panes(outline: outline).compactMap(UUID.init(uuidString:))
        guard let tab = ([id].compactMap { $0 } + panes).lazy.compactMap({ id in self.tabs.first { $0.paneTree.root.findLeaf(of: id) != nil } }).first,
              let there = tab.paneTree.root.leaves().first?.id else { return }
        for p in panes where tab.paneTree.root.findLeaf(of: p) == nil { movePane(p, beside: there) }
        tab.paneTree.arrange(outline)
        refreshAfterRelayout(tab)
    }

    /// Shows a pane the server started for `cx`: a split beside its
    /// neighbour, or a tab. Neither selection nor focus moves, since the user
    /// may be typing.
    func adopt(_ p: Cx.Placement) {
        guard let id = UUID(uuidString: p.pane),
              !tabs.contains(where: { $0.paneTree.root.findLeaf(of: id) != nil }) else { return }
        let pane = Pane(id: id, type: p.type, host: p.host)
        pane.streams = p.streams ?? []
        pane.startingDir = p.cwd
        pane.cwd = p.cwd
        if let beside = p.beside.flatMap(UUID.init(uuidString:)),
           let tab = tabs.first(where: { $0.paneTree.root.findLeaf(of: beside) != nil }) {
            tab.paneTree.insert(pane, beside: beside, axis: p.axis == .vertical ? .vertical : .horizontal)
            Sounds.play(.paneAdd, at: tab.paneTree.index(of: id))
            refreshAfterRelayout(tab)
        } else {
            let inUse = Set(tabs.map(\.indexLabel))
            let n = (1...).first { !inUse.contains("Terminal \($0)") }!
            let tab = Tab(indexLabel: "Terminal \(n)", customTitle: nil)
            pane.surfaceContext = .tab
            let tree = PaneTree()
            tree.root = PaneNode(kind: .leaf(pane))
            tree.activePaneID = id
            tab.paneTree = tree
            withAnimation(Theme.Spring.crisp) { tabs.append(tab) }
            Sounds.play(.tabAdd, at: tabs.count - 1)
        }
        if awaited == id { awaited = nil; goTo(id) }
        CxServer.layoutChanged()
    }

    func refreshAfterRelayout(_ tab: Tab) {
        // After SwiftUI commits the tree restructure (one async hop)
        // and AppKit finishes the reparent layout pass (second hop),
        // refresh every surface in the tab. The old pane's
        // CAMetalLayer can read as blank post-reparent if libghostty's
        // renderer doesn't know to redraw — `refresh()` marks the
        // surface dirty so the renderer thread paints on next tick.
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                for p in tab.paneTree.root.leaves() {
                    p.controller?.refresh()
                }
            }
        }
    }
}
