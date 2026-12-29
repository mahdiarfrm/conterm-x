import AppKit
import CxCore
import SwiftUI
import Testing
@testable import ContermX

/// The bar in a window of its own, off screen, given real mouse events.
@MainActor
@Suite struct GlassTabBarTests {
    private func bar(tabs: Int, width: CGFloat) -> (AppState, NSWindow) {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        while state.tabs.count < tabs { state.addTab() }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: width, height: 60),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: GlassTabBar()
            .environmentObject(state)
            .environmentObject(state.prefs)
            .environmentObject(TabGroupStore())
            .environmentObject(NotificationStore(system: false)))
        settle(window)
        return (state, window)
    }

    private func settle(_ window: NSWindow) {
        for _ in 0..<5 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func catchers(_ v: NSView) -> [ClickCatcher.CatcherView] {
        ((v as? ClickCatcher.CatcherView).map { [$0] } ?? []) + v.subviews.flatMap(catchers)
    }

    private func frames(_ window: NSWindow) -> [NSRect] {
        catchers(window.contentView!).map { $0.convert($0.bounds, to: nil) }.sorted { $0.minX < $1.minX }
    }

    @Test func pressingATabSelectsIt() throws {
        let (state, window) = bar(tabs: 3, width: 1100)
        let tabs = frames(window)
        try #require(tabs.count == 3)
        for i in [0, 2, 1] {
            let at = NSPoint(x: tabs[i].midX, y: tabs[i].midY)
            // Nothing in the glass may lie over the tab.
            let hit = try #require(window.contentView?.hitTest(at) as? ClickCatcher.CatcherView)
            hit.mouseDown(with: try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            #expect(state.selectedID == state.tabs[i].id)
        }
    }

    /// Names that become known later, and one after the other, still get their room.
    @Test func tabsGrowWithTheirNames() throws {
        let (state, window) = bar(tabs: 4, width: 1400)
        state.prefs.fitTabsToTitles = true
        settle(window)
        let names = ["Fix the build", "Deploy the site", "Write the tests", "Look into the logs"]
        for (tab, name) in zip(state.tabs, names) {
            let pane = try #require(tab.paneTree.activePane)
            pane.cwd = "/tmp/work"
            state.agent(in: pane, Cx.Agent(tool: "claude", phase: .working), title: "◐ " + name, isNews: false)
        }
        settle(window)
        let widths = frames(window).map(\.width), ideal = state.tabs.map(TabBubble.idealWidth)
        #expect(ideal.allSatisfy { $0 > 150 })
        #expect(zip(widths, ideal).allSatisfy { abs($0 - $1) < 2 }, "\(widths) for \(ideal)")
        // One changes alone.
        state.tabs[2].paneTree.activePane?.agentTopic = "Write all of the tests"
        settle(window)
        #expect(abs(frames(window)[2].width - TabBubble.idealWidth(state.tabs[2])) < 2)
    }

    @Test(arguments: [2, 8, 30])
    func tabsStayClearOfTheLightsAndTheActions(count: Int) throws {
        let (_, window) = bar(tabs: count, width: 900)
        let tabs = frames(window)
        try #require(!tabs.isEmpty)
        for (a, b) in zip(tabs, tabs.dropFirst()) { #expect(b.minX >= a.maxX) }
        #expect(window.frame.width == 900)
        if count < 30 { #expect(tabs[0].minX > 80 && tabs.last!.maxX < 900 - 2 * Glass.bar) }
    }
}
