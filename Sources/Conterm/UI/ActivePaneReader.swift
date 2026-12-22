import SwiftUI

/// Renders content against the live focused pane, observing all three
/// layers of identity: the selected tab (AppState), that tab's focused
/// pane (PaneTree.activePaneID), and the pane's own published state.
/// Anything that reads the active pane through AppState alone goes
/// stale the moment focus moves between panes — AppState doesn't
/// republish for intra-tab focus changes.
struct ActivePaneReader<Content: View>: View {
    @EnvironmentObject private var state: AppState
    @ViewBuilder var content: (Pane?) -> Content

    var body: some View {
        if let tree = state.selectedTab?.paneTree {
            TreeLayer(tree: tree, content: content)
        } else {
            content(nil)
        }
    }

    private struct TreeLayer: View {
        @ObservedObject var tree: PaneTree
        let content: (Pane?) -> Content
        var body: some View {
            if let pane = tree.activePane {
                PaneLayer(pane: pane, content: content)
            } else {
                content(nil)
            }
        }
    }

    private struct PaneLayer: View {
        @ObservedObject var pane: Pane
        let content: (Pane?) -> Content
        var body: some View { content(pane) }
    }
}
