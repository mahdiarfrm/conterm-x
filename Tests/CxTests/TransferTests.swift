@testable import CxCore
import CxSys
import Foundation
import Testing

/// Files on their way between two machines: two servers here, joined by an
/// `ssh` that is slow and can be cut.
@Suite(.serialized) struct TransferTests {
    typealias Harness = ServerTests.Harness

    final class Two {
        let pair: RemoteTests.Pair
        let ssh: String
        var here: Harness { pair.here }
        var there: Harness { pair.there }

        /// `pause`: between two pieces of 16 KB, in seconds.
        init(pause: Double = 0.004, far: [String: String] = [:]) throws {
            // The grace is short, and the server here goes the slow way too.
            let slow = "/tmp/cxt-slow-\(UUID().uuidString.prefix(8))"
            ssh = slow
            pair = try RemoteTests.Pair(env: ["CX_SSH": slow, "CX_TRANSFER_GRACE": "0.3", "CX_STALL": "2", "CX_LARGE_FILE": "3000000"], far: far)
            let step = "while (sysread STDIN, $b, 16384) { syswrite STDOUT, $b or exit; select undef, undef, undef, \(pause) }"
            try Harness.script("""
            #!/bin/sh
            [ ! -e '\(slow)-down' ] || { echo "Network is down" >&2; exit 255; }
            # Frozen, it would keep open for good what `cx` said its errors to.
            exec 2>/dev/null
            perl -e '\(step)' '\(slow)' | '\(pair.ssh)' "$@" | perl -e '\(step)' '\(slow)'
            """, at: slow)
        }
        deinit { for f in [ssh, ssh + "-down"] { try? FileManager.default.removeItem(atPath: f) } }

        /// Asleep, it closes nothing: whatever is connected just hangs.
        func cut(asleep: Bool = false) throws {
            try Data().write(to: URL(fileURLWithPath: ssh + "-down"))
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            p.arguments = [asleep ? "-STOP" : "-9", "-f", "perl.*\(ssh)"]
            try p.run(); p.waitUntilExit()
        }
        func mend() throws { try FileManager.default.removeItem(atPath: ssh + "-down") }

