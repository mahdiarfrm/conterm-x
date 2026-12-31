import CxCore
import CxSys
import Foundation

/// `cx block check`: opens a block on a server of its own, which knows nothing
/// of the user's sessions, and holds it to what its contract says. It only
/// calls what the contract calls a look; what acts is for the author to try.
func checkBlock(_ type: String, _ words: [String]) throws -> Never {
    guard host == nil else { fail("check it on the machine its file is on", 64) }
    let c = Checker(type)
    checker = c
    // However this ends: a mistake in the arguments ends it at once.
    atexit { checker?.leave() }
    c.run(words)
    if json {
        try printJSON(JSON.list(c.results.map { .object(["check": .text($0.name), "ok": .flag($0.why == nil), "text": .text($0.why ?? $0.about)]) }))
    } else {
        for r in c.results { print("\(r.why == nil ? "ok   " : "FAIL ") \(r.name)\((r.why ?? r.about).isEmpty ? "" : "  \(r.why ?? r.about)")") }
        if !c.left.isEmpty { print("\nNot called, since they do something or need arguments: \(c.left.joined(separator: ", "))") }
    }
    exit(c.results.contains { $0.why != nil } ? 1 : 0)
}

nonisolated(unsafe) private var checker: Checker?

private final class Checker {
    struct Result { var name: String, about: String, why: String? }
    private(set) var results: [Result] = []
    /// Methods that were not called.
    private(set) var left: [String] = []
    private let type: String
    /// Short, as the path of a socket has little room.
    private let folder = "/tmp/cx-check-\(UUID().uuidString.prefix(8))"
    private var socket: String { folder + "/s" }
    private var interrupted: DispatchSourceSignal?

    init(_ type: String) { self.type = type }

    /// Runs one check; false when it failed.
    @discardableResult private func check(_ name: String, _ body: () throws -> String) -> Bool {
        do { results.append(.init(name: name, about: try body(), why: nil)); return true } catch {
            results.append(.init(name: name, about: "", why: "\(error)"))
            return false
        }
    }

    private func ask(_ q: BlockRequest, seconds: Double = 15) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        let fd = try connect()
        defer { close(fd) }
        do {
            let reply = try CxSocket.call(fd, r, timeoutMS: Int32(seconds * 1000))
            guard reply.ok else { throw BlockFailure(reply.error ?? "refused") }
            return reply
        } catch is CxSocket.TimedOut { throw BlockFailure("no answer in \(Int(seconds)) seconds") }
    }

    func run(_ words: [String]) {
        do { try begin() } catch { results.append(.init(name: "server", about: "", why: "\(error)")); return }
        var contract: BlockContract?
        guard check("contract", {
            let c = try ask(.init(.inspect, type: type)).contract
            contract = c
            if let p = c?.flaw { throw BlockFailure(p) }
            return "version \(c?.api ?? 0)"
        }), let contract else { return }

        var id = ""
        guard check("open", {
            var q = BlockRequest(.open, type: type, args: arguments(words, contract.takes, contract.type), folder: FileManager.default.currentDirectoryPath)
            // A shell without a session is not kept for later.
            q.elsewhere = contract.isVisible && !isTerminal(contract) ? true : nil
            id = try ask(q).block ?? ""
            return ""
        }) else { return }

        look(id, contract, "")
        // As when the machine starts again: every program ends with it.
        if check("restart", {
            try stopServer()
            // A shell comes back for whoever wants to see it.
            if isTerminal(contract) { try attach(id) }
            for _ in 0..<150 {
                guard let b = try ask(.init(.list)).blocks?.first(where: { $0.id == id }) else { throw BlockFailure("the block is not there again") }
                if b.starting != true { return "" }
                usleep(100_000)
            }
            throw BlockFailure("the block did not start again in 15 seconds")
        }) { look(id, contract, "again: ") }

        check("close") {
            _ = try ask(.init(.close, id: id))
            for _ in 0..<50 {
                if try ask(.init(.list)).blocks?.contains(where: { $0.id == id }) != true { return "" }
                usleep(100_000)
            }
            throw BlockFailure("the block is still there after 5 seconds")
        }
    }

    private func isTerminal(_ c: BlockContract) -> Bool { c.type == BlockContract.terminal.type }
    private func attach(_ id: String) throws {
        let fd = try connect()
        defer { close(fd) }
        var r = Cx.Request(op: .attach, id: id)
        r.size = .init(cols: 80, rows: 24)
        r.env = CxTools.basicEnvironment()
        let reply = try CxSocket.call(fd, r, timeoutMS: 10_000)
        guard reply.ok else { throw BlockFailure(reply.error ?? "refused") }
    }

    /// What can be seen of it, against what it promised.
    private func look(_ id: String, _ c: BlockContract, _ when: String) {
        check(when + "state") {
            let b = try ask(.init(.inspect, id: id)).blocks?.first
            if let p = b?.problem { throw BlockFailure(p) }
            _ = try c.state.check(b?.state ?? .null, of: "the state")
            return ""
        }
        // Those of its terminal are not the file's to keep.
        let given = isTerminal(c) ? [] : c.isAttachable ? BlockContract.terminal.methods : []
        for m in c.methods where !given.contains(m) {
            guard m.effect == .look, m.page != true, !m.takes.contains(where: { $0.required == true }) else {
                if !left.contains(m.name) { left.append(m.name) }
                continue
            }
            check(when + m.name) {
                let v = try ask(.init(.call, id: id, method: m.name)).result ?? .null
                _ = try m.gives.check(v, of: "what \(m.name) gives")
                guard m.name == BlockView.method.name else { return "" }
                let view = try BlockView(v, of: c)
                if view.rows == nil, view.text == nil, view.parts == nil, view.note == nil { throw BlockFailure("the view shows nothing, and has no note that says why") }
                return view.title
            }
        }
    }

    // MARK: The server

    private func begin() throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The user's own files are read where they are; all else is new.
        let init_ = CxConfig.path
        for (k, v) in ["CX_SOCKET": socket, "CONTERM_STATE_HOME": folder, "CX_INIT": init_, "CX_BLOCK_STRICT": "1", "CX_FINISH_DELAY": "0.1"] { setenv(k, v, 1) }
        for k in ["CX_PANE", "CX_SESSION", "CX_HOST"] { unsetenv(k) }
        signal(SIGINT, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        s.setEventHandler { exit(130) }
        s.resume()
        interrupted = s
    }

    /// Ends the server and everything that ran on it, and waits for that.
    /// The log goes with the folder, so what it says last is said here.
    private func connect() throws -> Int32 {
        do { return try CxSocket.connectOrStart(server: serverPath(), path: socket) } catch {
            let log = (try? String(contentsOfFile: folder + "/cxd.log", encoding: .utf8)) ?? ""
            throw BlockFailure("its server did not start: \(log.split(separator: "\n").suffix(3).joined(separator: " / "))")
        }
    }

    private func stopServer() throws {
        guard let fd = try CxSocket.connect(socket) else { return }
        defer { close(fd) }
        var r = Cx.Request(op: .stop)
        r.on = true
        _ = try CxSocket.call(fd, r, timeoutMS: 5000)
        guard isOver(fd, within: 10) else { throw BlockFailure("its server does not end") }
    }

    func leave() {
        guard access(folder, F_OK) == 0 else { return }
        for b in (try? ask(.init(.list)).blocks) ?? [] { _ = try? ask(.init(.close, id: b.id)) }
        try? stopServer()
        try? FileManager.default.removeItem(atPath: folder)
    }
}
