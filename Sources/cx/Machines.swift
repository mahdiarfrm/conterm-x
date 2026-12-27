import CxCore
import CxSys
import Foundation

/// A connection to `on`, or to our own server.
func connection(to on: String?) throws -> Int32 {
    if let on { return try CxRemote.connect(on) }
    return try CxSocket.connectOrStart(server: serverPath())
}

func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

// MARK: Copying

/// One end of a copy: a path here, or on a machine.
struct Place {
    var host: String?
    var path: String

    /// `machine:path`, `ts://machine:path`, or a path. With `-S`, `:path` is
    /// there. A path here with a colon in it starts with `./` or `/`.
    init(_ s: String) {
        let from = s.hasPrefix(Tailscale.scheme) ? s.index(s.startIndex, offsetBy: Tailscale.scheme.count) : s.startIndex
        if let colon = s[from...].firstIndex(of: ":"), !s[from..<colon].contains("/") {
            let name = String(s[..<colon])
            path = String(s[s.index(after: colon)...])
            self.host = name.isEmpty ? host_ : name
            if name.isEmpty, host_ == nil { fail("name the machine: \(s) needs one before the colon", 64) }
            guard self.host.map(CxRemote.isValid) == true else { fail("not a host: \(name)", 64) }
            if path.isEmpty { path = "." }
        } else { path = s }
    }
    /// For `sh` there: `~` is the home folder, and nothing else is special.
    var quoted: String {
        if path == "~" { return "\"$HOME\"" }
        if path.hasPrefix("~/") { return "\"$HOME\"/" + quote(String(path.dropFirst(2))) }
        return path.hasPrefix("-") ? quote("./" + path) : quote(path)
    }
    var name: String {
        let n = (path as NSString).lastPathComponent
        return ["", ".", "..", "~", "/"].contains(n) ? "files" : n
    }
}
/// `-S`, by a name the members of `Place` don't hide.
private var host_: String? { host }

/// Runs a line of `sh` at a place, its input and output joined to a stream.
final class Far {
    let stream: CxStream
    init(_ host: String?, _ line: String) throws {
        var r = Cx.Request(op: .pipe)
        r.text = line
        stream = try CxStream.open(connection(to: host), r)
    }
    /// Runs a line to its end with nothing to read: its status and output.
    static func output(_ host: String?, _ line: String) throws -> (Int32, String) {
        let s = try Far(host, line + "\n").stream
        _ = s.send(Data())
        var all = Data()
        while let (kind, d) = s.next() {
            if kind == .json { return (try JSONDecoder().decode(Cx.Reply.self, from: d).exitCode ?? -1, String(decoding: all, as: UTF8.self)) }
            all += d
        }
        throw CxSocket.Failure("the connection was lost")
    }
    /// The reply at the end, checked.
    func finish(_ r: Cx.Reply?) throws {
        guard let r = r ?? { if case (.json, let d)? = stream.next() { return try? JSONDecoder().decode(Cx.Reply.self, from: d) }; return nil }() else {
            throw CxSocket.Failure("the connection was lost")
        }
        guard r.ok, r.exitCode ?? 0 == 0 else { throw CxSocket.Failure(r.text.flatMap { $0.isEmpty ? nil : $0 } ?? r.error ?? "it failed there") }
    }
}

/// Sizes as people write them.
func readable(_ n: Int) -> String {
    var v = Double(n), i = 0
    while v >= 1000, i < 4 { v /= 1000; i += 1 }
    return i == 0 ? "\(n) B" : String(format: "%.1f %@", v, ["", "KB", "MB", "GB", "TB"][i])
}

