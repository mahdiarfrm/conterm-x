import AppKit
import CxCore
import SwiftUI
import Testing
@testable import ContermX

/// What lies over a pane.
@MainActor @Suite struct PaneChromeTests {
    init() { _ = NSApplication.shared }

    private struct Placed: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    /// It covers the whole pane, so a click that it keeps is lost to the pane.
    @Test func onlyTheChipsTakeThePointer() throws {
        let size = NSRect(x: 0, y: 0, width: 500, height: 400), reach = PaneChrome.Reach(), prefs = Preferences()
        prefs.showPaneTitleBar = true
        let window = NSWindow(contentRect: size, styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: size), below = NSView(frame: size)
        let chrome = PaneChromeHost(rootView: PaneChrome(pane: Pane(), prefs: prefs, isActive: true, isAlone: false, isZoomed: false, isHovered: false,
                                                         index: 1, dropTargeted: false, reach: reach, recomputeAgentPhase: {}))
        chrome.safeAreaRegions = []
        chrome.frame = size
        content.addSubview(below)
        content.addSubview(chrome)
        // It gets the window's state from the view it is in.
        let state = AppState(prefs: prefs, ghostty: nil, showLaunchOverlay: false)
        let outer = NSHostingView(rootView: Placed(view: content).environmentObject(state))
        outer.safeAreaRegions = []
        window.contentView = outer
        let end = Date() + 3
        while reach.row.isEmpty, Date() < end { RunLoop.main.run(until: Date() + 0.02) }
        // In the middle at the top, in the strip that a pane leaves free.
        #expect(!reach.row.isEmpty && reach.row.width < 300 && reach.row.maxY <= CGFloat(Glass.paneTop) && abs(reach.row.midX - 250) < 2)
        func hit(_ x: Double, _ fromTop: Double) -> NSView? { content.hitTest(NSPoint(x: x, y: 400 - fromTop)) }
        #expect(hit(reach.row.midX, reach.row.midY)?.isDescendant(of: chrome) == true)
        for (x, y) in [(20, Double(reach.row.midY)), (480, reach.row.midY), (250, CGFloat(Glass.paneTop) + 14), (250, 200), (20, 390)] as [(Double, Double)] {
            #expect(hit(x, y) === below, "\(x), \(y)")
        }
    }
}
