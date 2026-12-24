import CxCore
import Foundation
import Testing
@testable import ContermX

/// Changes to the groups that were made on another device.
@MainActor @Suite struct RegroupTests {
    private func change(_ id: String, _ panes: [String]?, _ group: UUID?, _ name: String?) -> Cx.Regroup {
        var r = Cx.Regroup(panes: panes, group: group?.uuidString, name: name)
        r.id = id
        return r
    }

    @Test func storedSessionTakesThem() {
        let store = TabGroupStore(), work = UUID()
        func tab(_ tree: SessionStore.PaneTreeSnapshot) -> SessionStore.Tab {
            .init(title: "t", customTitle: false, cwd: nil, indexLabel: "Terminal 1", tree: tree)
        }
        func leaf(_ id: String) -> SessionStore.PaneTreeSnapshot { .leaf(cwd: nil, scrollback: nil, agentSession: nil, paneID: id) }
        var w = SessionStore.Window(frame: "", tabs: [tab(.split(axis: "horizontal", fraction: 0.5, first: leaf("A"), second: leaf("B"))), tab(leaf("C"))],
                                    selectedIndex: 0)
        SessionStore.regroup(&w, [change("1", ["B", "C"], work, "Work"), change("2", ["C"], nil, nil), change("3", nil, work, "Office")], in: store)
        #expect(w.tabs.map(\.groupID) == [work.uuidString, nil])
        #expect(w.settled == ["1", "2", "3"])
        #expect(store.group(id: work)?.name == "Office")
        store.delete(work)
    }

    @Test func openWindowTakesEachOnce() throws {
        let store = TabGroupStore(), work = UUID()
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        let pane = UUID().uuidString
        state.adopt(.init(pane: pane))
        let tab = try #require(state.tabs.last)
        state.regroup(change("1", [pane], work, "Work"), in: store)
        #expect(tab.groupID == work && state.settledRegroups == ["1"])
        store.assign(tab, to: nil)
        state.regroup(change("1", [pane], work, "Work"), in: store)
        #expect(tab.groupID == nil && state.settledRegroups == ["1"])
        store.delete(work)
    }
}
