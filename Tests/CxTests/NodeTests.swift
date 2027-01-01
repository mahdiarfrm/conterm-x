@testable import CxCore
import CxSys
import Foundation
import Testing

/// The built-in Tailscale, with a node that only plays one: signing in and
/// out, who is let in, and what happens when it falls over.
@Suite(.serialized) struct NodeTests {
    final class Net {
        let h: ServerTests.Harness
        let dir: String
        let env: [String: String]
        static let fake = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/fake-tailnet").path

        /// `installed`: what the `tailscale` command is, if there is one.
        init(installed: String? = nil, more: [String: String] = [:]) throws {
            dir = "/tmp/cxt-node-\(UUID().uuidString.prefix(8))"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if let installed {
                try ServerTests.Harness.script("#!/bin/sh\n\(installed)\n", at: dir + "/tailscale")
            }
            env = ["CX_TAILSCALE": installed == nil ? "/nowhere" : dir + "/tailscale", "CX_TAILNET_HELPER": Self.fake,
                   "CX_TAILNET_CONTROL": "http://127.0.0.1:9" + dir, "TS_AUTHKEY": "not-to-be-passed-on"].merging(more) { $1 }
            for (n, v) in ["me": Self.machine("here-cx", "100.64.0.1"),
                           "peers": [Self.machine("box-cx", "100.64.0.2"), Self.machine("phone", "100.64.0.3", os: "iOS")].joined(separator: ","),
                           "page": "http://127.0.0.1:9/login/abc", "caller": Self.caller()] {
                try v.write(toFile: dir + "/" + n, atomically: true, encoding: .utf8)
            }
            h = try ServerTests.Harness(env: env)
        }
        deinit { try? FileManager.default.removeItem(atPath: dir) }

