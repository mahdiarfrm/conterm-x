import CxCore
import CxSys
import Foundation
import Testing

/// A program's own socket, which the server lends to an app that draws the
/// program itself. The program here is this test.
@Suite struct StreamTests {
    typealias Harness = ServerTests.Harness

    static let own = #"""
    return {
      api = 2,
      about = "A program with a socket.",
      takes = { { "at", "text", "Where it is", required = true } },
      state = { { "at", "text", "Where it is" } },
      streams = { own = { "Whatever it says", at = "at" } },
      terminal = function(self) return "echo up; while read x; do echo \"got $x\"; done" end,
      open = function(self, args) self:set { at = args.at } end,
    }
    """#

    /// What listens there, as the program would.
    final class Listener {
        let path: String, fd: Int32
        init(_ path: String) throws {
            self.path = path
            fd = cx_socket()
            #expect(try CxSocket.withAddress(path) { bind(fd, $0, $1) } == 0)
            listen(fd, 8)
        }
        deinit { close(fd); unlink(path) }
        func accepted() throws -> Int32 {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            try #require(poll(&p, 1, 5000) > 0)
            let c = accept(fd, nil, nil)
            #if canImport(Darwin)
            var on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
            #endif
            return c
        }
    }
    private func read(_ fd: Int32, _ n: Int) -> Data {
        var all = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while all.count < n {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 5000) > 0 else { break }
            #if canImport(Darwin)
            let got = Darwin.read(fd, &buffer, min(buffer.count, n - all.count))
            #else
            let got = Glibc.read(fd, &buffer, min(buffer.count, n - all.count))
            #endif
            guard got > 0 else { break }
            all.append(contentsOf: buffer[0..<got])
        }
        return all
    }

    private func opened(env: [String: String] = [:]) throws -> (Harness, String, String) {
        let h = try Harness(home: true, env: env), dir = h.dir.path + "/.config/conterm-x/blocks", at = h.dir.path + "/own.sock"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try Self.own.write(toFile: dir + "/own.lua", atomically: true, encoding: .utf8)
        return (h, try open(h, at: at), at)
    }
    private func open(_ h: Harness, at: String) throws -> String {
        var r = Cx.Request(op: .block)
        r.block = .init(.open, type: "own", args: .object(["at": .text(at)]), session: try h.start().session)
        let a = try h.call(r)
        return try #require(a.block, "\(a.error ?? "")")
    }
    private func ask(_ h: Harness, _ id: String, _ name: String = "own", _ size: Cx.Size = .init(cols: 90, rows: 30)) throws -> ServerTests.Attached {
        let a = ServerTests.Attached(fd: try #require(try CxSocket.connect(h.socket)))
        var r = Cx.Request(op: .attach, id: id)
        r.stream = name; r.size = size
        _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
        return a
    }
    private func answer(_ a: ServerTests.Attached) throws -> Cx.Reply {
        let (kind, d) = try #require(try a.next())
        #expect(kind == .json)
        return try JSONDecoder().decode(Cx.Reply.self, from: d)
    }
    private func viewers(_ a: ServerTests.Attached) throws -> Int32 {
        while let (kind, d) = try a.next() {
            if kind == .viewers { return d.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(as: Int32.self)) } }
            #expect(kind != .output, "the terminal's output isn't for it")
        }
        throw CxSocket.Failure("nothing about viewers")
    }

    @Test func itGoesBothWays() throws {
        let (h, id, at) = try opened(), a = try ask(h, id)
        // The program is slow to listen.
        usleep(300_000)
        let l = try Listener(at)
        #expect(try answer(a).ok)
        let c = try l.accepted()
        defer { close(c) }
        #expect(try viewers(a) == 0)
        a.type("question")
        #expect(String(decoding: read(c, 8), as: UTF8.self) == "question")
        _ = CxSocket.writeAll(c, Data("answer".utf8))
        #expect(try a.until("answer") == Data("answer".utf8))
        // It is one that shows the pane, and says how large it is.
        let p = try #require(try h.call(.init(op: .list)).panes?.first { $0.id == id })
        #expect(p.attached && p.size.cols == 90 && p.size.rows == 30)
        let session = try #require(p.session)
        #expect(try h.call(.init(op: .session, id: session)).sessions?.first?.streams == [id: ["own"]])
        _ = CxSocket.writeAll(a.fd, Cx.frame(.resize, Cx.Size(cols: 70, rows: 20).data))
        try h.wait("the new size") { try h.call(.init(op: .list)).panes?.first { $0.id == id }?.size.cols == 70 }
    }

    /// Or it would show the terminal first, and the program a moment later.
    @Test func aWindowIsToldWithThePane() throws {
        let (h, _, _) = try opened()
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        _ = CxSocket.writeAll(fd, try Cx.frame(json: Cx.Request(op: .watch)))
        var r = Cx.Request(op: .block)
        r.block = .init(.open, type: "own", args: .object(["at": .text(h.dir.path + "/other.sock")]), session: try h.start().session)
        let id = try #require(try h.call(r).block)
        var frames = Cx.Parser()
        while true {
            let d = read(fd, 1)
            try #require(!d.isEmpty, "the pane has no place")
            frames.push(d)
            guard let (kind, payload) = try frames.next(), kind == .event else { continue }
            let e = try JSONDecoder().decode(Cx.Event.self, from: payload)
            guard e.event == .placed, e.pane == id else { continue }
            #expect(e.placement?.streams == ["own"] && e.change?.placement?.streams == ["own"])
            return
        }
    }

    /// Who draws the program is told whether anybody sees its terminal, so that
    /// it can leave that empty.
    @Test func itIsToldWhoLooksAtTheTerminal() throws {
        let (h, id, at) = try opened(), l = try Listener(at), a = try ask(h, id)
        #expect(try answer(a).ok)
        let c = try l.accepted()
        defer { close(c) }
        #expect(try viewers(a) == 0)
        do {
            let t = try h.attach(id)
            #expect(try viewers(a) == 1)
            t.type("one\r")
            _ = try t.until("got one")
        }
        #expect(try viewers(a) == 0)
        // Reading what is on the screen is looking at it, for a while.
        #expect(try h.text(id).contains("got one"))
        #expect(try viewers(a) == 1)
        #expect(try h.text(id).contains("got one"))
        #expect(try viewers(a) == 0)
        // A preview takes it as it is: the next thing to be heard is of a terminal.
        var r = Cx.Request(op: .read, id: id)
        r.asIs = true
        #expect(try h.call(r).text?.contains("got one") == true)
        let t = try h.attach(id)
        #expect(try viewers(a) == 1)
        t.type("two\r")
        _ = try t.until("got two")
    }

    /// More than the other side takes at once; who sends it waits.
    @Test func aLotArrivesWhole() throws {
        let (h, id, at) = try opened(), l = try Listener(at), a = try ask(h, id)
        #expect(try answer(a).ok)
        let c = try l.accepted()
        defer { close(c) }
        let all = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        let sends = Thread { _ = CxSocket.writeAll(c, all) }
        sends.start()
        usleep(500_000)
        var got = Data()
        while got.count < all.count, let (kind, d) = try a.next() { if kind == .output { got.append(d) } }
        #expect(got == all)
        let fd = a.fd
        let types = Thread {
            for i in stride(from: 0, to: all.count, by: 1 << 20) { _ = CxSocket.writeAll(fd, Cx.frame(.input, all[i..<min(i + 1 << 20, all.count)])) }
        }
        types.start()
        usleep(500_000)
        // The server has time for others meanwhile.
        #expect(try h.call(.init(op: .ping)).ok)
        #expect(withExtendedLifetime(a) { read(c, all.count) } == all)
    }

    @Test func itsEnd() throws {
        let (h, id, at) = try opened(), l = try Listener(at), a = try ask(h, id), b = try ask(h, id)
        #expect(try answer(a).ok)
        #expect(try answer(b).ok)
        // The program closes one connection and goes on.
        close(try l.accepted()); close(try l.accepted())
        #expect(try viewers(a) == 0)
        #expect(try a.next() == nil)
        #expect(try answer(try ask(h, id)).ok)
        // It ends, and with it the pane.
        let last = try ask(h, id)
        #expect(try answer(last).ok)
        #expect(try h.call(.init(op: .kill, id: id)).ok)
        var kinds: [Cx.Kind] = []
        while let (k, _) = try last.next() { kinds.append(k) }
        #expect(kinds.last == .exit)
    }

    @Test func whatIsNotThere() throws {
        let (h, id, _) = try opened()
        #expect(try answer(try ask(h, id, "other")).error?.contains("no stream “other”") == true)
        #expect(try answer(try ask(h, id, "terminal")).error?.contains("no stream") == true)
        #expect(try answer(try ask(h, UUID().uuidString)).ok == false)
        // Its program ends before it listens.
        let a = try ask(h, id)
        try h.waitText(id, "up")
        try h.send(id, "\u{4}")
        #expect(try answer(a).ok == false)
    }

    /// One that is too old for it, or listens at a place that can't be.
    @Test func whoNeverListens() throws {
        // Nobody has bound the path.
        let (h, id, _) = try opened(env: ["CX_STREAM_PATIENCE": "0.4"])
        #expect(try answer(try ask(h, id)).error?.contains("doesn't say where it listens") == true)
        let far = try open(h, at: "/tmp/" + String(repeating: "x", count: 200))
        #expect(try answer(try ask(h, far)).error?.contains("too long") == true)
    }

    /// Files for the user go where they typed last, an editor included.
    @Test func whatWasTypedIsTold() throws {
        let (h, id, at) = try opened(), l = try Listener(at)
        func watch(_ device: String?) throws -> ServerTests.Attached {
            let a = ServerTests.Attached(fd: try #require(try CxSocket.connect(h.socket)))
            var r = Cx.Request(op: .watch); r.device = device; r.label = device == nil ? "app" : nil
            _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
            _ = try a.next()
            return a
        }
        func hasFile(_ a: ServerTests.Attached) throws -> Bool {
            while let (kind, d) = try a.next(timeoutMS: 400) {
                if kind == .event, try JSONDecoder().decode(Cx.Event.self, from: d).event == .browse { return true }
            }
            return false
        }
        let file = h.dir.appendingPathComponent("a.png")
        try Data(count: 10).write(to: file)
        let mac = try watch(nil), phone = try watch("phone"), a = try ask(h, id)
        #expect(try answer(a).ok)
        let c = try l.accepted()
        defer { close(c) }
        var r = Cx.Request(op: .send, id: id); r.device = "phone"; r.text = " "
        _ = try h.call(r)
        // What an editor says by itself is no typing.
        a.type("hello")
        _ = read(c, 5)
        _ = try h.cx(["open", file.path])
        #expect(try hasFile(phone) && !hasFile(mac))
        _ = CxSocket.writeAll(a.fd, Cx.frame(.typed, Data()))
        a.type("x")
        _ = read(c, 1)
        _ = try h.cx(["open", file.path])
        #expect(try hasFile(mac) && !hasFile(phone))
    }

    /// After an update of the server the program is still there to be asked.
    @Test func theNextServerLendsItToo() throws {
        let (h, id, at) = try opened(), l = try Listener(at), a = try ask(h, id)
        #expect(try answer(a).ok)
        close(try l.accepted())
        try h.replaceServer()
        let b = try ask(h, id)
        #expect(try answer(b).ok)
        let c = try l.accepted()
        defer { close(c) }
        b.type("again")
        #expect(String(decoding: read(c, 5), as: UTF8.self) == "again")
    }

    @Test func aFileThatIsWrongIsToldWhy() throws {
        let h = try Harness(home: true)
        func check(_ old: String, _ new: String) throws -> String {
            let file = h.dir.path + "/own.lua"
            #expect(Self.own.contains(old))
            try Self.own.replacingOccurrences(of: old, with: new).write(toFile: file, atomically: true, encoding: .utf8)
            return try h.cx(["block", "inspect", file]).out
        }
        #expect(try check("api = 2", "api = 2").contains("Whatever it says"))
        #expect(try check("api = 2", "api = 1").contains("write api = 2"))
        #expect(try check(#", at = "at" } }"#, "} }").contains("the path of its socket"))
        #expect(try check(#"it says", at = "at""#, #"it says", at = "where""#).contains("no text in the state"))
        #expect(try check("{ own =", "{ terminal =").contains("something twice"))
        #expect(try check("terminal = function(self)", "tick = function(self)").contains("streams"))
    }
}
