import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// What a window knows of shells on another machine: whether they answer, and
/// what their agents do.
@MainActor @Suite struct CutOffTests {
    private func shown() throws -> (AppState, Pane, Tab, NotificationStore) {
        _ = NSApplication.shared
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false), id = UUID(), store = NotificationStore(system: false)
        state.adopt(.init(pane: id.uuidString))
        state.notificationStore = store
        let pane = try #require(state.pane(id: id))
        // Nothing is news right after a shell was joined.
        pane.joined = .distantPast
        return (state, pane, try #require(state.tabs.last), store)
    }

    @Test func onlyWhatWasThereCanBeCutOff() throws {
        let (_, pane, tab, _) = try shown(), all = CutOffPanes.shared
        pane.link = .connecting
        #expect(!pane.isCutOff && !all.contains(tab), "it is on its way for the first time")
        pane.link = .connected
        pane.drawn = Date()
        for l in [Cx.Link.quiet, .connecting, .lost] {
            pane.link = l
            #expect(pane.isCutOff && all.contains(tab))
            pane.link = .connected
            #expect(!pane.isCutOff && !all.contains(tab))
        }
    }

    /// Another window may come to show the same shell.
    @Test func anotherPaneOfAShellBeginsAnew() throws {
        let (_, pane, _, _) = try shown()
        pane.drawn = Date()
        pane.link = .connecting
        #expect(CutOffPanes.shared.all.contains(pane.id))
        _ = Pane(id: pane.id)
        #expect(!CutOffPanes.shared.all.contains(pane.id))
    }

    /// A connection that only paused didn't join anew.
    @Test func aPauseIsNoArrival() throws {
        let (_, pane, _, _) = try shown()
        pane.link = .connected
        pane.joined = .distantPast
        pane.link = .quiet
        pane.link = .connected
        #expect(pane.joined == .distantPast)
        pane.link = .connecting
        pane.link = .connected
        #expect(pane.joined.timeIntervalSinceNow > -5)
    }

    /// The list of a machine's shells tells of an agent that has long waited.
    @Test func whatIsFoundIsNoNews() throws {
        let (state, pane, tab, store) = try shown(), before = store.items.count
        state.agent(in: pane, Cx.Agent(tool: "claude", phase: .attention), title: "✳ Fix the build", isNews: false)
        #expect(pane.agent.phase == .attention && tab.agentPhase == .attention && tab.agentTool == .claude)
        #expect(pane.agentTopic == "Fix the build")
        #expect(store.items.count == before)
        // What it does from then on is.
        state.agent(in: pane, Cx.Agent(tool: "claude", phase: .working))
        state.agent(in: pane, Cx.Agent(tool: "claude", phase: .attention))
        #expect(store.items.count == before + 1)
    }

    @Test func aShellWithoutAnAgentKeepsItsName() throws {
        let (state, pane, _, _) = try shown()
        state.agent(in: pane, nil, title: "me@box: ~/work", isNews: false)
        #expect(pane.programTitle == nil && pane.agent.phase == .idle)
    }

    /// A list asked for before an agent said something doesn't know of it, however
    /// late it comes. One asked for after does.
    @Test func anOldListDoesNotTakeBackWhatAnAgentSaid() {
        var h = HeardAgents()
        #expect(h.known("a", on: "box", nil, inList: nil) == nil)
        #expect(h.known("a", on: "box", 5, inList: .attention) == .some(.attention))
        h.hear("a", on: "box", .attention, at: 10)
        #expect(!h.isIn(9, "a", on: "box") && h.isIn(11, "a", on: "box") && h.isIn(9, "a", on: nil))
        #expect(h.known("a", on: "box", 9, inList: .working) == .some(.attention))
        #expect(h.known("a", on: "box", 11, inList: .working) == .some(.working))
        // Known to have none is not the same as unknown.
        h.hear("a", on: "box", nil, at: 12)
        #expect(h.known("a", on: "box", 11, inList: .working) == .some(nil))
        h.forget("a", on: "box")
        #expect(h.known("a", on: "box", nil, inList: nil) == nil)
    }

    /// A server that takes a Neovim's connection and drops it right away, again
    /// and again. Each time the window hears that it is gone.
    @Test func everyLossOfAnEditorIsSaid() async throws {
        let path = "/tmp/cxl-\(UUID().uuidString.prefix(8))"
        let listening = socket(AF_UNIX, SOCK_STREAM, 0)
        var at = sockaddr_un()
        at.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &at.sun_path) { $0.copyBytes(from: path.utf8) }
        let bound = withUnsafePointer(to: &at) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listening, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        try #require(bound == 0 && listen(listening, 5) == 0)
        defer { close(listening); unlink(path) }
        Thread.detachNewThread {
            for _ in 0..<3 {
                var p = pollfd(fd: listening, events: Int16(POLLIN), revents: 0)
                guard poll(&p, 1, 5000) > 0 else { return }
                let c = accept(listening, nil, nil)
                var b = [UInt8](repeating: 0, count: 4096)
                _ = read(c, &b, b.count)
                _ = CxSocket.writeAll(c, (try? Cx.frame(json: Cx.Reply(ok: true))) ?? Data())
                usleep(50_000)
                close(c)
            }
        }
        var said: [Bool] = []
        let link = EditorLink(pane: UUID(), host: nil, here: path, size: .init(cols: 80, rows: 24)) {
            switch $0 {
            case .joined: said.append(true)
            case .lost: said.append(false)
            default: break
            }
        }
        defer { link.stop() }
        for _ in 0..<100 where said.count < 6 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(said == [true, false, true, false, true, false])
    }
}