        static func machine(_ name: String, _ address: String, os: String = "linux", user: Int = 7, login: String = "me@test", online: Bool = true, tags: String = "[]", lastSeen: Date? = nil) -> String {
            #"{"name":"\#(name)","dnsName":"\#(name).t.ts.net","addresses":["\#(address)"],"os":"\#(os)","online":\#(online),"user":\#(user),"login":"\#(login)","tags":\#(tags),"lastSeen":"\#(lastSeen?.formatted(.iso8601) ?? "")"}"#
        }
        static func caller(user: Int = 7, login: String = "me@test", tags: String = "[]", address: String = "100.64.0.2") -> String {
            #"{"peer":\#(machine("box-cx", "100.64.0.2", user: user, login: login, tags: tags)),"address":"\#(address)"}"#
        }
        func set(_ name: String, _ v: String) { try? v.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8) }
        func get(_ name: String) -> String { (try? String(contentsOfFile: dir + "/" + name, encoding: .utf8)) ?? "" }
        func cx(_ a: String...) throws -> (out: String, code: Int32) { try h.cx(a, env: env) }
        func node() throws -> Cx.NodeInfo { try #require(try h.call(.init(op: .node)).node) }
        func info() throws -> Cx.TailnetInfo { try #require(try h.call(.init(op: .server)).server).tailnet }
        var starts: [Substring] { self.get("starts").split(separator: "\n") }
        var pid: pid_t { starts.last.flatMap { $0.split(separator: " ").first }.flatMap { pid_t($0) } ?? 0 }
        var home: String { h.dir.path + "/tailnet" }

        /// Signed in, as someone at the browser would do it.
        func signIn(open: Bool = true) throws {
            #expect(try h.call(.init(op: .login)).ok)
            try h.wait("a page") { try self.node().loginURL != nil }
            set("state", "running")
            try h.wait("signed in") { try self.node().signedIn }
            if open { #expect(try cx("tailscale", "on").code == 0) }
        }
    }

    // MARK: Signing in

    @Test func nothingStartsUnasked() throws {
        let n = try Net()
        #expect(try n.cx("tailscale").out.contains("not signed in; cx tailscale login"))
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("not signed in to Tailscale"))
        _ = try n.cx("tailscale", "on")
        #expect(try n.node() == .init(available: true, signedIn: false, signingIn: false, state: .off))
        #expect(n.starts.isEmpty && !FileManager.default.fileExists(atPath: n.home))
        #expect(try n.info().uses == nil)
        #expect(try n.cx("tailscale", "logout").out == "Not signed in.")
    }

    @Test func signsInFromTheCommandLine() throws {
        let n = try Net()
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: ServerTests.Harness.bin + "/cx")
        p.arguments = ["tailscale", "login", "--no-open"]
        p.environment = n.h.env.merging(n.env) { $1 }.merging(["CX_SOCKET": n.h.socket]) { $1 }
        p.standardOutput = out
        try p.run()
        try n.h.wait("a page") { try n.node().loginURL == "http://127.0.0.1:9/login/abc" }
        #expect(try n.node().state == .needsLogin && n.node().signingIn)
        #expect(try n.cx("tailscale").out.contains("waiting for you to sign in"))
        // Once it has shown the page.
        let first = out.fileHandleForReading.availableData
        n.set("state", "running")
        p.waitUntilExit()
        let said = String(decoding: first + out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(p.terminationStatus == 0 && said.contains("  http://127.0.0.1:9/login/abc\n") && said.hasSuffix("Signed in as me@test. This machine is here.\n"), "\(said)")
        #expect(try n.node() == .init(available: true, signedIn: true, signingIn: false, state: .running, name: "here", account: "me@test"))
        // Already done, it says so and asks nothing.
        #expect(try n.cx("tailscale", "login", "--json").out.contains(#""state" : "running""#))
        // Named after this machine, with none of the caller's environment.
        let start = try #require(n.starts.first)
        #expect(start.contains("-cx ") && start.contains("deliver=") && !start.contains("TS_AUTHKEY"))
        // Letting others in is another matter.
        #expect(n.get("listen").isEmpty)
        #expect(try !n.info().on && n.info().uses == "built-in")
    }

    @Test func aLoginCanBeGivenUp() throws {
        let n = try Net()
        #expect(try n.h.call(.init(op: .login)).ok)
        try n.h.wait("a page") { try n.node().loginURL != nil }
        var r = Cx.Request(op: .login); r.on = false
        #expect(try n.h.call(r).ok)
        try n.h.wait("stopped") { try n.node().state == .off }
        try n.h.wait("ended") { sysKill(n.pid, 0) != 0 }
        #expect(try !n.node().signedIn && n.node().loginURL == nil)
        try n.h.restart()
        #expect(n.starts.count == 1)
    }

    @Test func aLoginNobodyMakesEnds() throws {
        let n = try Net(more: ["CX_LOGIN_WAIT": "0.6"])
        let r = try n.cx("tailscale", "login", "--no-open")
        #expect(r.code != 0 && r.out.contains("nobody signed in in time"), "\(r.out)")
        #expect(try n.node().state == .off)
    }

    @Test func onlySafePagesAreShown() throws {
        let n = try Net()
        n.set("page", "http://elsewhere.test/login")
        #expect(try n.h.call(.init(op: .login)).ok)
        try n.h.wait("a complaint") { try n.node().problem?.contains("isn't safe") == true }
        #expect(try n.node().loginURL == nil)
        #expect(TailNode.isLoginPage("https://login.tailscale.com/a/1", control: nil))
        for bad in ["http://login.tailscale.com/a/1", "file:///etc/passwd", "https:///x", "javascript:alert(1)", "https://a@b/", "http://h:81/"] {
            #expect(!TailNode.isLoginPage(bad, control: "http://h:80"), "\(bad)")
        }
        #expect(TailNode.isLoginPage("http://h:80/x", control: "http://h:80") && !TailNode.isLoginPage("http://h:80/x", control: nil))
    }

    @Test func waitsForAnAdmin() throws {
        let n = try Net()
        #expect(try n.h.call(.init(op: .login)).ok)
        try n.h.wait("a page") { try n.node().loginURL != nil }
        n.set("state", "needsApproval")
        try n.h.wait("told") { try n.node().state == .needsApproval }
        #expect(try n.cx("tailscale", "login", "--no-open").out.contains("has to approve this machine"))
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("yet to approve"))
        n.set("state", "running")
        try n.h.wait("in") { try n.node().state == .running }
    }