func copy(_ a: Arguments) throws {
    guard a.words.count > 1 else { fail("usage: cx cp [-r] FROM... TO, either as machine:path", 64) }
    let to = Place(a.words.last!), recursive = a.flags.contains("-r")
    var landed: [String] = []
    for w in a.words.dropLast() {
        let from = Place(w)
        let counts = isatty(STDERR_FILENO) == 1 && a.flags.contains("--progress")
        var sent = 0, told = Date.distantPast
        let each: (Int) -> Void = { n in
            sent += n
            guard counts, told.timeIntervalSinceNow < -0.2 else { return }
            told = Date()
            CxSocket.complain(Data("\r\(from.name)  \(readable(sent))\u{1b}[K".utf8))
        }
        landed.append(try copyOne(from, to, recursive: recursive, many: a.words.count > 2, each))
        if counts { CxSocket.complain(Data("\r\(from.name)  \(readable(sent))\u{1b}[K\n".utf8)) }
    }
    if json { try printJSON(landed) } else { for l in landed { print(l) } }
}

/// Copies one file or folder and returns where it went, as a full path there.
/// Written beside its place and moved in when it is whole.
private func copyOne(_ from: Place, _ to: Place, recursive: Bool, many: Bool, _ each: @escaping (Int) -> Void) throws -> String {
    // Both ends are `sh` run by a server, ours for a path here: one way of
    // doing it, whichever way it goes. Our own server has another folder.
    func rooted(_ p: Place) -> Place {
        guard p.host == nil, !p.path.hasPrefix("/"), !p.path.hasPrefix("~") else { return p }
        var q = p
        q.path = URL(fileURLWithPath: p.path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL.path
        if p.path.hasSuffix("/") { q.path += "/" }
        return q
    }
    let a = rooted(from), b = rooted(to)
    let source = try Far(a.host, """
    s=\(a.quoted)
    [ -e "$s" ] || { echo "$s: no such file" >&2; exit 1; }
    if [ -d "$s" ]; then
      \(recursive ? "" : "echo \"$s is a folder; use -r\" >&2; exit 1")
      echo d; cd "$s" && exec tar cf - .
    else
      [ -r "$s" ] || { echo "$s: not readable" >&2; exit 1; }
      if [ -x "$s" ]; then echo x; else echo f; fi; exec cat "$s"
    fi
    """)
    _ = source.stream.send(Data())
    // The first line says what is coming.
    var head = Data()
    while !head.contains(0x0A) {
        guard let (kind, d) = source.stream.next() else { throw CxSocket.Failure("the connection was lost") }
        if kind == .json { try source.finish(JSONDecoder().decode(Cx.Reply.self, from: d)); break }
        if d.isEmpty { try source.finish(nil); break }
        head.append(d)
    }
    let kind = String(decoding: head.prefix(1), as: UTF8.self), rest = head.dropFirst(2)
    let folder = b.path.hasSuffix("/") || many
    let sink = try Far(b.host, """
    d=\(b.quoted); n=\(quote(from.name))
    \(folder ? "mkdir -p \"$d\" || exit 1" : "")
    if [ -d "$d" ]; then d="${d%/}/$n"; fi
    \(kind == "d" ? "mkdir -p \"$d\" && cd \"$d\" && tar xf - && pwd" : """
    [ -d "$d" ] && { echo "$d is a folder" >&2; exit 1; }
    p="$d.part-$$"; trap 'rm -f "$p"' EXIT; trap 'exit 1' HUP INT TERM
    cat > "$p" \(kind == "x" ? "&& chmod +x \"$p\"" : "") || exit 1
    mv -f "$p" "$d" && cd "$(dirname "$d")" && echo "$PWD/$(basename "$d")"
    """)
    """)
    let answer = Pipe()
    let waiting = DispatchSemaphore(value: 0)
    let result = Kept()
    Thread.detachNewThread {
        let r = sink.stream.drain(to: answer.fileHandleForWriting.fileDescriptor)
        try? answer.fileHandleForWriting.close()
        result.reply = r.reply
        result.ended = r.ended
        waiting.signal()
    }
    var whole = false
    if !rest.isEmpty { each(rest.count); _ = sink.stream.send(Data(rest)) }
    while let (k, d) = source.stream.next() {
        if k == .json { break }
        if d.isEmpty { whole = true; break }
        guard sink.stream.send(d) else { break }
        each(d.count)
    }
    // Half a file must not take the place of a whole one: hang up instead.
    guard whole else { shutdown(sink.stream.fd, Int32(SHUT_RDWR)); throw CxSocket.Failure("the connection was lost; nothing was changed") }
    try source.finish(nil)
    _ = sink.stream.send(Data())
    waiting.wait()
    guard result.ended else { throw CxSocket.Failure("the connection was lost") }
    try sink.finish(result.reply)
    return String(decoding: answer.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
}
private final class Kept: @unchecked Sendable { var reply: Cx.Reply?; var ended = false }

// MARK: Ports

/// `[HOST:]PORT`, the host as the other machine sees it.
private func target(_ s: String) -> (String, UInt16) {
    let parts = s.split(separator: ":", omittingEmptySubsequences: false)
    guard let p = parts.last.flatMap({ UInt16($0) }), p > 0 else { fail("not a port: \(s)", 64) }
    let h = parts.dropLast().joined(separator: ":")
    return (h.isEmpty ? "localhost" : h, p)
}

/// Forwards until interrupted. A connection lost with the network is made
/// again by whoever uses the port; the port stays.
func forward(_ a: Arguments) throws -> Never {
    guard let there = host else { fail("name the machine: cx -S HOST forward PORT", 64) }
    let (h, port) = target(a.word(0))
    let other = a.values["--to"]?.last.map(target)
    if a.flags.contains("--share") {
        // The machine's port, joined to one here.
        let (mine, minePort) = (other ?? (h, port))
        var r = Cx.Request(op: .lend)
        r.port = port
        var told = false
        while true {
            do {
                let s = try CxStream.open(CxRemote.connect(there, unattended: told), r)
                if !told { print("\(CxRemote.display(there)) port \(port) is \(mine):\(minePort) here"); fflush(stdout); told = true }
                while let (kind, d) = s.next() {
                    guard kind == .event, let e = try? JSONDecoder().decode(Cx.Event.self, from: d), e.event == .connection, let id = e.text else { continue }
                    Thread.detachNewThread {
                        let c = cx_tcp_connect(mine, minePort, 10_000)
                        guard c >= 0 else { return }
                        guard let fd = try? CxRemote.connect(there, unattended: true),
                              let s = try? CxStream.open(fd, .init(op: .answer, id: id)) else { close(c); return }
                        s.join(c)
                    }
                }
                close(s.fd)
            } catch { if !told { throw error } }
            sleep(3)
        }
    }
    // Asked once first, so a machine that can't be reached is said at once.
    guard try ask(.init(op: .ping), timeout: 15).ok else { fail("no answer") }
    let wanted = other?.1 ?? port
    var listener = cx_tcp_listen("127.0.0.1", wanted)
    if listener < 0, other == nil { listener = cx_tcp_listen("127.0.0.1", 0) }   // taken: any other will do
    guard listener >= 0 else { fail("port \(wanted) here: \(String(cString: strerror(errno)))") }
    let local = cx_tcp_port(listener)
    print("http://localhost:\(local) is \(h):\(port) on \(CxRemote.display(there))")
    fflush(stdout)
    if a.flags.contains("--open") { openHere("http://localhost:\(local)") }
    while true {
        let c = sysAccept(listener)
        guard c >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; fail(String(cString: strerror(errno))) }
        cx_tcp_tune(c)
        Thread.detachNewThread {
            var r = Cx.Request(op: .dial)
            r.text = h; r.port = port
            do { try CxStream.open(CxRemote.connect(there, unattended: true), r).join(c) } catch {
                CxSocket.complain(Data("cx: \(error)\n".utf8))
                close(c)
            }
        }
    }
}

// MARK: Opening

func openHere(_ what: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CxTools.isMac ? "/usr/bin/open" : "/usr/bin/xdg-open")
    p.arguments = [what]
    do { try p.run(); p.waitUntilExit() } catch { fail("nothing here can open \(what)") }
}

