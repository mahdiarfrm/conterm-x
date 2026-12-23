import CxCore
import Foundation
import Testing
@testable import ContermX

@MainActor
@Suite struct RemoteSessionsTests {
    private func session(_ id: String, host: String? = nil) -> Cx.SessionInfo {
        var s = Cx.SessionInfo(id: id, label: nil, title: "work", cwd: nil, tabs: 1, panes: [id], open: true)
        s.live = 1
        s.host = host
        return s
    }

    @Test func machinesAreListedAfterThisOne() {
        let local = DetachedSessions.rows(sessions: [session("mine"), session("note", host: "box")], panes: [],
                                          shownSessions: [], shownPanes: [])
        #expect(local.map(\.id) == ["mine"])
        // The same machine by another name adds nothing.
        let all = DetachedSessions.merged(local, [("box", [session("far")]), ("me@box", [session("far"), session("more")])])
        #expect(all.map(\.id) == ["mine", "far", "more"])
        #expect(all.map(\.host) == [nil, "box", "me@box"])
        #expect(DetachedSessions.summary(all[1]) == "1 shell · on box")
        #expect(DetachedSessions.matches(all[1], "BOX") && !DetachedSessions.matches(all[0], "box"))
    }

    @Test func windowsFromBeforeHostsStillOpen() throws {
        let old = #"{"frame":"","tabs":[],"selectedIndex":0,"sessionID":"x"}"#
        #expect(try JSONDecoder().decode(SessionStore.Window.self, from: Data(old.utf8)).host == nil)
        let new = try JSONDecoder().decode(SessionStore.Window.self, from: JSONEncoder().encode(SessionStore.window(newOn: "box")))
        #expect(new.host == "box" && new.tabs.count == 1)
    }

    @Test func theLayoutNamesTheGroupsOfItsTabs() throws {
        let one = TabGroup(id: UUID(), name: "One", colorKey: "blue"), two = TabGroup(id: UUID(), name: "Two", colorKey: "red")
        var w = SessionStore.window(newOn: "box")
        #expect(SessionStore.groups(of: w.tabs, in: [one, two]) == nil)
        w.tabs[0].groupID = two.id.uuidString
        w.groups = SessionStore.groups(of: w.tabs, in: [one, two])
        let back = try JSONDecoder().decode(SessionStore.Window.self, from: JSONEncoder().encode(w))
        #expect(back.groups == [.init(id: two.id.uuidString, name: "Two")])
    }

    @Test func theRecordSaysWhichMachineNotTheLayout() throws {
        var s = session(UUID().uuidString)
        s.layout = try JSONEncoder().encode(SessionStore.window(newOn: "box"))
        #expect(try #require(SessionStore.window(from: s)).host == nil)
        s.host = "other"
        #expect(try #require(SessionStore.window(from: s)).host == "other")
        s.host = "-oProxyCommand=x"
        #expect(SessionStore.window(from: s) == nil)
    }

    @Test func attachCommandsSurviveTheShell() throws {
        let id = UUID(), tool = "/A b/it's/cx"
        #expect(CxServer.attachCommand(tool: "/x/cx", pane: id, host: nil, cwd: "/tmp") == "'/x/cx' attach \(id.uuidString)")
        let nasty = "/srv/$(touch x) 'q' \"d\" ; a"
        let line = CxServer.attachCommand(tool: tool, pane: id, host: "me@$HOME`id`", cwd: nasty)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "printf '%s\\n' \(line)"]
        p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(text.split(separator: "\n").map(String.init)
            == [tool, "-S", "me@$HOME`id`", "attach", id.uuidString, "--retry", "--cwd", nasty])
    }

    @Test func aRenameOnEitherSideWins() {
        #expect(RemoteHosts.label(ours: "new", theirs: "old", agreed: "old") == "new")
        #expect(RemoteHosts.label(ours: "old", theirs: "new", agreed: "old") == "new")
        #expect(RemoteHosts.label(ours: nil, theirs: "old", agreed: "old") == nil)
    }
}