    // MARK: A VPN

    @Test func staysInsideAVPNWhenTold() throws {
        let n = try Net()
        #expect(try n.cx("tailscale", "inside-vpn").out == "Off. Tailscale may go around a VPN.")
        // It can be settled before the first connection is made.
        #expect(try n.cx("tailscale", "inside-vpn", "on").out.contains("once you sign in"))
        #expect(try n.node().insideVPN == true && n.starts.isEmpty)
        try n.signIn()
        #expect(n.starts.count == 1 && n.starts[0].contains("inside-vpn=true"))
        #expect(try n.cx("tailscale").out.contains("signed in as me@test; stays inside a VPN"))
        try n.h.restart()
        try n.h.wait("back") { try n.node().state == .running }
        #expect(n.starts.count == 2 && n.starts[1].contains("inside-vpn=true"))

        // What it has goes by the network it began on, so it starts again.
        let old = n.pid
        #expect(try n.cx("tailscale", "inside-vpn", "off").out.hasPrefix("Off."))
        try n.h.wait("started again") { try n.starts.count == 3 && n.info().listening }
        #expect(!n.starts[2].contains("inside-vpn") && sysKill(old, 0) != 0)
        #expect(try n.node().signedIn && n.node().insideVPN == false)
        // Nothing to change, nothing to close.
        #expect(try n.cx("tailscale", "inside-vpn", "off").code == 0)
        Thread.sleep(forTimeInterval: 1)
        #expect(n.starts.count == 3)
        #expect(try n.cx("tailscale", "inside-vpn", "maybe").code == 64)
    }

    @Test func aLoginGoesOnWhenThatChanges() throws {
        let n = try Net()
        #expect(try n.h.call(.init(op: .login)).ok)
        try n.h.wait("a page") { try n.node().loginURL != nil }
        #expect(try n.cx("tailscale", "inside-vpn", "on").code == 0)
        try n.h.wait("a page again") { try n.starts.count == 2 && n.node().loginURL != nil }
        #expect(n.starts[1].contains("inside-vpn=true"))
        n.set("state", "running")
        try n.h.wait("signed in") { try n.node().signedIn }
    }

    /// The installed one would take the connection around the VPN, and at the
    /// very moment that the way through it is gone.
    @Test func insideAVPNTheInstalledOneIsNoWayOut() throws {
        let n = try Net(installed: Self.installed, more: ["CX_TAILNET_PORT": "\(UInt16.random(in: 20000...32000))", "CX_TAILNET_SELF": "1"])
        try n.signIn()
        n.set("state", "needsLogin")
        try n.h.wait("changed over") { try n.info().uses == "installed" && n.info().listening }
        #expect(try n.cx("-S", "ts://old", "ls").code == 0)
        #expect(try n.cx("tailscale", "inside-vpn", "on").code == 0)
        try n.h.wait("closed") { try n.starts.count == 2 && n.info().uses == "built-in" }
        #expect(try !n.info().listening && n.info().problem?.contains("sign-in has ended") == true)
        #expect(try n.cx("-S", "ts://old", "ls").out.contains("sign-in has ended"))
    }

    // MARK: Machines