/// Whether `open` was given a page or a file and not a session.
func isPageOrFile(_ s: String) -> Bool {
    s.hasPrefix("http://") || s.hasPrefix("https://") || s.hasPrefix("/") || s.hasPrefix("./") || s.hasPrefix("~/")
        || (s.contains(".") && access(s, F_OK) == 0)
}

/// Opens it where the user is looking: in the app that shows this machine.
func browse(_ s: String) throws {
    var what = s
    if !s.hasPrefix("http") {
        what = URL(fileURLWithPath: (s as NSString).expandingTildeInPath).standardizedFileURL.path
        guard access(what, R_OK) == 0 else { fail("\(s): no such file", 2) }
    }
    var r = Cx.Request(op: .browse, id: ProcessInfo.processInfo.environment["CX_PANE"])
    r.text = what
    if let answer = try? request(r), let shown = answer.text {
        if !answer.ok { fail(answer.error ?? "refused") }
        // Worth telling: an agent can say where to look for it.
        if json { try printJSON(answer) }
        else if shown == "phone" { print(what.hasPrefix("/") ? "offered on the user's phone, to download there" : "offered on the user's phone") }
        return
    }
    guard CxTools.isMac else { fail("no app is showing this machine") }
    openHere(what)
    try finished()
}

// MARK: The server

