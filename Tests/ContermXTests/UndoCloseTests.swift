import Foundation
import Testing
@testable import ContermX

@MainActor
@Suite struct UndoCloseTests {
    /// The tree in words: "(a|b)" side by side, "(a/b)" stacked.
    private func shape(_ node: PaneNode, _ names: [UUID: String]) -> String {
        switch node.kind {
        case .leaf(let p): names[p.id] ?? "?"
        case .split(let axis, let a, let b):
            "(\(shape(a, names))\(axis == .horizontal ? "|" : "/")\(node.firstFraction)\(shape(b, names)))"
        }
    }

    /// a | (b / c), with sizes of their own.
    private func three() -> (tree: PaneTree, panes: [Pane], names: [UUID: String]) {
        let tree = PaneTree(), a = tree.activePane!
        tree.split(axis: .horizontal, firstFraction: 0.3)
        let b = tree.activePane!
        tree.split(axis: .vertical, firstFraction: 0.7)
        let c = tree.activePane!
        return (tree, [a, b, c], [a.id: "a", b.id: "b", c.id: "c"])
    }

    @Test func eachPaneGoesBackWhereItWas() throws {
        for i in 0..<3 {
            let (tree, panes, names) = three()
            let before = shape(tree.root, names)
            let place = try #require(tree.place(of: panes[i].id))
            #expect(tree.closePane(id: panes[i].id))
            #expect(shape(tree.root, names) != before)
            #expect(tree.putBack(panes[i], at: place))
            #expect(shape(tree.root, names) == before)
            #expect(tree.activePaneID == panes[i].id)
        }
    }

    @Test func severalComeBackLastFirst() throws {
        for order in [[0, 1], [1, 0], [1, 2], [2, 1], [0, 2], [2, 0]] {
            let (tree, panes, names) = three()
            let before = shape(tree.root, names)
            var closed: [(Pane, PaneTree.Place)] = []
            for i in order {
                closed.append((panes[i], try #require(tree.place(of: panes[i].id))))
                tree.closePane(id: panes[i].id)
            }
            for (pane, place) in closed.reversed() { #expect(tree.putBack(pane, at: place)) }
            #expect(shape(tree.root, names) == before, "\(order)")
        }
    }

    @Test func aSplitMadeSinceStays() throws {
        let (tree, panes, names) = three()
        let place = try #require(tree.place(of: panes[0].id))
        tree.closePane(id: panes[0].id)
        tree.focus(panes[2])
        tree.split(axis: .horizontal)
        #expect(tree.putBack(panes[0], at: place))
        #expect(shape(tree.root, names) == "(a|0.3(b/0.7(c|0.5?)))")
    }

    @Test func aPlaceThatIsGoneIsRefused() throws {
        let (tree, panes, _) = three()
        let place = try #require(tree.place(of: panes[1].id))
        #expect(!PaneTree().putBack(panes[1], at: place))
        #expect(tree.place(of: UUID()) == nil)
    }

    @Test func aReopenedTabKeepsNameAndPanes() {
        let tab = Tab(indexLabel: "Terminal 3", customTitle: "api")
        tab.paneTree.split(axis: .vertical)
        let again = Tab(reopening: tab)
        #expect(again.id != tab.id && again.title == "api" && again.customTitle && again.indexLabel == "Terminal 3")
        #expect(again.paneTree !== tab.paneTree)
        #expect(again.paneTree.root.leaves().map(\.id) == tab.paneTree.root.leaves().map(\.id))
        #expect(again.paneTree.activePaneID == tab.paneTree.activePaneID)
    }

    // MARK: - The shells

    private final class Ended { var ids: [UUID] = [] }

    @Test func shellsEndOnceTheTimeIsUp() async throws {
        let ended = Ended(), closes = UndoClose(life: 0.05) { ended.ids.append($0) }
        let tab = Tab()
        tab.paneTree.split(axis: .horizontal)
        let ids = tab.paneTree.root.leaves().map(\.id)
        closes.keep(.tab(tab, index: 0))
        #expect(ended.ids.isEmpty && ids.allSatisfy { UndoClose.waiting[$0] != nil })
        for _ in 0..<100 where ended.ids.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ended.ids == ids && closes.closed.isEmpty && ids.allSatisfy { UndoClose.waiting[$0] == nil })
        #expect(closes.takeLast() == nil)
    }

    @Test func aShellTakenBackIsNotEnded() async throws {
        let ended = Ended(), closes = UndoClose(life: 0.05) { ended.ids.append($0) }
        let kept = Tab(), lost = Tab()
        closes.keep(.tab(lost, index: 0))
        closes.keep(.tab(kept, index: 1))
        let back = try #require(closes.takeLast())
        #expect(back.panes.map(\.id) == kept.paneTree.root.leaves().map(\.id))
        for _ in 0..<100 where ended.ids.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(80))
        #expect(ended.ids == lost.paneTree.root.leaves().map(\.id))
    }

    @Test func flushEndsAllAtOnceAndOnlyOnce() async throws {
        let ended = Ended(), closes = UndoClose(life: 0.05) { ended.ids.append($0) }
        closes.keep(.tab(Tab(), index: 0))
        closes.keep(.tab(Tab(), index: 0))
        closes.flush()
        #expect(ended.ids.count == 2 && closes.closed.isEmpty)
        try await Task.sleep(for: .milliseconds(150))
        #expect(ended.ids.count == 2)
    }
}