    @Test func reachesMachinesByTheirPlainNames() throws {
        let n = try Net()
        try n.signIn()
        #expect(try n.info() == .init(on: true, listening: true, name: "here", addresses: ["100.64.0.1"], port: 4279, allow: [], problem: nil, uses: "built-in"))
        let id = try n.h.start().pane
        for name in ["box", "box-cx", "BOX", "box-cx.t.ts.net", "100.64.0.2"] {
            #expect(try n.cx("-S", "ts://" + name, "ls").out.contains(id), "\(name)")
        }
        #expect(try n.cx("tailscale").out.contains("ts://box  linux  ready"))
        #expect(try n.cx("tailscale", "--json").out.contains(#""via" : "built-in""#))
        #expect(try n.h.call(.init(op: .machines)).machines == [.init(name: "box", os: "linux", online: true, open: true)])
        #expect(try n.cx("-S", "ts://box", "run", id, "--", "echo over-$((40+2))").out.contains("over-42"))
        #expect(try n.cx("-S", "ts://nobody", "ls").out.contains("no machine named nobody"))
        // Someone's machine and not this program: ssh has no way through it.
        #expect(try n.cx("-S", "ts://box", "install").out.contains("needs ssh"))
    }

    @Test func copiesThroughTheNode() throws {
        let n = try Net()
        try n.signIn()
        let big = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        try big.write(to: n.h.dir.appendingPathComponent("big"))
        #expect(try n.cx("cp", "big", "ts://box:\(n.h.dir.path)/there/").code == 0)
        #expect(try n.cx("cp", "ts://box:\(n.h.dir.path)/there/big", "back").code == 0)
        #expect(FileManager.default.contents(atPath: n.h.dir.path + "/back") == big)
    }

