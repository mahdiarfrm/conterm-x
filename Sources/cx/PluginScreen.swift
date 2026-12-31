import CxCore
import CxSys
import Foundation

/// What a signal handler needs, kept where it can be read without a lock.
nonisolated(unsafe) private var screenFD: Int32 = -1
nonisolated(unsafe) private var screenWas = termios()
nonisolated(unsafe) private var screenPipe: [Int32] = [-1, -1]
nonisolated(unsafe) private var screenWaits = false
nonisolated(unsafe) private var screenInterrupted = false
private let screenLeave = Array(("\u{1b}[?2026l\u{1b}[0m\u{1b}[?2004l\u{1b}[?1006l\u{1b}[?1000l\u{1b}[?7h\u{1b}[?25h\u{1b}[?1049l").utf8)
private let screenEnter = Array(("\u{1b}[?1049h\u{1b}[?25l\u{1b}[?7l\u{1b}[?1000h\u{1b}[?1006h\u{1b}[?2004h").utf8)

/// Gives the terminal back as it was. Safe in a signal handler.
private func screenRestore() {
    let fd = screenFD
    guard fd >= 0 else { return }
    screenFD = -1
    screenLeave.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
    tcsetattr(fd, TCSANOW, &screenWas)
}
private func screenDie(_ s: Int32) {
    screenRestore()
    signal(s, SIG_DFL)
    raise(s)
}

/// The terminal and the commands behind `cx.ui`.
final class PluginScreen {
    static let shared = PluginScreen()

    private var shown: Canvas?
    private var input = TerminalInput()
    /// Where the script's own stdout and stderr are meanwhile: what it prints would land
    /// in the middle of the drawing, so it is shown afterwards.
    private var printed: UnsafeMutablePointer<FILE>?
    private var outWas: Int32 = -1, errWas: Int32 = -1
    /// The next start of the terminal gets the plugin back with these words.
    var resume: [String]?
    private lazy var token: String? = {
        // Taken out of the environment, or a command run from here could
        // leave one of its own.
        let t = getenv("OSC7577_TOKEN").map { String(cString: $0) }
        unsetenv("OSC7577_TOKEN")
        return t
    }()

    /// A command, or without a `pid` work that is done here.
    private struct Job {
        var fd: Int32
        let pid: pid_t
        /// Work on files, which goes on when nobody waits for it any more.
        var isWork = false
        /// It has a process group of its own, with all that it has started.
        var isGroup = false
        /// Whom a signal is for that ends it.
        var whole: pid_t { isGroup ? -pid : pid }
        var output = Data(), cut = false
    }
    private var jobs: [Int: Job] = [:]
    private var last = 0
    private static let most = 8 << 20

    func perform(_ name: String, _ a: LuaValue) throws -> LuaValue {
        switch name {
        case "ui-start" where BlockPipe.shared.fd >= 0: throw LuaFailure(text: "a block has no terminal to draw in")
        case "block-start": return state(["folder": .string(FileManager.default.currentDirectoryPath)])
        case "ui-start": return try start(title: a["title"]?.string)
        case "ui-stop": stop()
        case "ui-next": return next(timeout: a["timeout"]?.number)
        case "ui-draw": try draw(a["ops"]?.list ?? [])
        case "ui-lines": return try lines(a)
        case "ui-exec": return .int(try exec(a))
        case "ui-work": return .int(try work(a))
        case "ui-files": return try files(a["path"]?.string ?? ".")
        case "ui-file": return a["path"]?.string.flatMap(Self.entry)?.lua ?? .null
        case "ui-bundled": return a["name"]?.string.flatMap { CxTools.bundled($0) }.map(LuaValue.string) ?? .null
        case "ui-cancel": if let id = a["id"]?.line { cancel(id) }
        case "ui-resume":
            resume = resume.map { Array($0.prefix(4)) + (a["args"]?.list ?? []).compactMap(\.string) }
            report()
        default: throw LuaFailure(text: "cx has no “\(name)”")
        }
        return .null
    }

    // MARK: The terminal

