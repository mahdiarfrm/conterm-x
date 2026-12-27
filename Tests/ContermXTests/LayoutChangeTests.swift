import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// Changes to the layout that the server made and a window takes over.
@MainActor @Suite struct LayoutChangeTests {
    /// Closing a tab asks the app for its windows.
    init() { _ = NSApplication.shared }

    private func arrangement(_ state: AppState) throws -> Arrangement {
        let tabs = state.tabs.map {
            SessionStore.Tab(title: $0.title, customTitle: $0.customTitle, cwd: nil, indexLabel: $0.indexLabel, tree: $0.paneTree.root.toSnapshot(scrollback: false))
        }
        return try #require(Arrangement(JSONEncoder().encode(SessionStore.Window(frame: "", tabs: tabs, selectedIndex: 0))))
    }
    /// The fractions rounded, so that only a real difference counts.
    private func shape(_ a: Arrangement) -> String {
        func node(_ v: JSON?) -> String {
            guard let v else { return "-" }
            if let p = v["pane"]?.text { return String(p.prefix(4)) }
            let f = if case .number(let d)? = v["fraction"] { String(format: "%.3f", d) } else { "?" }
            return "(\(v["split"]?.text ?? "?") \(f) \(node(v["first"])) \(node(v["second"])))"
        }
        return a.outline.items.map { node($0["tree"]) }.joined(separator: " | ")
    }

    @Test func aPaneKeepsItsMachine() throws {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        let tab = try #require(state.tabs.first), near = tab.paneTree.activePaneID, far = UUID(), block = UUID()
        state.adopt(.init(pane: far.uuidString, beside: near.uuidString, axis: .vertical, cwd: "/srv", host: "box"))
        state.adopt(.init(pane: block.uuidString, beside: far.uuidString, type: "files", host: "box"))
        #expect(state.machines == ["box"] && state.pane(id: near).map(state.host(of:)) == .some(nil))
        // Both survive a move, the record and the way back from it.
        state.movePane(block, beside: near)
        #expect(state.pane(id: block)?.type == "files")
        #expect(try arrangement(state).hosts == [far.uuidString: "box", block.uuidString: "box"])
        let back = PaneNode.from(snapshot: tab.paneTree.root.toSnapshot()).leaves()
        #expect(back.first { $0.id == far }?.host == "box" && back.first { $0.id == near }?.host == nil)

        // A split runs where its neighbour does, unless another machine is named.
        tab.paneTree.activePaneID = far
        tab.paneTree.split(axis: .horizontal)
        #expect(tab.paneTree.activePane?.host == "box" && tab.paneTree.activePane?.startingDir == "/srv")
        tab.paneTree.split(axis: .horizontal, on: nil)
        #expect(tab.paneTree.activePane?.host == nil && tab.paneTree.activePane?.startingDir == nil)
    }

    @Test(arguments: 1...12) func windowAndServerMakeTheSameOfAChange(seed: UInt64) throws {
        var x = seed &* 0x9E37_79B9_7F4A_7C15
        func random(_ n: Int) -> Int { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Int(x % UInt64(n)) }
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        var server = try arrangement(state), number: UInt64 = 0
        for _ in 0..<60 {
            let all = server.panes, a = all[random(all.count)], b = all[random(all.count)]
            let axis: Cx.Axis = random(2) == 0 ? .horizontal : .vertical
            var c: LayoutChange = switch random(all.count > 9 ? 5 : 7) {
            case 0: .init(.swap, a, other: b)
            case 1: .init(.move, a, other: random(3) == 0 ? nil : b, axis: axis)
            case 2, 3: .init(.resize, a, direction: [.left, .right, .up, .down][random(4)], step: Double(1 + random(40)) / 100)
            case 4: all.count > 2 ? .init(.remove, a) : .init(.swap, a, other: b)
            case 5: .init(.place, UUID().uuidString)
            default: .init(.place, UUID().uuidString, other: b, axis: axis)
            }
            guard server.apply(c) else { continue }
            number += 1
            c.revision = number
            state.take(c)
            #expect(try shape(arrangement(state)) == shape(server), "\(c)")
        }
        #expect(number > 20 && state.layoutRevision == number)
    }

