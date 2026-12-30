import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// A tab in a window of its own: what each of the two windows does, and where
/// the free one goes and is remembered.
@MainActor @Suite struct TabWindowTests {
    /// Closing a tab asks the app for its windows.
    init() { _ = NSApplication.shared }

    private func window(tabs: Int) -> AppState {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        while state.tabs.count < tabs { state.addTab() }
        return state
    }

    private func moveOut(_ i: Int, of home: AppState) -> AppState {
        let tab = home.tabs[i]
        let free = AppState(prefs: home.prefs, ghostty: nil, showLaunchOverlay: false, showing: (tab, home))
        home.leaveBehind(tab)
        return free
    }

    @Test func theTabIsTheSameInBothAndKeepsItsPlace() {
        let home = window(tabs: 3), order = home.tabs.map(\.id)
        let free = moveOut(1, of: home)
        #expect(home.tabs.map(\.id) == order)
        #expect(free.tabs.count == 1 && free.tabs[0] === home.tabs[1])
        #expect(free.sessionID == home.sessionID && free.keeper === home)
        #expect(home.shower(of: home.tabs[1]) === free && home.shower(of: home.tabs[0]) === home)
        #expect(free.selectedTab === home.tabs[1])
        #expect(!home.canMoveOut(home.tabs[1]) && home.canMoveOut(home.tabs[0]) && !free.canMoveOut(free.tabs[0]))
        #expect(!window(tabs: 1).canMoveOut(home.tabs[0]))
    }

    @Test func theWindowGoesBackToTheTabItShowedBefore() {
        let home = window(tabs: 4)
        home.select(home.tabs[0].id)
        home.select(home.tabs[2].id)
        let a = moveOut(2, of: home)
        #expect(home.selectedID == home.tabs[0].id)
        // The one before is out by now: the next in line.
        home.select(home.tabs[2].id)
        home.select(home.tabs[1].id)
        let b = moveOut(1, of: home)
        #expect(home.selectedID == home.tabs[3].id)
        // With all of them out the page stays.
        let c = moveOut(3, of: home), d = moveOut(0, of: home)
        #expect(home.selectedTab == nil && home.chosenTab != nil)
        withExtendedLifetime([a, b, c, d]) {}
    }

    @Test func commandsInTheWindowDoNothingToATabThatIsOut() {
        let home = window(tabs: 2), free = moveOut(0, of: home), tab = home.tabs[0]
        home.select(tab.id)
        #expect(home.chosenTab === tab && home.selectedTab == nil)
        home.splitSelected(direction: .horizontal)
        home.closeActivePaneOrTab()
        #expect(tab.paneTree.root.leaves().count == 1 && home.tabs.count == 2)
        free.splitSelected(direction: .horizontal)
        #expect(tab.paneTree.root.leaves().count == 2)
        #expect(home.hasDrawn)
    }

    @Test func theFreeWindowLeavesTabsToItsHome() {
        let home = window(tabs: 2), free = moveOut(1, of: home)
        let new = free.addTab()
        #expect(free.tabs.count == 1 && home.tabs.last === new && home.selectedID == new.id)
        free.selectTab(index: 1)
        #expect(free.selectedID == home.tabs[1].id && home.selectedID == home.tabs[0].id)
        free.step(1)
        #expect(home.selectedID == new.id)
        // To another tab that is out: its window, and nothing changes here.
        let other = moveOut(0, of: home)
        free.selectTab(index: 1)
        #expect(home.selectedID == new.id)
        withExtendedLifetime(other) {}
    }

    @Test func itsLastPaneIsNotClosed() {
        let home = window(tabs: 2), free = moveOut(1, of: home), tab = free.tabs[0]
        free.splitSelected(direction: .vertical)
        free.closeActivePaneOrTab()
        #expect(tab.paneTree.root.leaves().count == 1)
        free.closeActivePaneOrTab()
        #expect(tab.paneTree.root.leaves().count == 1 && home.tabs.count == 2)
        // A shell that ended by itself takes the tab along.
        home.closePane(tab: tab, paneID: tab.paneTree.activePaneID, exited: true)
        #expect(home.tabs.count == 1 && !home.tabs.contains { $0 === tab })
    }

    @Test func comingBackItIsChosenInItsPlaceAndGroup() {
        let home = window(tabs: 3), group = UUID(), order = home.tabs.map(\.id)
        home.tabs[1].groupID = group
        let free = moveOut(1, of: home)
        home.select(order[2])
        home.takeBack(home.tabs[1])
        #expect(home.tabs.map(\.id) == order && home.tabs[1].groupID == group)
        #expect(home.selectedTab === home.tabs[1] && home.away.isEmpty)
        withExtendedLifetime(free) {}
    }

    @Test func undoingIsSharedAndSaidWhereItHappened() {
        let home = window(tabs: 2), free = moveOut(1, of: home), tab = home.tabs[1]
        #expect(free.undoClose === home.undoClose)
        free.splitSelected(direction: .horizontal)
        let pane = tab.paneTree.activePane!, place = tab.paneTree.place(of: pane.id)!
        let closed = UndoClose.Closed(what: .pane(pane, place))
        tab.paneTree.closePane(id: pane.id)
        #expect(free.wasClosedHere(closed) && !home.wasClosedHere(closed))
        let gone = UndoClose.Closed(what: .tab(tab, index: 1))
        #expect(home.wasClosedHere(gone) && !free.wasClosedHere(gone))
    }