    private var size: Cx.Size {
        var c: UInt16 = 0, r: UInt16 = 0, x: UInt16 = 0, y: UInt16 = 0
        _ = cx_get_winsize(screenFD, &c, &r, &x, &y)
        return .init(cols: c == 0 ? 80 : c, rows: r == 0 ? 24 : r)
    }
    private func say(_ s: String) { if screenFD >= 0, !s.isEmpty { _ = CxSocket.writeAll(screenFD, Data(s.utf8)) } }

    private func start(title: String?) throws -> LuaValue {
        guard screenFD < 0 else { throw LuaFailure(text: "cx.ui is already running") }
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { throw LuaFailure(text: "cx.ui needs a terminal") }
        // Before the first signal, which must not be what brings them about.
        _ = (screenLeave.count, screenEnter.count)
        fflush(stdout)
        tcgetattr(STDIN_FILENO, &screenWas)
        if screenPipe[0] < 0 {
            pipe(&screenPipe)
            for f in screenPipe { _ = fcntl(f, F_SETFL, O_NONBLOCK) }
            atexit { PluginScreen.shared.stop() }
        }
        let fd = dup(STDOUT_FILENO)
        for s in [SIGTERM, SIGHUP, SIGQUIT, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] { signal(s, screenDie) }
        signal(SIGPIPE, SIG_IGN)
        signal(SIGWINCH) { _ in var b: UInt8 = 0; write(screenPipe[1], &b, 1) }
        // Once, it asks the plugin to end. A plugin too busy to be asked is
        // ended by the second.
        signal(SIGINT) { s in
            if screenInterrupted && !screenWaits { screenDie(s) }
            screenInterrupted = true
            var b: UInt8 = 0
            write(screenPipe[1], &b, 1)
        }
        screenInterrupted = false
        var raw = screenWas
        cfmakeraw(&raw)
        // ctrl-c stays a signal, so that it works whatever the plugin does.
        raw.c_lflag |= tcflag_t(ISIG)
        withUnsafeMutableBytes(of: &raw.c_cc) {
            // _POSIX_VDISABLE, which Swift doesn't see.
            #if os(macOS)
            for i in [VQUIT, VSUSP, VDSUSP] { $0[Int(i)] = 0xFF }
            #else
            for i in [VQUIT, VSUSP] { $0[Int(i)] = 0 }
            #endif
        }
        screenFD = fd
        tcsetattr(STDIN_FILENO, TCSANOW, &raw)
        printed = tmpfile()
        if let printed {
            outWas = dup(STDOUT_FILENO); errWas = dup(STDERR_FILENO)
            for f in [STDOUT_FILENO, STDERR_FILENO] { dup2(fileno(printed), f) }
            for f in [fd, outWas, errWas, fileno(printed)] { _ = fcntl(f, F_SETFD, FD_CLOEXEC) }
        }
        say(String(decoding: screenEnter, as: UTF8.self))
        if let title { say("\u{1b}]2;" + TextCells.cells(of: title, limit: 200).map(\.text).joined() + "\u{1b}\\") }
        shown = nil
        report()
        return state([:])
    }

    private func report() {
        guard let token, let resume, screenFD >= 0 else { return }
        say(ResumeReport.sequence(argv: resume, cwd: FileManager.default.currentDirectoryPath, token: token) ?? ResumeReport.clear(token: token))
    }

    private func stop() {
        for id in jobs.keys { cancel(id) }
        guard screenFD >= 0 else { return }
        if let token, resume != nil { say(ResumeReport.clear(token: token)) }
        let fd = screenFD
        screenRestore()
        close(fd)
        for s in [SIGTERM, SIGHUP, SIGQUIT, SIGINT, SIGWINCH] { signal(s, SIG_DFL) }
        guard let printed else { return }
        fflush(stdout)
        dup2(outWas, STDOUT_FILENO); dup2(errWas, STDERR_FILENO)
        close(outWas); close(errWas)
        rewind(printed)
        var buf = [UInt8](repeating: 0, count: 65536)
        while case let n = fread(&buf, 1, buf.count, printed), n > 0 { _ = CxSocket.writeAll(STDOUT_FILENO, Data(buf[0..<n])) }
        fclose(printed)
        self.printed = nil
    }