    /// Whatever another window did, told in the kinds a comparison gives.
    @Test(arguments: 1...12) func aWindowCanBeBroughtToAnyLayout(seed: UInt64) throws {
        var x = seed &* 0x9E37_79B9_7F4A_7C15
        func random(_ n: Int) -> Int { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Int(x % UInt64(n)) }
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        var number: UInt64 = 0, kinds: Set<String> = []
        for _ in 0..<12 {
            let now = try arrangement(state)
            var wanted = now
            for _ in 0..<8 {
                let all = wanted.panes, a = all[random(all.count)], b = all[random(all.count)], axis: Cx.Axis = random(2) == 0 ? .horizontal : .vertical
                var c: LayoutChange = switch random(8) {
                case 0: .init(.swap, a, other: b)
                case 1, 2: .init(.move, a, other: random(3) == 0 ? nil : b, axis: axis)
                case 3: .init(.resize, a, direction: [.left, .right, .up, .down][random(4)], step: Double(1 + random(30)) / 100)
                case 4: all.count > 6 ? .init(.remove, a) : .init(.place, UUID().uuidString)
                case 5: .init(.place, UUID().uuidString, other: b, axis: axis)
                case 6: .init(.title, a, title: random(3) == 0 ? nil : "named \(random(9))")
                default: .init(.order, a)
                }
                if c.kind == .order { c.index = random(wanted.tabs.count) }
                wanted.apply(c)
            }
            for var c in try #require(now.changes(to: wanted)) {
                number += 1
                c.revision = number
                kinds.insert(c.kind.rawValue)
                state.take(c)
            }
            let new = try arrangement(state)
            #expect(shape(new) == shape(wanted))
            #expect(new.tabs.map { $0.isNamed ? $0.title : nil } == wanted.tabs.map { $0.isNamed ? $0.title : nil })
        }
        #expect(kinds.isSuperset(of: ["arrange", "divide", "title", "order", "place", "remove"]), "\(kinds)")
    }

    @Test func eachChangeIsTakenOnceAndInOrder() {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        func place(_ n: UInt64) -> LayoutChange {
            var c = LayoutChange(.place, UUID().uuidString)
            c.revision = n
            return c
        }
        let one = place(1), two = place(2), three = place(3)
        state.take(one); state.take(one)
        #expect(state.tabs.count == 2 && state.layoutRevision == 1)
        // One is missing before it, so it waits for the server's answer.
        state.take(three)
        #expect(state.tabs.count == 2 && state.layoutRevision == 1)
        state.take([one, two, three])
        #expect(state.tabs.count == 4 && state.layoutRevision == 3)
        // Those the server forgot long ago are no reason to wait forever.
        state.take([place(9)])
        #expect(state.tabs.count == 5 && state.layoutRevision == 9)
    }

    @Test func aRecordWithANumberIsTakenAsItIs() throws {
        let id = UUID().uuidString, work = UUID()
        let tab = SessionStore.Tab(title: "t", customTitle: false, cwd: nil, indexLabel: "Terminal 1",
                                   tree: .leaf(cwd: nil, scrollback: nil, agentSession: nil, paneID: id), groupID: nil)
        var info = Cx.SessionInfo(id: UUID().uuidString, label: nil, title: "t", cwd: nil, tabs: 1, panes: [id], open: true)
        info.layout = try JSONEncoder().encode(SessionStore.Window(frame: "", tabs: [tab], selectedIndex: 0))
        info.revision = 4
        // Its tab was moved out of the group since.
        info.regroups = [.init(panes: [id], group: work.uuidString, name: "Work")]
        let w = try #require(SessionStore.window(from: info))
        #expect(w.revision == 4 && w.tabs.map(\.groupID) == [nil])
        #expect(TabGroupStore.shared.group(id: work)?.name == "Work")
        TabGroupStore.shared.delete(work)
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false, restore: w)
        #expect(state.layoutRevision == 4)
    }
}
