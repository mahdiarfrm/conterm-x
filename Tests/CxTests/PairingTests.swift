@testable import CxCore
import CxSys
import Foundation
import Testing

/// Pairing as the server and `cx` see it. The network side has its own tests,
/// in Tailnet/pair.
@Suite(.serialized) struct PairingTests {
    static let fake = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/fake-pair").path
    static let id = String(repeating: "k", count: 43), key = String(repeating: "s", count: 43)

    final class Net: @unchecked Sendable {
        let h: ServerTests.Harness
        init(_ more: [String: String] = [:]) throws { h = try .init(env: ["CX_TAILNET_HELPER": PairingTests.fake].merging(more) { $1 }) }
        func file(_ n: String) -> String { (try? String(contentsOfFile: h.dir.path + "/" + n, encoding: .utf8)) ?? "" }
        var starts: Int { file("pair-starts").split(separator: "\n").count }
        var told: String { file("pair-states").split(separator: "\n").last.map(String.init) ?? "" }
        func pair(_ what: String?, hosts: [String]? = nil) throws -> Cx.Reply {
            var r = Cx.Request(op: .pair); r.text = what; r.allow = hosts
            return try h.call(r)
        }
        /// As the helper would say it.
        @discardableResult func say(_ s: String) throws -> Int32 {
            let fd = try #require(try CxSocket.connect(h.dir.path + "/pair/in"))
            #expect(CxSocket.writeAll(fd, Data((s + "\n").utf8)))
            return fd
        }
        /// A code is out, and what it says.
        func begin(hosts: [String]? = nil) throws -> PairLink {
            let old = told
            let asked = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var reply: Cx.Reply?
            Thread { reply = try? self.pair("start", hosts: hosts); asked.signal() }.start()
            try h.wait("the listener") { self.told != old && self.told.contains("code") }
            close(try say(#"{"key":"\#(PairingTests.key)","port":4280,"hosts":["10.0.0.5"]}"#))
            asked.wait()
            return try #require(reply?.pairing?.link.flatMap(PairLink.init))
        }
        func ask(name: String = "Phone") throws -> Int32 {
            let fd = try say(#"{"asks":"\#(PairingTests.id)","name":"\#(name)","digits":"123456","address":"10.0.0.9"}"#)
            try h.wait("the question") { try self.pair(nil).pairing?.state == .asking }
            return fd
        }
        func devices(remove: String? = nil) throws -> Cx.Reply {
            var r = Cx.Request(op: .devices)
            if let remove { r.text = "remove"; r.id = remove }
            return try h.call(r)
        }
    }

    @Test func nothingListensUnasked() throws {
        let n = try Net()
        let r = try n.devices()
        #expect(r.ok && r.devices == [] && r.pairing?.listening == false && r.pairing?.state == .off)
        #expect(try n.h.cx(["devices"]).out == "No device is paired; cx pair adds one.")
        #expect(try n.h.cx(["pair"]).code == 64)
        #expect(n.starts == 0 && !FileManager.default.fileExists(atPath: n.h.dir.path + "/pair"))
    }

    @Test func pairsAndRemoves() throws {
        let n = try Net()
        let l = try n.begin()
        #expect(l.key == Self.key && l.hosts.first == "10.0.0.5" && n.told.contains(l.code))
        let q = try n.ask(name: "Pho\\u001b]0;x\\u0007ne")
        let p = try #require(try n.pair(nil).pairing)
        #expect(p.digits == "123456" && p.name == "Pho]0;xne" && p.address == "10.0.0.9" && p.link != nil)
        #expect(try n.pair("yes").pairing?.state == .paired)
        #expect(TailNode.line(q, within: 2000) == Data(#"{"ok":true}"#.utf8))
        close(q)
        try n.h.wait("it to be told") { n.told == #"{"devices":["\#(Self.id)"]}"# }
        // It comes in as any other client does, but can't let in more.
        let fd = try n.say(#"{"device":"\#(Self.id)","address":"10.0.0.9"}"#)
        #expect(TailNode.line(fd, within: 2000) == Data(CxRemote.greeting.dropLast().utf8))
        #expect(try CxSocket.call(fd, .init(op: .list)).ok)
        close(fd)
        let again = try n.say(#"{"device":"\#(Self.id)"}"#)
        _ = TailNode.line(again, within: 2000)
        var more = Cx.Request(op: .pair); more.text = "start"
        #expect(try CxSocket.call(again, more).ok == false)
        close(again)
        #expect(try n.h.cx(["devices"]).out.hasPrefix("Pho]0;xne  seen "))
        // Still known after a restart, and gone with the listener once removed.
        try n.h.restart()
        try n.h.wait("the listener again") { n.starts == 2 }
        #expect(try n.h.cx(["devices", "remove", "nobody"]).code != 0)
        #expect(try n.devices(remove: Self.id).devices == [])
        try n.h.wait("nothing to listen") { try !n.pair(nil).pairing!.listening && CxSocket.connect(n.h.dir.path + "/pair/in") == nil }
    }

    @Test func aStrangerIsNotTaken() throws {
        let n = try Net()
        _ = try n.begin()
        let fd = try n.say(#"{"device":"\#(Self.id)"}"#)
        #expect(TailNode.line(fd, within: 1000) == nil)
        close(fd)
        let q = try n.ask()
        #expect(try n.pair("no").pairing?.state == .refused)
        #expect(TailNode.line(q, within: 1000) == nil)
        close(q)
        #expect(try n.devices().devices == [])
        #expect(try n.pair("yes").ok == false)
        // One that leaves while it is asked about isn't let in by a late yes.
        _ = try n.begin()
        close(try n.ask())
        try n.h.wait("it to be gone") { try n.pair(nil).pairing?.state == .left }
        #expect(try n.pair("yes").ok == false && n.devices().devices == [])
    }

    @Test func aCodeRunsOut() throws {
        let n = try Net(["CX_PAIR_WAIT": "1"])
        _ = try n.begin()
        try n.h.wait("its end") { try n.pair(nil).pairing?.state == .expired }
        #expect(try n.pair(nil).pairing?.link == nil)
        #expect(try n.pair("start", hosts: ["a b"]).ok == false)
    }

    @Test func links() {
        let l = PairLink(name: "Küche", hosts: ["10.0.0.5", "studio.local", "fd7a::1"], port: 4280, key: Self.key, code: String(repeating: "c", count: 22))
        #expect(PairLink(l.text) == l && QRCode(l.text) != nil)
        #expect(MachineLink(l.text) == nil && SessionLink(l.text) == nil)
        for (a, b) in [("p=4280", "p=0"), ("10.0.0.5", "-oX"), ("10.0.0.5", "a/b"), ("pair?", "machine?"), (Self.key, "short"), ("c=ccc", "c=%22"), ("k=", "x=")] {
            #expect(PairLink(l.text.replacingOccurrences(of: a, with: b)) == nil, "\(b)")
        }
        #expect(PairLink.plain("a\u{202E}b\u{1b}[31m\n") == "ab[31m" && PairLink.plain(" \n") == "a device")
        #expect(Policy(managedBy: "IT", off: ["pairing"]).refusal(.pairing) != nil)
    }
}