func serverCommand(_ a: Arguments) throws {
    switch a.words.first ?? "status" {
    case "status":
        let r = try request(.init(op: .server), timeout: 8)
        guard r.ok, let s = r.server else {
            if r.error == "no server is running" { if json { try printJSON(r) } else { print("not running") }; exit(3) }
            fail(r.error == "unreadable request" ? "the server is older than this cx; it is replaced once its shells have ended" : r.error ?? "no answer")
        }
        if json { return try printJSON(s) }
        let up = Int(Date().timeIntervalSince(s.started))
        // One without a kind is of before 0.22, and only those from 0.18 on can
        // hand their shells over.
        let update = s.kind != nil ? "an update takes over as soon as nobody is typing"
            : "an update takes over once nobody is typing, or, before 0.18, once its shells have ended"
        print("""
        running    pid \(s.pid), for \(up >= 86400 ? "\(up / 86400) d " : "")\(up % 86400 / 3600) h \(up % 3600 / 60) min
        holds      \(s.panes) shell\(s.panes == 1 ? "" : "s") in \(s.sessions) session\(s.sessions == 1 ? "" : "s"), \(s.clients) connected
        at login   \(CxService.isInstalled && host == nil ? "yes" : host == nil ? "no; cx server install" : "ask there")
        tailscale  \(describe(s.tailnet))
        program    \(s.program)\(s.outdated ? " (\(update))" : "")
        """)
    case "start": close(try connectOrStart()); try finished("running")
    case "stop":
        guard let fd = try connect() else { return try finished("not running") }
        defer { close(fd) }
        var r = Cx.Request(op: .stop)
        r.on = a.flags.contains("--force")
        let said = try CxSocket.call(fd, r, timeoutMS: 5000)
        if !said.ok { fail("\(said.error ?? "refused"); they come back as new shells in their folders. To stop it anyway: cx server stop --force") }
        guard isOver(fd, within: 15) else { fail("the server was told to stop, and hasn't yet") }
        try finished("stopped")
    case "logs":
        guard host == nil else { fail("run it there: cx server logs", 64) }
        let f = (CxSocket.path as NSString).deletingLastPathComponent + "/cxd.log"
        let lines = (try? String(contentsOfFile: f, encoding: .utf8))?.split(separator: "\n") ?? []
        let last = lines.suffix(Int(min(a.number("--lines") ?? 50, 1e6))).map(String.init)
        if json { try printJSON(last) } else { for l in last { print(l) } }
    case "install":
        guard host == nil else { fail("run it there: cx server install", 64) }
        try CxService.install(server: serverPath())
        try finished("The server starts when you log in, and stays." + (CxTools.isMac ? "" : "\nTo have it without a login: loginctl enable-linger"))
    case "uninstall": try CxService.uninstall(); try finished("The server no longer starts at login.")
    default: fail("usage: cx server [status | start | stop [--force] | logs | install | uninstall]", 64)
    }
}