    // MARK: Remembered

    private func store(_ name: String = #function) -> UserDefaults {
        let store = UserDefaults(suiteName: "tab-window-tests-\(name)")!
        store.removePersistentDomain(forName: "tab-window-tests-\(name)")
        return store
    }

    @Test func theyAreFoundAgainByAnyPane() {
        let state = window(tabs: 3), session = UUID(), store = store()
        state.tabs[2].paneTree.split(axis: .horizontal)
        let kept = state.tabs[2].paneTree.root.leaves()[1].id.uuidString
        TabWindows.remember([.init(panes: ["gone", kept], frame: "{{10, 20}, {800, 600}}")], of: session, in: store)
        let out = TabWindows.match(TabWindows.remembered(session, in: store), state.tabs)
        #expect(out.count == 1 && out[0].tab === state.tabs[2])
        #expect(out[0].frame == NSRect(x: 10, y: 20, width: 800, height: 600))
        #expect(TabWindows.match([.init(panes: ["gone"], frame: "")], state.tabs).isEmpty)
        #expect(TabWindows.match([.init(panes: [kept], frame: "")], [state.tabs[2]]).isEmpty)
        // Both panes were in tabs of their own once: one tab, one window.
        let both = state.tabs[2].paneTree.root.leaves().map { TabWindows.Out(panes: [$0.id.uuidString], frame: "") }
        #expect(TabWindows.match(both, state.tabs).count == 1)
    }

    @Test func onlySoManySessionsAreRemembered() {
        let store = store(), ids = (0..<TabWindows.most + 5).map { _ in UUID() }
        for id in ids { TabWindows.remember([.init(panes: ["p"], frame: "")], of: id, in: store) }
        #expect(TabWindows.remembered(ids[4], in: store).isEmpty && !TabWindows.remembered(ids[5], in: store).isEmpty)
        TabWindows.forget(ids[9], in: store)
        #expect(TabWindows.remembered(ids[9], in: store).isEmpty && !TabWindows.remembered(ids[10], in: store).isEmpty)
    }

    // MARK: Where it goes

    private let screens = [CGRect(x: 0, y: 0, width: 1600, height: 1000), CGRect(x: 1600, y: 0, width: 1000, height: 800)]
    private let home = CGRect(x: 100, y: 100, width: 1000, height: 700)

    @Test func aDroppedTabIsUnderThePointer() {
        let size = CGSize(width: 600, height: 400), p = CGPoint(x: 700, y: 800)
        let f = TabWindows.frame(size, droppedAt: p, from: home, screens: screens)
        #expect(f.size == size)
        #expect(p.x - f.minX == TabWindows.grip.x && f.maxY - p.y == TabWindows.grip.y)
        // On the other display, and all of it.
        let g = TabWindows.frame(size, droppedAt: CGPoint(x: 2550, y: 100), from: home, screens: screens)
        #expect(screens[1].contains(g) && g.size == size)
        // Larger than that display.
        #expect(TabWindows.frame(CGSize(width: 1500, height: 900), droppedAt: CGPoint(x: 1700, y: 700), from: home, screens: screens) == screens[1])
        // From the menu: a step away from its window.
        let m = TabWindows.frame(home.size, droppedAt: nil, from: home, screens: screens)
        #expect(m.minX == home.minX + 32 && m.maxY == home.maxY - 32)
        let next = TabWindows.frame(home.size, droppedAt: nil, from: home, others: [m], screens: [CGRect(x: 0, y: -1000, width: 3000, height: 3000)])
        #expect(next.minX == m.minX + 32 && next.maxY == m.maxY - 32)
    }

    @Test func aWindowComesBackOnADisplayThatIsThere() {
        let there = CGRect(x: 1700, y: 100, width: 600, height: 400)
        #expect(TabWindows.frame(restoring: there, from: home, screens: screens) == there)
        let moved = TabWindows.frame(restoring: there, from: home, screens: [screens[0]])
        #expect(screens[0].contains(moved) && moved.size == there.size)
        // Its title bar has to be in reach.
        let above = CGRect(x: 100, y: 900, width: 600, height: 400)
        #expect(screens[0].contains(TabWindows.frame(restoring: above, from: home, screens: screens)))
    }

    /// Its session runs on while its window shows another one: nothing can be
    /// dropped on a bar that nobody sees.
    @Test func aSessionOutOfSightKeepsItsTabsOutAndHasNoBar() {
        let home = window(tabs: 2), free = moveOut(1, of: home)
        let unseen = NSWindow(contentRect: .init(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        unseen.isReleasedWhenClosed = false
        home.ownWindow = unseen
        #expect(home.hasTabsOut && free.home === home)
        #expect(home.tabStrip.isNull && TabWindows.isPulledOut(.init(x: 400, y: 590), of: home.tabStrip))
        home.takeBack(home.tabs[1])
        #expect(!home.hasTabsOut)
    }

    @Test func aSlipOfTheHandLeavesATabInTheBar() {
        let bar = CGRect(x: 100, y: 760, width: 1000, height: 40)
        #expect(!TabWindows.isPulledOut(CGPoint(x: 500, y: 780), of: bar))
        #expect(!TabWindows.isPulledOut(CGPoint(x: 500, y: 725), of: bar))
        #expect(TabWindows.isPulledOut(CGPoint(x: 500, y: 700), of: bar))
        #expect(TabWindows.isPulledOut(CGPoint(x: 1200, y: 780), of: bar))
    }
}
