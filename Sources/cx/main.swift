import CxCore
import CxSys
import Darwin
import Foundation

func fail(_ s: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("cx: \(s)\n".utf8))
    exit(code)
}

let usage = """
usage: cx <command>

  attach <pane> [--existing]   attach this terminal, starting a shell if needed
  ls [--json]                  list running panes
  sessions [--json]            list sessions, open and detached
  read <pane>                  print a pane's screen and history
  send <pane> <text>           type text into a pane
  kill <pane>                  end a pane's shell

A pane is its full ID or a unique prefix of at least four characters.
"""

func serverPath() -> String {
    if let p = ProcessInfo.processInfo.environment["CX_SERVER"], !p.isEmpty { return p }
    var size: UInt32 = 4096
    var buf = [CChar](repeating: 0, count: 4096)
    _NSGetExecutablePath(&buf, &size)
    let me = URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath()
    return me.deletingLastPathComponent().appendingPathComponent("cxd").path
}

func currentSize() -> Cx.Size {
    var c: UInt16 = 80, r: UInt16 = 24, x: UInt16 = 0, y: UInt16 = 0
    _ = cx_get_winsize(STDIN_FILENO, &c, &r, &x, &y)
    // A terminal nobody has sized yet reports zero.
    return Cx.Size(cols: c == 0 ? 80 : c, rows: r == 0 ? 24 : r, xpix: x, ypix: y)
}

func request(_ r: Cx.Request) throws -> Cx.Reply {
    guard let fd = try CxSocket.connect() else { return Cx.Reply(ok: false, error: "no server is running") }
    defer { close(fd) }
    return try CxSocket.call(fd, r)
}

func resolve(_ arg: String) throws -> String {
    let ids = (try request(.init(op: .list)).panes ?? []).map(\.id)
    if ids.contains(arg) { return arg }
    let hits = arg.count >= 4 ? ids.filter { $0.lowercased().hasPrefix(arg.lowercased()) } : []
    if hits.count > 1 { fail("\(arg) matches \(hits.count) panes", 3) }
    guard let hit = hits.first else { fail("no such pane: \(arg)", 2) }
    return hit
}

nonisolated(unsafe) var winchPipe: [Int32] = [-1, -1]

func attach(_ id: String, existingOnly: Bool) throws -> Never {
    guard isatty(STDIN_FILENO) == 1 else { fail("attach needs a terminal") }
    let fd = try CxSocket.connectOrStart(server: serverPath())
    // Before the size is read, so a resize in between is not missed.
    pipe(&winchPipe)
    for f in winchPipe { _ = fcntl(f, F_SETFL, O_NONBLOCK) }
    signal(SIGWINCH) { _ in var b: UInt8 = 0; write(winchPipe[1], &b, 1) }

    var saved = termios()
    tcgetattr(STDIN_FILENO, &saved)
    var raw = saved
    cfmakeraw(&raw)
    tcsetattr(STDIN_FILENO, TCSANOW, &raw)
    func leave(_ code: Int32, _ message: String? = nil) -> Never {
        tcsetattr(STDIN_FILENO, TCSANOW, &saved)
        if let message { fail(message, code) }
        exit(code)
    }

    var req = Cx.Request(op: .attach, id: id)
    req.size = currentSize()
    req.cwd = FileManager.default.currentDirectoryPath
    req.env = ProcessInfo.processInfo.environment
    req.existingOnly = existingOnly
    guard CxSocket.writeAll(fd, try Cx.frame(json: req)) else { leave(1, "server closed the connection") }

    var parser = Cx.Parser()
    var buf = [UInt8](repeating: 0, count: 65536)
    var fds = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
               pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
               pollfd(fd: winchPipe[0], events: Int16(POLLIN), revents: 0)]
    while true {
        if poll(&fds, 3, -1) < 0 { if errno == EINTR { continue }; leave(1, "poll failed") }
        if fds[2].revents != 0 {
            while read(winchPipe[0], &buf, buf.count) > 0 {}
            _ = CxSocket.writeAll(fd, Cx.frame(.resize, currentSize().data))
        }
        if fds[1].revents != 0 {
            let n = read(STDIN_FILENO, &buf, buf.count)
            if n > 0 {
                if !CxSocket.writeAll(fd, Cx.frame(.input, Data(buf[0..<n]))) { leave(1, "server closed the connection") }
            } else if n == 0 || (errno != EINTR && errno != EAGAIN) { leave(0) }  // the terminal went away: detach
        }
        if fds[0].revents != 0 {
            let n = read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { leave(1, "lost the server") }
            parser.push(Data(buf[0..<n]))
            while let (kind, payload) = try parser.next() {
                switch kind {
                case .output: if !CxSocket.writeAll(STDOUT_FILENO, payload) { leave(0) }
                case .exit: leave(payload.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(as: Int32.self)) })
                case .detach: leave(0, "attached elsewhere")
                case .json:
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: payload)
                    if !r.ok { leave(2, r.error ?? "refused") }
                default: break
                }
            }
        }
    }
}

signal(SIGPIPE, SIG_IGN)
let args = Array(CommandLine.arguments.dropFirst())
func arg(_ i: Int) -> String { args.count > i ? args[i] : { fail(usage, 64) }() }

do {
    switch args.first {
    case "attach":
        let existing = args.contains("--existing")
        try attach(existing ? resolve(arg(1)) : arg(1), existingOnly: existing)
    case "ls":
        let r = try request(.init(op: .list))
        let panes = r.panes ?? []
        if args.contains("--json") {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            e.dateEncodingStrategy = .iso8601
            print(String(decoding: try e.encode(panes), as: UTF8.self))
        } else {
            for p in panes {
                print("\(p.id)  \(p.attached ? "attached" : "detached")  \(p.size.cols)x\(p.size.rows)  pid \(p.pid)  \(p.title ?? p.cwd ?? "")")
            }
        }
    case "sessions":
        let r = try request(.init(op: .sessions))
        if !r.ok { fail(r.error ?? "refused") }
        let all = r.sessions ?? []
        if args.contains("--json") {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            e.dateEncodingStrategy = .iso8601
            print(String(decoding: try e.encode(all), as: UTF8.self))
        } else {
            for s in all {
                print("\(s.id)  \(s.open ? "open" : "detached")  tabs \(s.tabs)  running \(s.live ?? 0)/\(s.panes.count)  \(s.name)")
            }
        }
    case "read", "kill", "send":
        var r = Cx.Request(op: .init(rawValue: args[0])!, id: try resolve(arg(1)))
        if args[0] == "send" { r.text = arg(2) }
        let reply = try request(r)
        if !reply.ok { fail(reply.error ?? "refused") }
        if let t = reply.text { print(t) }
    case nil, "help", "-h", "--help": print(usage)
    default: fail("unknown command \(args[0])\n\(usage)", 64)
    }
} catch { fail("\(error)") }