/// Waits for the other end to go: a server holds its connections until it ends.
func isOver(_ fd: Int32, within seconds: Double) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    var buf = [UInt8](repeating: 0, count: 4096)
    while case let left = end.timeIntervalSinceNow, left > 0 {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, Int32(left * 1000)) > 0 else { continue }
        let n = read(fd, &buf, buf.count)
        if n == 0 || n < 0 && errno != EINTR && errno != EAGAIN { return true }
    }
    return false
}

private func describe(_ t: Cx.TailnetInfo) -> String {
    guard t.on else { return "off; cx tailscale on" }
    if let p = t.problem { return "on, but \(p)" }
    guard t.listening else { return "on, starting" }
    let others = t.allow.isEmpty ? "your own machines" : "your own machines, " + t.allow.map { $0 == "*" ? "everyone on the tailnet" : $0 }.joined(separator: ", ")
    return "open to \(others), as ts://\(t.name ?? "?")"
}

func tailscaleCommand(_ a: Arguments) throws {
    switch a.words.first ?? "status" {
    case "on", "off":
        let on = a.words[0] == "on"
        var r = Cx.Request(op: .tailnet)
        r.on = on
        if on { r.allow = a.values["--allow"] ?? [] }
        close(try connectOrStart())
        let s = try ask(r, timeout: 10)
        if json { try printJSON(s.server?.tailnet); return }
        guard let t = s.server?.tailnet else { return }
        print(on ? describe(t).prefix(1).uppercased() + describe(t).dropFirst() + "." : "Off. Nothing listens on the network.")
        if on, t.listening {
            print("From another of your machines: cx -S ts://\(t.name ?? "?") ls")
            if host == nil, !CxService.isInstalled { print("It is there while the server runs; to have it from login on: cx server install") }
        }
    case "status":
        if !json {
            let t = try? request(.init(op: .server), timeout: 8).server?.tailnet
            let n = try? request(.init(op: .node)).node
            print("tailscale     \(describe(n, uses: t?.uses))")
            if let t { print("this machine  \(describe(t))") }
            print("")
            // Nothing to list, and what to do about it was just said.
            if !Tailscale.isInstalled, n?.signedIn != true, TailNode.settings.signedIn != true { return }
        }
        let s = try Tailscale.status()
        let found = s.computers.filter(\.canServe)
        let up = probe(found)
        if json {
            return try printJSON(found.map {
                ["host": Tailscale.scheme + $0.name, "os": $0.os, "via": s.isNode ? "built-in" : "installed",
                 "state": !$0.online ? "offline" : up.contains($0.id) ? "ready" : "closed"]
            })
        }
        if found.isEmpty { print("No other Mac or Linux machine is on your tailnet.") }
        for m in found {
            let state = !m.online ? "offline" : up.contains(m.id) ? "ready" : "online; there, run: cx tailscale on"
            print("\(Tailscale.scheme)\(m.name)  \(m.os)  \(state)")
        }
    case "qr":
        guard let t = try ask(.init(op: .server), timeout: 8).server?.tailnet, t.on, t.listening, let name = t.name else {
            fail("this machine isn't open to your devices; run: cx tailscale on")
        }
        let link = MachineLink(name: Tailscale.plain(name), host: name, port: Tailscale.port).text
        if json { return try printJSON(["link": link]) }
        guard let code = QRCode(link) else { fail("the name is too long for a code: \(name)") }
        print("\(code.terminal)\n\nScan it in Conterm X on your phone, under Add a Machine, or with its camera.")
    case "login": try login(open: !a.flags.contains("--no-open"))
    case "logout":
        guard try connect().map({ close($0) }) != nil || TailNode.settings.signedIn == true else { return try finished("Not signed in.") }
        close(try connectOrStart())
        let was = try ask(.init(op: .node)).node
        let r = try ask(.init(op: .logout), timeout: 30)
        if json { return try printJSON(r.node) }
        guard was?.signedIn == true else { return print("Not signed in.") }
        print("Signed out.")
        if let why = r.text {
            print("Tailscale wasn't told (\(why)), so this machine may still be on its list: https://login.tailscale.com/admin/machines")
        }
    default: fail("usage: cx tailscale [status | qr | login [--no-open] | logout | on [--allow WHO]... | off]", 64)
    }
}

