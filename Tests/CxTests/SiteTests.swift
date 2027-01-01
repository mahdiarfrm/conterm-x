import CxCore
import Foundation
import Testing

/// Where somebody who types into a pane is.
@Suite struct SiteTests {
    private let box = SSHDial(user: "me", host: "10.0.0.7"), other = SSHDial(host: "db")

    @Test func itFollowsAnSSHThereAndBack() {
        var s = Surveyor()
        func look(_ way: SSHDial?, _ pwd: String?, _ title: String?, own: String? = nil) -> Cx.Site { s.look(way, pwd: pwd, title: title, own: own) { "/seen" } }
        #expect(look(nil, "file://mac/w/shop", "~/shop", own: "/w/shop") == .init(folder: "/w/shop"))
        // What stands there from before is no word from over there.
        #expect(look(box, "file://mac/w/shop", "ssh 10.0.0.7") == .init(folder: "/w/shop", away: "me@10.0.0.7"))
        #expect(look(box, "file://mac/w/shop", "me@web1: ~/work") == .init(folder: "/w/shop", away: "me@10.0.0.7", farFolder: "~/work"))
        // One that reports its folder knows it better than its title does.
        #expect(look(box, "file://web1.local/home/me/work", "me@web1: ~/work").farFolder == "/home/me/work")
        #expect(look(box, "file://web1.local/home/me/work", "me@web1: ~/w").farFolder == "/home/me/work")
        // On from there, and back.
        #expect(look(box, "file://web1.local/home/me/work", "ssh db").beyond == "db")
        #expect(look(box, "file://web1.local/home/me/work", "root@db-3: /srv") == .init(folder: "/w/shop", away: "me@10.0.0.7", beyond: "db-3", farFolder: "/srv"))
        #expect(look(box, "file://web1.local/home/me/work", "me@web1: ~/work") == .init(folder: "/w/shop", away: "me@10.0.0.7", farFolder: "~/work"))
        // Its shell here may say nothing once it is back: what is left is from over there.
        #expect(look(nil, "file://web1.local/home/me/work", "me@web1: ~/work") == .init(folder: "/seen"))
        #expect(look(other, "file://web1.local/home/me/work", "me@web1: ~/work") == .init(folder: "/seen", away: "db"))
    }

    /// The other end may have spoken before anybody looked.
    @Test func whatCameBeforeTheFirstLookCounts() {
        var s = Surveyor()
        s.begins(pwd: nil, title: "~/shop")
        #expect(s.look(box, pwd: nil, title: "me@web1: /srv", own: nil) { "/w/shop" } == .init(folder: "/w/shop", away: "me@10.0.0.7", farFolder: "/srv"))
        #expect(Surveyor.isSame("box", "BOX.local") && !Surveyor.isSame("10.0.0.7", "10.0.0.8") && !Surveyor.isSame("box", "db"))
    }

    private func ssh(_ h: ServerTests.Harness) throws {
        // Something that only has the name of it, and says what a shell over there would.
        try Data(#"""
        go() { bash -c 'exec -a ssh /bin/sh -c "printf \"\\033]2;me@web1: /srv/shop\\007\"; echo ready; read x; true" me@10.0.0.7'; }
        """#.utf8).write(to: h.dir.appendingPathComponent("go"))
    }

    @Test func aPaneSaysWhereItIsThereAndBack() throws {
        let h = try ServerTests.Harness(), id = try h.start().pane
        try ssh(h)
        func site() throws -> Cx.Site? { try h.call(.init(op: .list)).panes?.first { $0.id == id }?.site }
        var watch = Cx.Request(op: .watch); watch.sites = true
        let fd = try #require(try CxSocket.connect(h.socket))
        _ = CxSocket.writeAll(fd, try Cx.frame(json: watch))
        let events = ServerTests.Attached(fd: fd)
        func told(_ what: String, _ isIt: (Cx.Site) -> Bool) throws {
            while let (_, d) = try events.next() { if let s = (try? JSONDecoder().decode(Cx.Event.self, from: d))?.site, isIt(s) { return } }
            Issue.record("not told: \(what)")
        }
        try h.send(id, "cd /usr && . \(h.dir.path)/go\r")
        try told("the folder") { $0 == .init(folder: "/usr") }
        try h.send(id, "go\r")
        try h.waitText(id, "\nready")
        try told("the machine") { $0 == .init(folder: "/usr", away: "me@10.0.0.7", farFolder: "/srv/shop") }
        #expect(try site()?.machine == "10.0.0.7")
        try h.send(id, "\r")
        try told("back") { $0 == .init(folder: "/usr") }
        #expect(try site() == .init(folder: "/usr"))
        #expect(try h.call(.init(op: .list)).panes?.first { $0.id == id }?.cwd == "/usr")
    }
}