    @Test func aMachineOnTheNetworkTwiceIsOne() throws {
        let n = try Net()
        n.set("peers", [Net.machine("box", "100.64.0.2"), Net.machine("box-cx", "100.64.0.3")].joined(separator: ","))
        n.set("closed", "100.64.0.2;")   // the Tailscale app's, where Conterm X isn't
        try n.signIn()
        #expect(try n.h.call(.init(op: .machines)).machines == [.init(name: "box", os: "linux", online: true, open: true)])
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        n.set("closed", "100.64.0.2;100.64.0.3;")
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("isn't open to Tailscale"))
    }

    /// Cut off from the coordination server alone, a machine is called offline
    /// and can be reached all the same.
    @Test func oneCalledOfflineIsTried() throws {
        let n = try Net()
        n.set("peers", Net.machine("box-cx", "100.64.0.2", online: false, lastSeen: Date(timeIntervalSinceNow: -60)))
        try n.signIn()
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        #expect(try n.cx("tailscale").out.contains("ts://box  linux  ready"))
        #expect(try n.h.call(.init(op: .machines)).machines == [.init(name: "box", os: "linux", online: true, open: true)])
        n.set("silent", "100.64.0.2;")
        let start = Date()
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("box is offline"))
        #expect(Date().timeIntervalSince(start) < 8)
        #expect(try n.cx("tailscale").out.contains("ts://box  linux  offline, last seen"))
    }

    @Test func oneLongGoneIsNotTried() throws {
        let n = try Net()
        n.set("peers", Net.machine("box-cx", "100.64.0.2", online: false, lastSeen: Date(timeIntervalSinceNow: -3 * 86400)))
        try n.signIn()
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("box is offline"))
        #expect(n.get("dials") == "")
    }

    @Test func theOneOnlineIsTriedFirst() throws {
        let n = try Net()
        n.set("peers", [Net.machine("box", "100.64.0.2", online: false), Net.machine("box-cx", "100.64.0.3")].joined(separator: ","))
        try n.signIn()
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        #expect(n.get("dials").split(separator: "\n") == ["100.64.0.3"])
    }

    // MARK: Who comes in

    @Test func strangersAreRefused() throws {
        let n = try Net()
        try n.signIn()
        n.set("caller", Net.caller(user: 8, login: "who@test"))
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("here doesn't let who@test in"))
        n.set("caller", Net.caller(tags: #"["tag:ci"]"#))
        #expect(try n.cx("-S", "ts://box", "ls").code != 0)
        n.set("caller", Net.caller(user: 8, login: "who@test"))
        #expect(try n.cx("tailscale", "on", "--allow", "who@test").code == 0)
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        // Another user of this machine could be behind its own addresses.
        n.set("caller", Net.caller(address: "127.0.0.1").replacingOccurrences(of: #"["100.64.0.2"]"#, with: #"["127.0.0.1"]"#))
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("this is the same machine"))
    }

    @Test func theUnnamedAreDropped() throws {
        let n = try Net()
        try n.signIn()
        #expect(try n.cx("tailscale", "on", "--allow", "*").code == 0)
        for said in ["", "{}", "nonsense", #"{"peer":null,"address":"100.64.0.2"}"#, Net.caller(user: 0), Net.caller(login: ""),
                     Net.caller(address: "100.64.0.9"), Net.caller().replacingOccurrences(of: #""user":7,"#, with: "")] {
            n.set("caller", said)
            #expect(try n.cx("-S", "ts://box", "ls").out.contains("does not answer as Conterm X"), "\(said)")
        }
        n.set("caller", Net.caller())
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
    }

    @Test func turnedOffNobodyComesIn() throws {
        let n = try Net()
        try n.signIn()
        #expect(try n.cx("tailscale", "off").code == 0)
        try n.h.wait("told") { n.get("listen").isEmpty }
        #expect(try n.cx("-S", "ts://box", "ls").code != 0)
        // Even if the node were to hand one over.
        let fd = try #require(try CxSocket.connect(n.home + "/in"))
        defer { close(fd) }
        _ = CxSocket.writeAll(fd, Data((Net.caller() + "\n").utf8))
        #expect(TailNode.line(fd, within: 1000) == nil)
        var s = stat()
        #expect(stat(n.home, &s) == 0 && s.st_mode & 0o777 == 0o700)
        for f in ["/in", "/s"] { #expect(stat(n.home + f, &s) == 0 && s.st_mode & 0o777 == 0o600) }
    }

    // MARK: Staying up, and leaving

    @Test func comesBackAfterACrash() throws {
        let n = try Net()
        try n.signIn()
        let was = n.pid
        sysKill(was, SIGKILL)
        try n.h.wait("another") { n.pid != was }
        try n.h.wait("listening again") { try n.info().listening }
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        // With the server, too, and without asking for a login.
        try n.h.restart()
        try n.h.wait("again") { try n.cx("-S", "ts://box", "ls").code == 0 }
        #expect(try n.node().signedIn && !n.node().signingIn)
    }

    @Test func aBrokenOneIsTriedLessOften() throws {
        let n = try Net()
        n.set("crash", "")
        #expect(try n.h.call(.init(op: .login)).ok)
        try n.h.wait("a complaint") { try n.node().problem?.contains("keeps stopping") == true }
        #expect(n.starts.count == 3)
        // Mended, it goes on with the login.
        try FileManager.default.removeItem(atPath: n.dir + "/crash")
        try n.h.wait("a page") { try n.node().loginURL != nil }
    }

    @Test func leavesWithTheServer() throws {
        let n = try Net()
        try n.signIn()
        let was = n.pid
        #expect(try n.cx("server", "stop", "--force").code == 0)
        try n.h.wait("gone") { sysKill(was, 0) != 0 }
        // Asked for, the server and it are both started again.
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        #expect(try n.cx("server", "stop", "--force").code == 0)
    }

    #if os(macOS)
    /// As with the user's own server: launchd starts it, and it still comes back
    /// and leaves as it should.
    @Test func launchdCanStartIt() throws {
        // What launchd starts may not read the user's documents, where this can be.
        let fake = "/tmp/cxt-fake-\(UUID().uuidString.prefix(8))"
        try FileManager.default.copyItem(atPath: Net.fake, toPath: fake)
        defer { try? FileManager.default.removeItem(atPath: fake) }
        let n = try Net(more: ["CX_LAUNCHD": "1", "CX_TAILNET_HELPER": fake])
        let label = "gui/\(getuid())/" + CxLaunchd.label(fake, socket: n.h.socket)
        func isKnown() -> Bool { withCStrings(["/bin/launchctl", "print", label]) { cx_run_quietly("/bin/launchctl", $0) } == 0 }
        defer { if isKnown() { CxLaunchd.forgetHelper(fake, for: n.h.socket) } }
        try n.signIn()
        #expect(isKnown() && n.starts.last?.contains("life=") == true && n.starts.last?.contains("TS_AUTHKEY") == false)
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        let was = n.pid
        sysKill(was, SIGKILL)
        try n.h.wait("another") { n.pid != was }
        try n.h.wait("listening again") { try n.info().listening }
        let now = n.pid
        #expect(try n.h.call(.init(op: .logout)).ok)
        try n.h.wait("gone") { sysKill(now, 0) != 0 && !isKnown() }
        // And with the server.
        try n.signIn(open: false)
        let last = n.pid
        #expect(try n.cx("server", "stop", "--force").code == 0)
        try n.h.wait("gone too") { sysKill(last, 0) != 0 }
    }
    #endif

    @Test(arguments: [false, true]) func signsOut(offline: Bool) throws {
        let n = try Net()
        try n.signIn()
        let was = n.pid
        if offline { n.set("offline", "") }
        let r = try n.cx("tailscale", "logout")
        #expect(r.code == 0 && r.out.hasPrefix("Signed out.") && r.out.contains("may still be on its list") == offline, "\(r.out)")
        #expect(sysKill(was, 0) != 0 && !FileManager.default.fileExists(atPath: n.home))
        #expect(try n.node() == .init(available: true, signedIn: false, signingIn: false, state: .off))
        #expect(try n.cx("-S", "ts://box", "ls").out.contains("not signed in"))
        try n.h.restart()
        #expect(n.starts.count == 1)
    }

    // MARK: Beside the installed one

    private static let installed = """
    case "$1" in
    status) echo '{"BackendState":"Running","Self":{"DNSName":"here.t.ts.net.","HostName":"here","TailscaleIPs":["127.0.0.1"],"UserID":7,"OS":"macOS","Online":true},"Peer":{"k":{"DNSName":"old.t.ts.net.","HostName":"old","TailscaleIPs":["127.0.0.1"],"UserID":7,"OS":"linux","Online":true}}}';;
    whois) echo '{"Node":{"Name":"old.t.ts.net."},"UserProfile":{"ID":7,"LoginName":"me@test"}}';;
    esac
    """

    @Test func theSignedInOneIsUsed() throws {
        let n = try Net(installed: Self.installed, more: ["CX_TAILNET_PORT": "\(UInt16.random(in: 20000...32000))", "CX_TAILNET_SELF": "1"])
        #expect(try n.cx("tailscale", "on").code == 0)
        #expect(try n.info().uses == "installed" && n.info().listening)
        #expect(try n.cx("tailscale").out.contains("the installed Tailscale"))
        #expect(try n.cx("-S", "ts://old", "ls").code == 0)
        try n.signIn(open: false)
        try n.h.wait("changed over") { try n.info().uses == "built-in" && n.info().listening }
        #expect(try n.cx("-S", "ts://box", "ls").code == 0)
        #expect(try n.cx("-S", "ts://old", "ls").code != 0)
        // Its sign-in run out, the other one does.
        n.set("state", "needsLogin")
        try n.h.wait("changed back") { try n.info().uses == "installed" && n.info().listening }
        #expect(try n.cx("-S", "ts://old", "ls").code == 0)
        #expect(try n.node().signedIn && n.node().loginURL == nil)
    }

    @Test func namesAreMergedOnlyForOneOwner() {
        func m(_ name: String, _ a: String, user: Int = 7, tags: [String] = [], node: Bool = true, online: Bool = true) -> Tailscale.Machine {
            .init(name: name, dnsName: name + ".t", addresses: [a], os: "linux", online: online, user: user, tags: tags, login: "", isNode: node)
        }
        func names(_ peers: [Tailscale.Machine], me: Tailscale.Machine? = nil) -> [String] {
            Tailscale.Status(me: me ?? m("here-cx", "1"), peers: peers).computers { $0 == "9" }.map { "\($0.name)\($0.nodes.count)" }
        }
        #expect(names([m("a", "2"), m("a-cx", "3"), m("b-cx", "4"), m("c", "5")]) == ["a2", "b1", "c1"])
        // Another person's `a-cx` is not my `a`, and keeps its whole name.
        #expect(names([m("a", "2"), m("a-cx", "3", user: 8)]) == ["a1", "a-cx1"])
        #expect(names([m("a-cx", "2"), m("a-cx", "3", user: 8)]).count == 2)
        #expect(names([m("a", "2", tags: ["tag:x"]), m("a-cx", "3", tags: ["tag:x"])]) == ["a1", "a-cx1"])
        // The Tailscale app on this same machine is not another one.
        #expect(names([m("here", "9"), m("b", "2")]) == ["b1"])
        // Nor is it when that is switched off, or when only that is in use.
        #expect(names([m("here", "2", online: false), m("b", "3")]) == ["b1"])
        #expect(names([m("here-cx-1", "2", online: false), m("b", "3")], me: m("here", "1", node: false)) == ["b1"])
        // What Rex adds to a machine is no machine, here or elsewhere.
        #expect(names([m("here-rex", "2"), m("b-cx", "3"), m("b-rex-1", "4", online: false)]) == ["b1"])
        #expect(names([m("c-rex", "2"), m("b-rex", "3", user: 8), m("b", "4")]) == ["c-rex1", "b-rex1", "b1"])
        // Two machines can have one name, and people the same one.
        #expect(names([m("here", "2")]) == ["here1"])
        #expect(names([m("here", "2", user: 8, online: false)]) == ["here1"])
        #expect(names([m("a", "2"), m("a-cx-1", "3")]) == ["a2"])
        // What is connected without being chosen has to be the user's, all of it.
        func own(_ me: Tailscale.Machine, _ all: Tailscale.Machine...) -> Bool {
            Tailscale.Status(me: me, peers: all).isOwn(.init(name: "x", nodes: all))
        }
        let me = m("here", "1")
        #expect(own(me, m("a", "2")) && own(me, m("a", "2"), m("a-cx", "3")))
        // A stranger's of the same name comes first, and isn't meant.
        let studio = Tailscale.Status(me: me, peers: [m("studio", "4", user: 8), m("studio-cx", "2"), m("studio-cx-1", "3")]).find("studio")
        #expect(studio?.nodes.map(\.user) == [7, 7])
        #expect(!own(me, m("a", "2", user: 8)) && !own(me, m("a", "2"), m("a-cx", "3", user: 8)))
        #expect(!own(me, m("a", "2", tags: ["tag:x"])) && !own(m("here", "1", tags: ["tag:x"]), m("a", "2")) && !own(me))
        #expect(Tailscale.plain("-cx") == "-cx" && Tailscale.plain("studio-cx-12") == "studio" && Tailscale.plain("a-cx-b") == "a-cx-b")
        #expect(TailNode.hostname(for: "Ann’s Mac Studio.local") == "ann-s-mac-studio-cx")
        #expect(TailNode.hostname(for: "…") == "computer-cx")
        #expect(TailNode.hostname(for: String(repeating: "a", count: 90)).count <= 63)
    }
}