/// Signs in to the Tailscale built in, here or on the machine named with `-S`.
private func login(open: Bool) throws {
    close(try connectOrStart())
    let asked = try request(.init(op: .login))
    guard asked.ok else {
        fail(asked.error == "unreadable request" ? "the server is older than this cx; it is replaced once its shells have ended" : asked.error ?? "refused")
    }
    // Left with ctrl-c it isn't waited for any longer.
    signal(SIGINT, SIG_IGN)
    let quit = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    quit.setEventHandler {
        var r = Cx.Request(op: .login)
        r.on = false
        _ = try? request(r)
        exit(130)
    }
    quit.resume()
    var shown: String?
    while true {
        guard let n = try ask(.init(op: .node)).node else { fail("no answer") }
        switch n.state {
        case .running, .needsApproval:
            if json { return try printJSON(n) }
            let who = n.account.map { " as \($0)" } ?? ""
            if n.state == .running { return print("Signed in\(who). This machine is \(n.name ?? "?").") }
            return print("Signed in\(who). An admin of your Tailscale network has to approve this machine; then it works by itself.")
        case .off, .starting, .needsLogin:
            guard n.signingIn else { fail(n.problem ?? "signing in was cancelled") }
        }
        if let page = n.loginURL, page != shown {
            if json { try printJSON(n) } else { print("\(shown == nil ? "To sign in, open" : "That page has expired; open")\n\n  \(page)\n") }
            // Over ssh the browser would open where nobody sits.
            if open, CxTools.isMac, TailNode.isLoginPage(page), ProcessInfo.processInfo.environment["SSH_CONNECTION"] == nil { openHere(page) }
            fflush(stdout)
            shown = page
        }
        usleep(400_000)
    }
}

private func describe(_ n: Cx.NodeInfo?, uses: String?) -> String {
    let own = n.map { n in
        switch n.state {
        case .running: return "built in, signed in\(n.account.map { " as \($0)" } ?? "")"
        case .needsApproval: return "built in; an admin has yet to approve this machine"
        case .needsLogin, .off, .starting:
            if n.signingIn { return "built in, waiting for you to sign in" }
            return n.signedIn ? "built in, " + (n.problem ?? (n.state == .starting ? "starting" : "sign-in ended; cx tailscale login")) : ""
        }
    } ?? ""
    // Where the node can't be used, the other one is.
    if uses == "installed" || own.isEmpty && host == nil && Tailscale.isInstalled { return "the installed Tailscale" + (own.isEmpty ? "" : " (\(own))") }
    return own.isEmpty ? (n?.problem ?? "not signed in; cx tailscale login") : own
}

/// The machines among them that listen for us, asked all at once.
private func probe(_ all: [Tailscale.Computer]) -> Set<String> {
    let lock = NSLock()
    var up: Set<String> = []
    DispatchQueue.concurrentPerform(iterations: all.count) { i in
        if Tailscale.answers(all[i]) { lock.withLock { _ = up.insert(all[i].id) } }
    }
    return up
}

func clientsCommand() throws {
    let all = try ask(.init(op: .clients)).clients ?? []
    if json { return try printJSON(all) }
    for c in all { print("\(c.app ? "app" : "cx")  \(c.who ?? "this machine")  \(c.pane ?? "-")") }
}