    // MARK: What happens

    private func state(_ more: [String: LuaValue]) -> LuaValue {
        let s = size
        return .table(["cols": .int(Int(s.cols)), "rows": .int(Int(s.rows)), "now": .number(Self.now)].merging(more) { $1 })
    }
    private static var now: Double {
        var t = timespec()
        clock_gettime(CLOCK_MONOTONIC, &t)
        return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
    }

    /// Waits for something to happen, and gives back all that has: the screen
    /// is drawn once for it.
    private func next(timeout: Double?) -> LuaValue {
        let limit = timeout.map { Self.now + max(0, $0) }
        var out: [LuaValue] = [], settling = false, resized = false, first: Double?
        func add(_ e: TerminalInput.Event) {
            let t: [String: LuaValue] = switch e {
            case .key(let k): ["type": .string("key"), "key": .string(k)]
            case .paste(let s): ["type": .string("paste"), "text": .string(s)]
            case .click(let x, let y, let b): ["type": .string("click"), "x": .int(x), "y": .int(y), "button": .string(b)]
            case .wheel(let x, let y, let up): ["type": .string("wheel"), "x": .int(x), "y": .int(y), "up": .bool(up)]
            }
            out.append(.table(t))
        }
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            if screenInterrupted { out.append(.table(["type": .string("interrupt")])); screenInterrupted = false; return state(["events": .list(out)]) }
            // A mouse or a command that never rests must not keep the screen or
            // a timer waiting.
            if !out.isEmpty { first = first ?? Self.now }
            if first.map({ Self.now - $0 > 0.03 }) ?? false { return state(["events": .list(out)]) }
            let ids = Array(jobs.keys), ended = ids.filter { jobs[$0]!.fd < 0 }
            for id in ended { if let e = finish(id) { out.append(e) } }
            if resized { out.append(.table(["type": .string("resize")])); resized = false }
            var wait = out.isEmpty ? limit.map { max(0, ($0 - Self.now) * 1000) } ?? -1 : 0
            // The rest of an escape sequence follows at once, or none does.
            if input.isWaiting, out.isEmpty { settling = wait < 0 || wait > 50; if settling { wait = 50 } }
            // One that closed its output and still runs is looked after.
            if jobs.values.contains(where: { $0.fd < 0 }), wait < 0 || wait > 50 { wait = 50 }
            let server = BlockPipe.shared.fd
            var fds = [pollfd(fd: server >= 0 ? server : STDIN_FILENO, events: Int16(POLLIN), revents: 0), pollfd(fd: screenPipe[0], events: Int16(POLLIN), revents: 0)]
            let running = jobs.filter { $0.value.fd >= 0 }.map(\.key)
            fds += running.map { pollfd(fd: jobs[$0]!.fd, events: Int16(POLLIN), revents: 0) }
            screenWaits = true
            let n = poll(&fds, nfds_t(fds.count), Int32(min(wait.rounded(.up), 2e9)))
            screenWaits = false
            if n < 0 { if errno == EINTR { continue }; screenDie(SIGHUP) }
            if n == 0 {
                if settling { settling = false; input.settle().forEach(add); if !out.isEmpty { continue } }
                if !out.isEmpty || limit.map({ Self.now >= $0 }) == true { return state(["events": .list(out)]) }
                continue
            }
            settling = false
            defer { if out.isEmpty, let limit, Self.now >= limit { first = 0 } }
            if fds[1].revents != 0 { while read(screenPipe[0], &buf, buf.count) > 0 {}; resized = !screenInterrupted }
            if fds[0].revents != 0, server >= 0 {
                guard let asked = BlockPipe.shared.read() else { stop(); fflush(stdout); exit(0) }
                out += asked
            } else if fds[0].revents != 0 {
                let n = read(STDIN_FILENO, &buf, buf.count)
                if n > 0 { input.push(buf[0..<n]).forEach(add) }
                // The terminal is gone.
                else if n == 0 || errno != EINTR && errno != EAGAIN { screenDie(SIGHUP) }
            }
            for (i, id) in running.enumerated() where fds[i + 2].revents != 0 { take(id, &buf) }
        }
    }

    // MARK: Commands

    private func exec(_ a: LuaValue) throws -> Int {
        let words = a["argv"]?.list.compactMap(\.string) ?? [], cwd = a["cwd"]?.string.map { ($0 as NSString).expandingTildeInPath }
        guard !words.isEmpty || a["line"]?.string != nil else { throw LuaFailure(text: "cx.ui.exec: name a command") }
        _ = token
        let quiet = #"exec 2>&1 </dev/null; if [ -n "$0" ]; then cd -- "$0" || exit 1; fi; "#
        let argv = ["/bin/sh", "-c"] + (a["line"]?.string.map { [quiet + "eval \"$1\"", cwd ?? "", $0] } ?? [quiet + #"exec "$@""#, cwd ?? ""] + words)
        var env = ProcessInfo.processInfo.environment
        // Nobody would see the question under the drawing.
        env["GIT_TERMINAL_PROMPT"] = "0"
        var fd: Int32 = -1
        // Without a terminal nothing of it can ask there, and all that it starts
        // is ended with it: a test run is a tree of processes.
        let isGroup = screenFD < 0
        let pid = withCStrings(argv) { a in withCStrings(env.map { "\($0)=\($1)" }) { e in
            isGroup ? cx_spawn_piped_group("/bin/sh", a, e, &fd) : cx_spawn_piped("/bin/sh", a, e, &fd, nil)
        } }
        guard pid > 0 else { throw LuaFailure(text: "cx.ui.exec: \(String(cString: strerror(errno)))") }
        last += 1
        jobs[last] = Job(fd: fd, pid: pid, isGroup: isGroup)
        return last
    }

    private func take(_ id: Int, _ buf: inout [UInt8]) {
        let n = read(jobs[id]!.fd, &buf, buf.count)
        if n < 0, errno == EINTR { return }
        if n > 0 {
            jobs[id]!.output.append(contentsOf: buf[0..<n])
            guard jobs[id]!.output.count > Self.most else { return }
            // More than anyone reads; without this `yes` would fill the memory.
            jobs[id]!.cut = true
            kill(jobs[id]!.whole, SIGKILL)
        }
        close(jobs[id]!.fd)
        jobs[id]!.fd = -1
    }

    private func finish(_ id: Int) -> LuaValue? {
        guard let j = jobs[id] else { return nil }
        var s: Int32 = 0
        guard waitpid(j.pid, &s, WNOHANG) != 0 else { return nil }
        jobs[id] = nil
        if j.isWork {
            let r = (try? JSONDecoder().decode(LuaValue.self, from: j.output)) ?? .table(["problem": .string("there is no telling how it went")])
            return .table(["type": .string("worked"), "id": .int(id), "steps": r["steps"] ?? .list([]), "problem": r["problem"] ?? .null])
        }
        let code = s & 0x7F == 0 ? s >> 8 & 0xFF : 128 + s & 0x7F
        return .table(["type": .string("done"), "id": .int(id), "status": .int(Int(code)),
                       "output": .string(String(decoding: j.output.prefix(Self.most), as: UTF8.self)), "cut": .bool(j.cut)])
    }

    private func cancel(_ id: Int) {
        guard let j = jobs.removeValue(forKey: id) else { return }
        if j.fd >= 0 { close(j.fd) }
        let pid = j.pid
        if j.isGroup { Self.end(group: pid) }
        guard !j.isWork, !j.isGroup else {
            Thread.detachNewThread { var s: Int32 = 0; waitpid(pid, &s, 0) }
            return
        }
        kill(pid, SIGTERM)
        // Waited for elsewhere, so that one that takes its time holds nothing up.
        DispatchQueue.global().async {
            var s: Int32 = 0
            for _ in 0..<20 { if waitpid(pid, &s, WNOHANG) != 0 { return }; usleep(100_000) }
            kill(pid, SIGKILL)
            waitpid(pid, &s, 0)
        }
    }
    /// Ends all of a group, also what doesn't mind being asked to. This process
    /// can be over before that is done, so another one sees to it.
    private static func end(group: pid_t) {
        kill(-group, SIGTERM)
        let argv = ["/bin/sh", "-c", #"i=0; while kill -s 0 -- "$0" && [ $i -lt 20 ]; do sleep 0.1; i=$((i + 1)); done 2>/dev/null; [ $i -lt 20 ] || kill -s KILL -- "$0" 2>/dev/null"#, "-\(group)"]
        var fd: Int32 = -1
        let pid = withCStrings(argv) { a in withCStrings(["PATH=/usr/bin:/bin"]) { e in cx_spawn_piped_group("/bin/sh", a, e, &fd) } }
        guard pid > 0 else { return }
        close(fd)
        Thread.detachNewThread { var s: Int32 = 0; waitpid(pid, &s, 0) }
    }

    /// Does something to files, which can take long, beside everything else. In
    /// a process of its own: a copy that ended with the pane it was begun in
    /// would leave half a folder.
    private func work(_ a: LuaValue) throws -> Int {
        guard let what = a["what"]?.string.flatMap(FileWork.Order.Kind.init) else { throw LuaFailure(text: "cx.ui has no “\(a["what"]?.string ?? "")”") }
        func whole(_ p: String) -> String { (p as NSString).expandingTildeInPath }
        let order = FileWork.Order(what, paths: (a["paths"]?.list ?? []).compactMap(\.string).map(whole), to: a["to"]?.string.map(whole) ?? "",
                                   steps: (a["steps"]?.list ?? []).compactMap { s in s["to"]?.string.map { .init(from: s["from"]?.string, to: $0) } })
        let cx = CxTools.directory + "/cx", env = ProcessInfo.processInfo.environment.map { "\($0)=\($1)" }
        var fd: Int32 = -1
        let pid = withCStrings([cx, "block", "work"]) { a in withCStrings(env) { e in cx_spawn_piped(cx, a, e, &fd, nil) } }
        guard pid > 0 else { throw LuaFailure(text: "cx.ui.\(what.rawValue): \(String(cString: strerror(errno)))") }
        _ = CxSocket.writeAll(fd, try JSONEncoder().encode(order))
        shutdown(fd, Int32(SHUT_WR))
        last += 1
        jobs[last] = Job(fd: fd, pid: pid, isWork: true)
        return last
    }

    /// `cx block work`, which only the above runs.
    static func workOnFiles() -> Never {
        // Whoever asked may be gone, and its terminal with it.
        setsid()
        for s in [SIGHUP, SIGINT, SIGPIPE] { signal(s, SIG_IGN) }
        guard let order = try? JSONDecoder().decode(FileWork.Order.self, from: FileHandle.standardInput.readDataToEndOfFile()) else { exit(64) }
        _ = CxSocket.writeAll(STDOUT_FILENO, (try? JSONEncoder().encode(order.run())) ?? Data())
        exit(0)
    }

    /// What is in a folder, folders first.
    private func files(_ path: String) throws -> LuaValue {
        let dir = (path as NSString).expandingTildeInPath
        guard let d = opendir(dir) else { throw LuaFailure(text: "\(path): \(String(cString: strerror(errno)))") }
        defer { closedir(d) }
        var all: [Entry] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
            if name != ".", name != "..", let e = Self.entry(dir + "/" + name) { all.append(e) }
        }
        all.sort { ($0.kind == "folder" ? 0 : 1, $0.name.lowercased(), $0.name) < ($1.kind == "folder" ? 0 : 1, $1.name.lowercased(), $1.name) }
        return .list(all.map(\.lua))
    }

    private struct Entry {
        var name: String, kind: String, size: Int, modified: Int, isLink: Bool
        var lua: LuaValue { .table(["name": .string(name), "kind": .string(kind), "size": .int(size), "modified": .int(modified), "link": isLink ? .bool(true) : .null]) }
    }
    /// Nil if there is nothing at that path; a link that leads nowhere is there.
    private static func entry(_ path: String) -> Entry? {
        let path = (path as NSString).expandingTildeInPath
        var s = stat(), itself = stat()
        guard lstat(path, &itself) == 0 else { return nil }
        let known = stat(path, &s) == 0
        let kind = switch known ? s.st_mode & S_IFMT : 0 { case S_IFDIR: "folder"; case S_IFREG: "file"; default: "other" }
        #if os(macOS)
        let modified = s.st_mtimespec.tv_sec
        #else
        let modified = s.st_mtim.tv_sec
        #endif
        return Entry(name: (path as NSString).lastPathComponent, kind: kind, size: Int(s.st_size), modified: Int(modified), isLink: itself.st_mode & S_IFMT == S_IFLNK)
    }

    // MARK: Drawing

    private func style(_ v: LuaValue) throws -> CellStyle {
        var s = CellStyle()
        func color(_ k: String) throws -> UInt8? {
            guard let name = v[k]?.string else { return nil }
            guard let c = CellStyle.color(name) else {
                throw LuaFailure(text: "“\(name)” is not a colour; there are \(CellStyle.names.joined(separator: ", ")), and bright- before each")
            }
            return c
        }
        s.fg = try color("fg"); s.bg = try color("bg")
        s.bold = v["bold"]?.isTrue == true; s.dim = v["dim"]?.isTrue == true; s.italic = v["italic"]?.isTrue == true
        s.underline = v["underline"]?.isTrue == true; s.reverse = v["reverse"]?.isTrue == true
        return s
    }

    private func draw(_ ops: [LuaValue]) throws {
        let z = size
        var c = Canvas(cols: Int(z.cols), rows: Int(z.rows))
        for o in ops {
            guard let x = o["x"]?.line, let y = o["y"]?.line, let w = o["w"]?.line else { continue }
            var at = 0
            for s in o["spans"]?.list ?? [] { at += c.put(s["text"]?.string ?? "", x: x + at, y: y, limit: w - at, from: at, style: try style(s)) }
            // The style goes on to the end of the line.
            if let f = o["fill"], at < w { c.put(String(repeating: " ", count: min(w - at, c.cols)), x: x + at, y: y, limit: w - at, style: try style(f)) }
        }
        say(c.changes(from: shown))
        shown = c
    }

    /// Spans cut into lines, at line breaks and, given a width, at words.
    private func lines(_ a: LuaValue) throws -> LuaValue {
        let width = a["width"]?.line.map { max(1, $0) }
        typealias Piece = (text: String, width: Int, span: Int)
        let spans = a["spans"]?.list ?? []
        var out: [[Piece]] = [[]], used = 0, widest = 0
        /// Where the line can be cut, and how wide it is up to there.
        var gap: Int?
        func end() { widest = max(widest, used); out.append([]); used = 0; gap = nil }
        for (n, s) in spans.enumerated() {
            for part in (s["text"]?.string ?? "").replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if part.offset > 0 { end() }
                for (t, w) in TextCells.cells(of: part.element, from: used) {
                    if let width, used + w > width, !out[out.count - 1].isEmpty {
                        if t == " " { end(); continue }
                        let line = out[out.count - 1], cut = gap ?? line.count
                        out[out.count - 1] = Array(line[..<cut])
                        while out[out.count - 1].last?.text == " " { out[out.count - 1].removeLast() }
                        let rest = Array(line[cut...])
                        used = out[out.count - 1].reduce(0) { $0 + $1.width }
                        end()
                        out[out.count - 1] = rest
                        used = rest.reduce(0) { $0 + $1.width }
                    }
                    out[out.count - 1].append((t, w, n))
                    used += w
                    if t == " " { gap = out[out.count - 1].count }
                }
            }
        }
        widest = max(widest, used)
        return .table(["width": .int(widest), "lines": .list(out.map { line in
            var runs: [LuaValue] = [], i = 0
            while i < line.count {
                let n = line[i].span, j = line[i...].firstIndex { $0.span != n } ?? line.count
                guard case .table(var t) = spans[n] else { break }
                t["text"] = .string(line[i..<j].map(\.text).joined())
                runs.append(.table(t))
                i = j
            }
            // Never empty, which Lua couldn't tell from no list.
            return .list(runs.isEmpty ? [.table(["text": .string("")])] : runs)
        })])
    }
}
