import CxCore
import CxSys
import Foundation

/// A block that is a program in any language. It reads what is asked of it from
/// its input and answers on its output, a line of JSON each. It is judged by
/// the same rules as a Lua file, which is why it isn't left to the server.
final class ProgramHost {
    private let path: String, type: String, pid: pid_t, fd: Int32
    private var waiting: Data = Data()
    private var state: [String: LuaValue] = [:]
    /// The methods of the calls it hasn't answered.
    private var calls: [Int: String] = [:]
    private static let most = 8 << 20

    init(_ path: String, type: String) throws {
        let grant = PluginGrant.of(path)
        LuaCommands.shared.grant = grant
        // What a program does can't be seen from here, let alone be limited.
        if let no = grant?.refusal(.run, type) { throw LuaFailure(text: no) }
        self.path = path; self.type = type
        var fd: Int32 = -1
        let env = ProcessInfo.processInfo.environment.map { "\($0)=\($1)" }
        pid = withCStrings([path]) { a in withCStrings(env) { e in cx_spawn_piped(path, a, e, &fd, nil) } }
        guard pid > 0 else {
            let why = errno == ENOEXEC ? "it needs a first line such as #!/usr/bin/env python3" : String(cString: strerror(errno))
            throw LuaFailure(text: "cannot start \(path): \(why)")
        }
        self.fd = fd
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        signal(SIGPIPE, SIG_IGN)
    }

    /// For as long as the block is there, or its program.
    func run() throws {
        defer { end() }
        let server = BlockPipe.shared.fd
        while true {
            var fds = [pollfd(fd: server, events: Int16(POLLIN), revents: 0), pollfd(fd: fd, events: Int16(POLLIN), revents: 0)]
            guard poll(&fds, 2, -1) >= 0 else { if errno == EINTR { continue }; return }
            // What it said comes first: it may be the answer to what is asked next.
            if fds[1].revents != 0, try !hear() { throw LuaFailure(text: "its program ended") }
            if fds[0].revents != 0 {
                guard let asked = BlockPipe.shared.frames() else { return }
                for d in asked { note(d); tell(d) }
            }
        }
    }

    private func tell(_ d: Data) { _ = CxSocket.writeAll(fd, d + Data([0x0A])) }

    private func note(_ d: Data) {
        guard let a = try? JSONDecoder().decode(LuaValue.self, from: d) else { return }
        if case .table(let t)? = a["open"]?["state"] { state = t }
        if let n = a["call"]?.line { calls[n] = a["method"]?.string }
    }

    /// False at its end.
    private func hear() throws -> Bool {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        if n < 0, errno == EINTR || errno == EAGAIN { return true }
        guard n > 0 else { return false }
        waiting.append(contentsOf: buf[0..<n])
        while let i = waiting.firstIndex(of: 0x0A) {
            let line = Data(waiting[waiting.startIndex..<i])
            waiting = Data(waiting[(i + 1)...])
            if line.contains(where: { $0 > 0x20 }) { try said(line) }
        }
        guard waiting.count <= Self.most else { throw LuaFailure(text: "it wrote \(Self.most >> 20) MB without an end of line") }
        return true
    }

    private func said(_ line: Data) throws {
        guard let v = try? JSONDecoder().decode(LuaValue.self, from: line), case .table(let t) = v else {
            return complain("no line of JSON: " + String(decoding: line.prefix(200), as: UTF8.self))
        }
        // Without a contract there is no block, and no reason to go on.
        if case .table(var c)? = t["contract"] {
            c["type"] = .string(type)
            _ = try BlockPipe.shared.perform("block-contract", .table(c))
        }
        do {
            func pass(_ name: String, _ a: [String: LuaValue]) throws {
                // As for Lua: what is asked of the server is asked of the limits too.
                _ = try LuaCommands.shared.perform(name, .table(a), on: nil).get()
            }
            if let new = t["state"] {
                guard case .table(let kept) = try BlockPipe.shared.perform("block-state", .table(["state": new])) else { return }
                for (k, v) in kept { if case .null = v { state[k] = nil } else { state[k] = v } }
            }
            if t["opened"]?.isTrue == true { try pass("block-opened", ["state": .table(state)]) }
            if let n = t["answer"]?.line {
                guard let method = calls.removeValue(forKey: n) else { throw LuaFailure(text: "nobody asked for answer \(n)") }
                try pass("block-answer", ["call": .int(n), "method": .string(method), "result": t["result"] ?? .null, "error": t["error"] ?? .null])
            }
            if let e = t["event"] { try pass("block-tell", ["name": e, "data": t["data"] ?? .null]) }
            if case .table(let p)? = t["start"] { try pass("block-start-program", p) }
            if let s = t["type"] { try pass("block-type", ["text": s]) }
            if t["stop"]?.isTrue == true { try pass("block-stop", [:]) }
            if t["close"]?.isTrue == true { try pass("block-close", [:]) }
        } catch let e as LuaFailure {
            // It goes on: one wrong value is no reason to lose the rest.
            complain(e.text)
            tell((try? JSONEncoder().encode(["problem": e.text])) ?? Data("{}".utf8))
        }
    }

    private func complain(_ s: String) { CxSocket.complain(Data("\(path): \(s)\n".utf8)) }

    /// The server gives the two of us two seconds.
    private func end() {
        shutdown(fd, Int32(SHUT_WR))
        var s: Int32 = 0
        for i in 0..<30 {
            if waitpid(pid, &s, WNOHANG) != 0 { return }
            if i == 15 { kill(pid, SIGTERM) }
            usleep(50_000)
        }
        kill(pid, SIGKILL)
    }
}