/// Any request as it goes over the wire, for what `cx` has no word for.
func apiCommand(_ a: Arguments) throws {
    guard let d = a.words.first?.data(using: .utf8), let r = try? JSONDecoder().decode(Cx.Request.self, from: d) else {
        fail("usage: cx api '{\"v\":1,\"op\":\"list\"}'", 64)
    }
    let said = try request(r, timeout: nil)
    try printJSON(said)
    if !said.ok { exit(1) }
}

// MARK: Paired devices

/// Shows a code for a phone, and asks whether the number it then shows is the
/// one here.
func pairCommand(_ a: Arguments) throws {
    guard a.words.isEmpty else { fail("usage: cx pair [--host ADDRESS]...", 64) }
    guard isatty(0) == 1, isatty(1) == 1 else { fail("cx pair asks a question; run it in a terminal", 64) }
    close(try connectOrStart())
    var r = Cx.Request(op: .pair)
    func pairing(_ what: String?) throws -> Cx.PairInfo {
        r.text = what
        guard let p = try ask(r, timeout: 12).pairing else { fail("no answer") }
        return p
    }
    r.allow = a.values["--host"]
    var p = try pairing("start")
    r.allow = nil
    guard let link = p.link, let code = QRCode(link) else {
        _ = try? pairing("stop")
        fail(p.problem ?? (p.link == nil ? "nothing listens yet; try again" : "the addresses are too long for a code; give one with --host"))
    }
    signal(SIGINT, SIG_IGN)
    let quit = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    quit.setEventHandler {
        var stop = Cx.Request(op: .pair)
        stop.text = "stop"
        _ = try? request(stop)
        print("")
        exit(130)
    }
    quit.resume()
    let hosts = PairLink(link)?.hosts.joined(separator: ", ") ?? ""
    print("\(code.terminal)\n\nScan it in Conterm X on your phone, under Add a Machine, or with its camera.")
    print("It works once, for five minutes, from where \(hosts) port \(p.port) can be reached.")
    fflush(stdout)
    while p.state == .waiting { usleep(400_000); p = try pairing(nil) }
    if p.state == .asking, let digits = p.digits {
        print("\n“\(p.name ?? "")” at \(p.address ?? "?") wants in, and can then do all you can here.")
        print("Does it show \(digits.prefix(3)) \(digits.suffix(3))? [y/N] ", terminator: "")
        fflush(stdout)
        let yes = ["y", "yes"].contains((readLine() ?? "").lowercased().trimmingCharacters(in: .whitespaces))
        p = try pairing(nil)
        // It may have left, or the time have run out, while it was asked.
        if p.state == .asking { p = try pairing(yes ? "yes" : "no") }
    }
    switch p.state {
    case .paired: print("Paired. See your devices with cx devices, and remove one with cx devices remove NAME.")
    case .refused: fail("not paired")
    case .left: fail("the device left before it was let in")
    case .expired: fail("nobody used the code in time")
    default: fail(p.problem ?? "pairing was cancelled")
    }
}

func devicesCommand(_ a: Arguments) throws {
    var r = Cx.Request(op: .devices)
    switch a.words.first ?? "list" {
    case "list": break
    case "remove": r.text = "remove"; r.id = a.word(1)
    default: fail("usage: cx devices [remove NAME]", 64)
    }
    close(try connectOrStart())
    let reply = try ask(r, timeout: 12)
    let all = reply.devices ?? []
    if json { return try printJSON(all) }
    if r.text != nil { return print(all.isEmpty ? "Removed. Nothing listens for devices any more." : "Removed.") }
    if let p = reply.pairing?.problem { print(p) }
    guard !all.isEmpty else { return print("No device is paired; cx pair adds one.") }
    let when = DateFormatter()
    when.dateFormat = "yyyy-MM-dd HH:mm"
    for d in all { print("\(d.name)  \(d.seen.map { "seen " + when.string(from: $0) } ?? "never seen")  \(d.id)") }
}