        var env: [String: String] { ["CX_SSH": ssh, "CX_LARGE_FILE": "3000000", "CX_STALL": "2"] }
        /// Starts a copy and gives it, and what it says.
        func copy(_ a: String...) throws -> (process: Process, out: Pipe) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: Harness.bin + "/cx")
            p.arguments = ["cp"] + a
            p.currentDirectoryURL = here.dir
            p.environment = here.env.merging(env) { $1 }.merging(["CX_SOCKET": here.socket, "HOME": here.dir.path]) { $1 }
            p.standardOutput = out; p.standardError = out
            try p.run()
            last = (p, out)
            return (p, out)
        }
        private var last: (process: Process, out: Pipe)?
        func said(_ c: (process: Process, out: Pipe)) -> String {
            c.process.waitUntilExit()
            return String(decoding: c.out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        func only(_ h: Harness) throws -> Cx.Transfer? { try h.call(.init(op: .transfers)).transfers?.last }
        @discardableResult func waitFor(_ h: Harness, _ what: String, _ test: @escaping (Cx.Transfer) -> Bool) throws -> Cx.Transfer {
            do { try h.wait(what) { try self.only(h).map(test) ?? false } } catch {
                let t = try only(h)
                throw CxSocket.Failure("\(error) \(h === here ? "here" : "there"): \(t.map { "\($0.state) \($0.moved) \($0.reason ?? "")" } ?? "nothing")"
                    + (last.map { $0.process.isRunning ? ", and it goes on" : ", and it said: \(said($0))" } ?? ""))
            }
            return try #require(try only(h))
        }
        func order(_ h: Harness, _ o: Cx.TransferOrder) throws {
            var r = Cx.Request(op: .transfers, id: try #require(try only(h)).id)
            r.text = o.rawValue
            let a = try h.call(r)
            #expect(a.ok, "\(a.error ?? "")")
        }
        func make(_ path: String, _ size: Int, in h: Harness) throws -> Data {
            var x = UInt32(truncatingIfNeeded: size) | 1
            let d = Data((0..<size).map { _ in x = x &* 1_664_525 &+ 1_013_904_223; return UInt8(x >> 24) })
            let u = h.dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: u)
            return d
        }
        func read(_ path: String, in h: Harness) -> Data? { FileManager.default.contents(atPath: h.dir.path + "/" + path) }
        func parts(_ h: Harness, _ dir: String = "") -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: h.dir.path + "/" + dir)) ?? []).filter { $0.hasPrefix(".part-") }
        }
    }

    /// Whoever is sent something hears of it, also if it was there at once. Who
    /// sends it knows.
    @Test func theOtherMachineHearsOfAQuickOne() throws {
        let t = try Two()
        _ = try t.make("small", 1000, in: t.here); _ = try t.make("none", 0, in: t.here); _ = try t.make("theirs", 1000, in: t.there)
        for n in ["small", "none"] {
            #expect(t.said(try t.copy(n, "box:in/")).hasSuffix("/in/\(n)\n"))
            let a = try #require(try t.only(t.there))
            #expect(a.name == n && a.state == .done && a.isIncoming && a.paths?.first?.hasSuffix("/in/\(n)") == true)
        }
        #expect(try t.only(t.here) == nil)
        // And here, if it comes here.
        #expect(t.said(try t.copy("box:theirs", "in/")).hasSuffix("/in/theirs\n"))
        #expect(try t.only(t.here)?.name == "theirs")
        #expect(try t.only(t.there)?.name == "none")
        // What a program puts aside is nobody's news.
        for to in ["box:.cache/x/", "box:/tmp/\(UUID().uuidString)"] { _ = t.said(try t.copy("small", to)) }
        #expect(try t.only(t.there)?.name == "none")
    }

    @Test func bothMachinesSeeIt() throws {
        let t = try Two()
        let d = try t.make("big", 8_000_000, in: t.here)
        let c = try t.copy("big", "box:in/")
        let a = try t.waitFor(t.here, "it, here") { $0.moved > 0 }
        #expect(a.name == "big" && a.to == "box" && a.from == nil && a.bytes == 8_000_000 && a.state == .running && a.job == nil)
        let b = try t.waitFor(t.there, "it, there") { $0.speed != nil }
        #expect(b.id == a.id && b.to == nil && b.from?.isEmpty == false && b.isIncoming)
        // Nothing is there by its name before all of it is.
        #expect(t.read("in/big", in: t.there) == nil && t.parts(t.there, "in").count == 1)
        #expect(t.said(c) == t.there.dir.path + "/in/big\n" || c.process.terminationStatus == 0)
        #expect(t.read("in/big", in: t.there) == d && t.parts(t.there, "in").isEmpty)
        #expect(try t.waitFor(t.there, "its end") { $0.state == .done }.paths?.first?.hasSuffix("/in/big") == true)
        #expect(try t.waitFor(t.here, "its end") { $0.state == .done }.fraction == 1)
        #expect(try t.here.cx(["transfers"], env: t.env).out.contains("done"))
        #expect(try t.here.cx(["transfers", "clear"], env: t.env).code == 0)
        #expect(try t.only(t.here) == nil)
    }

    /// From the machine it goes to, which has no other way to the one it is from.
    @Test func pausedItRestsAndGoesOnFromThere() throws {
        let t = try Two(), d = try t.make("big", 8_000_000, in: t.here)
        let c = try t.copy("big", "box:in/")
        try t.waitFor(t.there, "some of it") { $0.moved > 1_000_000 }
        try t.order(t.there, .pause)
        try t.waitFor(t.here, "pause") { $0.state == .paused }
        // What was on its way is written yet.
        usleep(700_000)
        let part = "in/" + (try #require(t.parts(t.there, "in").first)), was = try #require(t.read(part, in: t.there)).count
        let number = try FileManager.default.attributesOfItem(atPath: t.there.dir.path + "/" + part)[.systemFileNumber] as? Int
        usleep(700_000)
        #expect(t.read(part, in: t.there)?.count == was && was > 500_000 && was < d.count && c.process.isRunning)
        try t.order(t.there, .resume)
        // Not from the start: the first thing told is past what there was.
        let next = try t.waitFor(t.there, "more of it") { $0.state == .running && $0.speed != nil }
        #expect(next.moved >= Int64(was) - 65536 - 16384)
        _ = t.said(c)
        #expect(c.process.terminationStatus == 0 && t.read("in/big", in: t.there) == d)
        let after = try FileManager.default.attributesOfItem(atPath: t.there.dir.path + "/in/big")[.systemFileNumber] as? Int
        #expect(after == number)
    }

    @Test func aFileThatHasChangedBeginsAnew() throws {
        let t = try Two()
        _ = try t.make("big", 6_000_000, in: t.here)
        let c = try t.copy("big", "box:")
        try t.waitFor(t.here, "some of it") { $0.moved > 1_000_000 }
        try t.order(t.here, .pause)
        try t.waitFor(t.here, "pause") { $0.state == .paused }
        let d = try t.make("big", 5_000_001, in: t.here)
        try t.order(t.here, .resume)
        #expect(t.said(c).hasSuffix("/big\n"))
        #expect(t.read("big", in: t.there) == d)
    }

    @Test(arguments: [true, false]) func stoppedNothingOfItStays(_ bySignal: Bool) throws {
        let t = try Two()
        _ = try t.make("big", 8_000_000, in: t.here)
        let old = try t.make("big", 10, in: t.there)
        let c = try t.copy("big", "box:")
        try t.waitFor(t.there, "some of it") { $0.moved > 500_000 }
        if bySignal { c.process.terminate() } else { try t.order(t.there, .stop) }
        c.process.waitUntilExit()
        #expect(c.process.terminationStatus != 0)
        try t.waitFor(t.there, "its end") { $0.state == .stopped }
        try t.waitFor(t.here, "its end") { $0.state == .stopped }
        #expect(t.parts(t.there).isEmpty && t.read("big", in: t.there) == old)
        // Over, but it can be had after all, from where it was asked for.
        #expect(try t.only(t.here)?.canRestart == true && t.only(t.there)?.canRestart == nil)
        try t.order(t.here, .resume)
        try t.waitFor(t.here, "all of it") { $0.state == .done }
        #expect(t.read("big", in: t.there)?.count == 8_000_000)
    }

    /// For a script it has failed; for the user it is only paused.
    @Test(arguments: [false, true]) func aLostConnectionIsAPause(_ fetches: Bool) throws {
        let t = try Two(), from = fetches ? t.there : t.here, to = fetches ? t.here : t.there
        let d = try t.make("big", 8_000_000, in: from)
        let c = fetches ? try t.copy("box:big", "in/") : try t.copy("big", "box:in/")
        try t.waitFor(t.there, "some of it") { $0.moved > 2_000_000 }
        try t.cut()
        #expect(t.said(c).contains("cx transfers resume") && c.process.terminationStatus == 1)
        for h in [t.here, t.there] { #expect(try t.waitFor(h, "a pause") { $0.state == .paused }.reason != nil) }
        #expect(t.read("in/big", in: to) == nil)
        try t.mend()
        // From the other machine, as soon as this one has got through to it.
        usleep(500_000)
        try t.order(t.there, .resume)
        let next = try t.waitFor(t.here, "more of it") { $0.state == .running && $0.speed != nil }
        #expect(next.moved > 1_500_000)
        try t.waitFor(t.here, "all of it") { $0.state == .done }
        #expect(t.read("in/big", in: to) == d && t.parts(to, "in").isEmpty)
        try t.waitFor(t.there, "word of it") { $0.state == .done }
    }

    /// Nothing is closed, so nothing but silence tells of it.
    @Test func aMachineThatFallsAsleepIsMissed() throws {
        let t = try Two(), d = try t.make("big", 8_000_000, in: t.here)
        let c = try t.copy("big", "box:in/")
        try t.waitFor(t.there, "some of it") { $0.moved > 2_000_000 }
        try t.cut(asleep: true)
        let said = t.said(c)
        #expect(said.contains("box no longer answers") && said.contains("cx transfers resume") && c.process.terminationStatus == 1)
        #expect(try t.only(t.here)?.state == .paused && t.read("in/big", in: t.there) == nil)
        // Awake again, its server hasn't missed the old connection yet.
        try t.mend()
        try t.order(t.here, .resume)
        #expect(try t.waitFor(t.here, "more of it") { $0.state == .running && $0.speed != nil }.moved > 1_500_000)
        try t.waitFor(t.here, "all of it") { $0.state == .done }
        #expect(t.read("in/big", in: t.there) == d && t.parts(t.there, "in").isEmpty)
        try t.waitFor(t.there, "word of it") { $0.state == .done }
        try t.cut()
    }

    @Test func oneThatWaitsGoesOnByItself() throws {
        let t = try Two(), d = try t.make("big", 6_000_000, in: t.there)
        let c = try t.copy("--wait", "box:big", "got")
        try t.waitFor(t.here, "some of it") { $0.moved > 1_000_000 }
        try t.cut()
        #expect(try t.waitFor(t.here, "a pause") { $0.state == .paused }.reason != nil && c.process.isRunning)
        try t.mend()
        #expect(try t.here.cx(["transfers", "resume"], env: t.env).code == 0)
        #expect(t.said(c).hasSuffix("/got\n") && t.read("got", in: t.here) == d)
    }

    @Test func itOutlivesTheServer() throws {
        let t = try Two(), d = try t.make("big", 8_000_000, in: t.there)
        let c = try t.copy("box:big", "got")
        try t.waitFor(t.here, "some of it") { $0.moved > 2_000_000 }
        try t.order(t.here, .pause)
        try t.waitFor(t.here, "pause") { $0.state == .paused }
        sysKill(c.process.processIdentifier, SIGKILL)
        c.process.waitUntilExit()
        usleep(300_000)
        try t.here.replaceServer(SIGTERM)
        #expect(try t.only(t.here)?.state == .paused)
        try t.order(t.here, .resume)
        try t.waitFor(t.here, "all of it") { $0.state == .done }
        #expect(t.read("got", in: t.here) == d)
    }

    /// A large file in a folder goes on in its middle; of the rest, whole files.
    @Test func aFolderGoesOnToo() throws {
        let t = try Two()
        var all: [String: Data] = [:]
        for i in 0..<30 { all["d/s \(i)'/f\(i)"] = try t.make("d/s \(i)'/f\(i)", 100_000, in: t.here) }
        all["d/movie"] = try t.make("d/movie", 4_000_000, in: t.here)
        try FileManager.default.createSymbolicLink(atPath: t.here.dir.path + "/d/link", withDestinationPath: "movie")
        try FileManager.default.setAttributes([.posixPermissions: 0o750, .modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: t.here.dir.path + "/d/movie")
        let c = try t.copy("-r", "--wait", "d", "box:in/")
        for (n, held) in [(Int64(2_000_000), false), (5_000_000, true)] {
            try t.waitFor(t.here, "\(n)") { $0.moved > n }
            if held {
                try t.order(t.here, .pause)
                try t.waitFor(t.here, "pause") { $0.state == .paused }
                // The piece that was under way when it was paused still counts.
                let was = try #require(try t.only(t.here)).moved
                usleep(600_000)
                #expect(try #require(try t.only(t.here)).moved <= was + 1 << 17)
                try t.order(t.here, .resume)
                try t.waitFor(t.here, "more") { $0.moved > n + 300_000 }
            }
            try t.cut()
            try t.waitFor(t.here, "a pause") { $0.state == .paused }
            #expect(t.read("in/d/movie", in: t.there) == nil)
            try t.mend()
            try t.order(t.here, .resume)
            #expect(try t.waitFor(t.here, "more of it") { $0.state == .running && $0.speed != nil }.moved > n - 500_000)
        }
        #expect(t.said(c) == t.there.dir.path + "/in/d\n" || c.process.terminationStatus == 0)
        for (path, d) in all { #expect(t.read("in/" + path, in: t.there) == d, "\(path)") }
        let a = try FileManager.default.attributesOfItem(atPath: t.there.dir.path + "/in/d/movie")
        #expect(a[.posixPermissions] as? Int == 0o750 && (a[.modificationDate] as? Date)?.timeIntervalSince1970 == 1_600_000_000)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: t.there.dir.path + "/in/d/link") == "movie")
        #expect(t.parts(t.there, "in").isEmpty)
    }

    @Test func aFolderJoinsTheOneThatIsThere() throws {
        let t = try Two(pause: 0)
        let new = try t.make("d/a\\b", 10, in: t.here), kept = try t.make("in/d/kept", 20, in: t.there)
        #expect(t.said(try t.copy("-r", "d", "box:in/")).hasSuffix("/in/d\n"))
        #expect(t.read("in/d/a\\b", in: t.there) == new && t.read("in/d/kept", in: t.there) == kept && t.parts(t.there, "in").isEmpty)
    }

    @Test func severalAreOneTransfer() throws {
        let t = try Two()
        let a = try t.make("a", 3_000_000, in: t.here), b = try t.make("b", 3_000_000, in: t.here)
        let c = try t.copy("a", "b", "box:in")
        let one = try t.waitFor(t.here, "the second") { $0.moved > 3_500_000 }
        #expect(one.name == "2 files" && one.bytes == 6_000_000)
        try t.order(t.here, .pause)
        try t.waitFor(t.here, "pause") { $0.state == .paused }
        try t.order(t.here, .resume)
        #expect(t.said(c).split(separator: "\n").count == 2)
        #expect(t.read("in/a", in: t.there) == a && t.read("in/b", in: t.there) == b)
    }

    /// A machine that lists files outside of the folder it was asked for, which
    /// large ones would be written to by name.
    /// What a drop does: to a folder of its own that isn't there yet, whichever
    /// machines the two are, and it says where each went.
    @Test func aDropIsCarriedEitherWay() throws {
        let t = try Two(pause: 0)
        let one = try t.make("a b/one", 10, in: t.there), two = try t.make("-two.txt", 2000, in: t.there)
        let from = ["box:\(t.there.dir.path)/a b", "box:\(t.there.dir.path)/-two.txt"]
        for (h, to) in [(t.here, "\(t.here.dir.path)/new/x/"), (t.there, "box:\(t.there.dir.path)/new/x/")] {
            let c = try t.copy("-r", "--wait", from[0], from[1], to), said = t.said(c)
            #expect(c.process.terminationStatus == 0 && said.split(separator: "\n").map { ($0 as NSString).lastPathComponent } == ["a b", "-two.txt"], "\(said)")
            #expect(t.read("new/x/a b/one", in: h) == one && t.read("new/x/-two.txt", in: h) == two)
        }
    }

    @Test func aFolderCantLeadOutOfItself() throws {
        let evil = "/tmp/cxt-evil-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: evil, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: evil) }
        try Harness.script("""
        #!/bin/sh
        /usr/bin/stat "$@" || exit 1
        case "$PWD" in */d) echo "81a4 4000000 1600000000 1600000000 ./../../pwned" ;; esac
        """, at: evil + "/stat")
        let t = try Two(pause: 0, far: ["PATH": evil + ":/usr/bin:/bin"])
        _ = try t.make("d/a", 10, in: t.there)
        _ = try t.make("pwned", 4_000_000, in: t.there)
        try FileManager.default.createDirectory(atPath: t.here.dir.path + "/x/y", withIntermediateDirectories: true)
        let c = try t.copy("-r", "box:d", "x/y/")
        #expect(t.said(c).contains("not in it") && c.process.terminationStatus != 0)
        #expect(t.read("pwned", in: t.here) == nil && t.read("x/pwned", in: t.here) == nil && t.parts(t.here, "x/y").isEmpty)
    }

    /// One that says it is small and then never ends: it is seen, and is over.
    @Test func moreThanWasSaidIsNotTakenForever() throws {
        let evil = "/tmp/cxt-evil-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: evil, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: evil) }
        try Harness.script("#!/bin/sh\nexec /bin/cat /dev/zero\n", at: evil + "/cat")
        let t = try Two(pause: 0, far: ["PATH": evil + ":/usr/bin:/bin"])
        _ = try t.make("a", 10, in: t.there)
        let c = try t.copy("box:a", "b")
        #expect(t.said(c).contains("far more arrives") && c.process.terminationStatus != 0)
        #expect(t.read("b", in: t.here) == nil && t.parts(t.here).isEmpty)
    }

    @Test func pathsInAFolder() {
        for good in [".", "./a", "./a/b c", "./..a", "./a../b"] { #expect(Cx.Transfer.isInside(good), "\(good)") }
        for bad in ["", "/", "/etc/x", "a", "..", "../a", "./..", "./../a", "./a/../../b", "./a/..", "./a//b", "./", "././a"] { #expect(!Cx.Transfer.isInside(bad), "\(bad)") }
        var t = Cx.Transfer(name: "x")
        t.bytes = .max; t.moved = .min; t.speed = 1e300; t.state = .running
        #expect(t.counted.bytes == Cx.Transfer.most && t.counted.moved == 0 && t.counted.secondsLeft != nil)
    }

    @Test func keptApartNothingIsReplaced() throws {
        let t = try Two(pause: 0)
        let new = try t.make("a b.txt", 70_000, in: t.there), old = try t.make("in/a b.txt", 20, in: t.here)
        for n in ["a b 2.txt", "a b 3.txt"] {
            #expect(t.said(try t.copy("--keep", "box:a b.txt", "in/a b.txt")) == t.here.dir.path + "/in/\(n)\n")
            #expect(t.read("in/" + n, in: t.here) == new)
        }
        #expect(t.read("in/a b.txt", in: t.here) == old && t.parts(t.here, "in").isEmpty)
        // A folder of that name isn't gone into.
        try FileManager.default.createDirectory(atPath: t.here.dir.path + "/to/a b.txt", withIntermediateDirectories: true)
        #expect(t.said(try t.copy("--keep", "box:a b.txt", "to/")).hasSuffix("/to/a b 2.txt\n") && t.read("to/a b 2.txt", in: t.here) == new)
        #expect(t.said(try t.copy("--keep", "box:a b.txt", "in/new")).hasSuffix("/in/new\n") && t.read("in/new", in: t.here) == new)
    }

    /// A machine may name any file as the part of its transfer.
    @Test func onlyAPartIsTakenAway() throws {
        let h = try Harness(), file = h.dir.path + "/precious"
        try Data("x".utf8).write(to: URL(fileURLWithPath: file))
        var t = Cx.Transfer(id: "0123456789", name: "x")
        t.part = file
        var r = Cx.Request(op: .transfers, id: t.id)
        r.text = "tell"; r.transfer = t; r.teller = .init(end: .to, teller: "a")
        #expect(try h.call(r).ok)
        try h.wait("the pause") { try h.call(.init(op: .transfers)).transfers?.first?.state == .paused }
        r = .init(op: .transfers, id: t.id)
        r.text = "stop"
        #expect(try h.call(r).transfers?.first?.state == .stopped)
        usleep(200_000)
        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func wordsForATransfer() {
        #expect(TransferWords.sizes(6_100_000, of: 14_200_000) == "6.1 of 14.2 MB")
        #expect(TransferWords.sizes(900, of: 14_200) == "900 B of 14.2 KB")
        #expect(TransferWords.left(0.2) == "1 s" && TransferWords.left(90) == "2 min" && TransferWords.left(3700) == "1 h 1 min")
        var s = TransferSpeed()
        let now = ContinuousClock.now
        s.measure(0, now: now); s.measure(10, now: now + .milliseconds(100)); s.measure(1000, now: now + .seconds(1))
        #expect(s.value == 1000)
    }
}
