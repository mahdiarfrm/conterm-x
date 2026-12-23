import CoreGraphics
import Foundation
import Testing
@testable import ContermX

@MainActor
@Suite struct ZoomTests {
    private func split() -> (tree: PaneTree, a: Pane, b: Pane) {
        let tree = PaneTree(), a = tree.activePane!
        tree.split(axis: .horizontal)
        return (tree, a, tree.activePane!)
    }

    @Test func aPaneAloneHasNothingToZoom() {
        let tree = PaneTree()
        #expect(!tree.setZoom(tree.activePaneID))
        #expect(tree.zoomed == nil)
    }

    @Test func nilTogglesAndAValueSets() {
        let (tree, a, _) = split()
        #expect(tree.setZoom(a.id))
        #expect(tree.zoomed == a.id && tree.activePaneID == a.id)
        #expect(!tree.setZoom(a.id, on: true))
        #expect(tree.setZoom(a.id))
        #expect(tree.zoomed == nil)
        #expect(!tree.setZoom(a.id, on: false))
        #expect(!tree.setZoom(UUID(), on: true))
    }

    @Test func anotherPaneTakesTheZoomOver() {
        let (tree, a, b) = split()
        tree.setZoom(a.id)
        #expect(tree.setZoom(b.id, on: true))
        #expect(tree.zoomed == b.id)
    }

    @Test func focusSplitAndCloseLeaveIt() {
        let (tree, a, b) = split()
        tree.setZoom(b.id)
        tree.focus(b)
        #expect(tree.zoomed == b.id)
        tree.focus(a)
        #expect(tree.zoomed == nil)
        tree.setZoom(a.id)
        tree.split(axis: .vertical)
        #expect(tree.zoomed == nil)
        tree.setZoom(tree.activePaneID)
        #expect(tree.closePane(id: b.id))
        #expect(tree.zoomed == nil)
    }

    @Test func aPaneAnAgentOpensDoesNotEndIt() {
        let (tree, a, b) = split()
        tree.setZoom(a.id)
        #expect(tree.insert(Pane(), beside: b.id, axis: .vertical))
        #expect(tree.zoomed == a.id)
    }

    @Test func theOverviewShowsOnlyWhatTheTabShows() {
        let (tree, a, _) = split()
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(PaneMapThumb.shown(tree, in: rect, gap: 2).count == 2)
        tree.setZoom(a.id)
        let tiles = PaneMapThumb.shown(tree, in: rect, gap: 2)
        #expect(tiles.count == 1 && tiles[0].pane === a && tiles[0].rect == rect)
    }

    /// a | b over c, by hand: left half one pane, right half two.
    private func three() -> (tree: PaneTree, a: Pane, b: Pane, c: Pane) {
        let a = Pane(), b = Pane(), c = Pane()
        let right = PaneNode(kind: .split(axis: .vertical, first: PaneNode(kind: .leaf(b)), second: PaneNode(kind: .leaf(c))))
        right.firstFraction = 0.7
        return (PaneTree(root: PaneNode(kind: .split(axis: .horizontal, first: PaneNode(kind: .leaf(a)), second: right)), active: a.id), a, b, c)
    }

    @Test func findsThePaneBeside() {
        let (t, a, b, c) = three()
        #expect(t.neighbour(of: a.id, .right) == b.id)   // shares more of the edge
        #expect(t.neighbour(of: c.id, .left) == a.id && t.neighbour(of: c.id, .up) == b.id)
        #expect(t.neighbour(of: a.id, .left) == nil && t.neighbour(of: a.id, .down) == nil)
    }

    @Test func movesTheDividerThatWay() {
        let (t, a, b, _) = three()
        #expect(t.resize(a.id, .right, by: 0.1) && abs(t.root.firstFraction - 0.6) < 1e-9)
        #expect(t.resize(b.id, .left, by: 0.2) && abs(t.root.firstFraction - 0.4) < 1e-9)
        #expect(t.resize(b.id, .right, by: 0.1) && abs(t.root.firstFraction - 0.5) < 1e-9)
        #expect(!t.resize(a.id, .up))
        #expect(t.resize(b.id, .left, by: 0.9) && abs(t.root.firstFraction - 0.1) < 1e-9)
        #expect(!t.resize(b.id, .left))
    }

    @Test func panesTradePlaces() {
        let (t, a, b, c) = three()
        #expect(t.swap(a.id, c.id))
        #expect(t.root.leaves().map(\.id) == [c.id, b.id, a.id])
        #expect(!t.swap(a.id, a.id))
    }
}
