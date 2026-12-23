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
}
