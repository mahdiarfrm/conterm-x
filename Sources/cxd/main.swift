import CxCore
import Darwin
import Foundation

final class Server {
    private(set) var panes: [String: Pane] = [:]
    let sessions = Sessions()
    let waiters = Waiters()
    let saved = SavedPanes()
    private var clients: [ObjectIdentifier: Client] = [:]
    private var acceptor: DispatchSourceRead?
    private var idle: DispatchWorkItem?
    /// With nothing to keep alive the server leaves, so an updated app
    /// starts its own newer one.
    private let idleExit = Double(ProcessInfo.processInfo.environment["CX_IDLE_EXIT"] ?? "") ?? 60

    private let finishDelay = Double(ProcessInfo.processInfo.environment["CX_FINISH_DELAY"] ?? "") ?? 5

    func open(id: String, size: Cx.Size, cwd: String?, env: [String: String]) throws -> Pane {
        // A pane that was running when the Mac went down comes back where it
        // was, with its history and its conversation.
        let before = saved.get(id)
        // Asked for from another machine: the user's basics are to be had here.
        let env = env["HOME"] == nil ? CxTools.basicEnvironment().merging(env) { $1 } : env
        let cwd = cwd.map { $0 == "~" || $0.hasPrefix("~/") ? (env["HOME"] ?? NSHomeDirectory()) + $0.dropFirst() : $0 }
        let p = try Pane(id: id, size: size, cwd: before?.cwd ?? cwd, env: env, history: before?.history)
        if let line = SavedPanes.resume(before?.agent) { p.typeWhenReady(line) }
        p.onExit = { [weak self] p in
            guard let self else { return }
            var e = Cx.Event(.exited, pane: p.id, session: self.sessions.session(of: p.id))
            e.exitCode = p.exitStatus
            self.panes[p.id] = nil
            self.tell(e)
            if let s = p.changesToSave() { self.saved.save(s) }
            self.checkIdle()
            // At a restart every shell ends moments before the server does.
            // The wait keeps that from looking like the user finishing.
            DispatchQueue.main.asyncAfter(deadline: .now() + self.finishDelay) {
                self.sessions.dropFinished(after: p.id, live: self.panes)
                if self.panes[p.id] == nil { self.saved.remove(p.id) }
            }
        }
        p.activity.onChange = { [weak self, weak p] kind in
            guard let self, let p else { return }
            var e = Cx.Event(kind, pane: p.id, session: self.sessions.session(of: p.id))
            if kind == .agent { e.agent = p.activity.agent }
            else { e.command = p.activity.command; e.exitCode = p.activity.exitCode }
            self.tell(e)
        }
        panes[id] = p
        tell(Cx.Event(.opened, pane: id))
        log("open \(id) pid \(p.pid)")
        return p
    }

    func drop(_ c: Client) {
        clients[ObjectIdentifier(c)] = nil
        waiters.drop(c)
        checkIdle()
    }

    /// Watching is not using: a watcher alone doesn't keep the server up.
    private var inUse: Bool { !panes.isEmpty || clients.values.contains { !$0.watching } }

    func tell(_ e: Cx.Event) {
        guard let d = try? JSONEncoder().encode(e) else { return }
        for c in clients.values where c.watching { c.sendEvent(d) }
    }
    /// Whether an app is there to act on `show` and `focus`.
    var hasApp: Bool { clients.values.contains { $0.isApp } }

    /// A pane started from the command line, with its place in a session.
    func start(_ r: Cx.Request, in session: String, beside: Pane?) throws -> Pane {
        // The nearest shell the app started knows the app's terminal
        // settings; without one the client's own suggestion has to do.
        let recorded = sessions.get(session, live: panes)?.panes ?? []
        let like = beside ?? recorded.lazy.compactMap { self.panes[$0] }.first
            ?? panes.values.filter { $0.baseEnv["GHOSTTY_RESOURCES_DIR"] != nil }.max { $0.created < $1.created }
        var env = like?.baseEnv ?? r.env ?? [:]
        for k in ["CONTERM_RESTORE_COMMAND", "CONTERM_RESTORE_SCROLLBACK"] { env[k] = nil }
        env.merge(r.set ?? [:]) { $1 }
        let cwd = r.cwd ?? beside?.cwd
        let p = try open(id: UUID().uuidString, size: beside?.size ?? .init(cols: 100, rows: 30), cwd: cwd, env: env)
        let title = r.text ?? cwd.map { ($0 as NSString).lastPathComponent } ?? "Session"
        let place = Cx.Placement(pane: p.id, beside: beside?.id, axis: beside == nil ? nil : r.axis ?? .horizontal, cwd: cwd)
        do { try sessions.add(place, to: session, label: r.label, title: title) } catch { p.kill(); throw error }
        if let c = r.text, !c.isEmpty { p.typeWhenReady(c) }
        var e = Cx.Event(.placed, pane: p.id, session: session)
        e.placement = place
        tell(e)
        return p
    }

    func checkIdle() {
        idle?.cancel()
        idle = nil
        guard !inUse else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.inUse else { return }
            unlink(CxSocket.path)
            log("idle, leaving")
            exit(0)
        }
        idle = w
        DispatchQueue.main.asyncAfter(deadline: .now() + idleExit, execute: w)
    }

    func listen() throws {
        let path = CxSocket.path
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // The lock, not the socket file, decides who is the server: a crash
        // leaves the file behind, never the lock.
        let lock = Darwin.open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { log("already running"); exit(0) }
        sessions.load()
        saved.load(keeping: Set(sessions.list(live: [:]).flatMap(\.panes)))
        startSaving()
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let old = umask(0o177)
        let rc = try CxSocket.withAddress(path) { bind(fd, $0, $1) }
        umask(old)
        guard rc == 0, Darwin.listen(fd, 64) == 0 else {
            throw CxSocket.Failure("bind \(path): \(String(cString: strerror(errno)))")
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in self?.accept(fd) }
        acceptor = s
        s.resume()
        checkIdle()
        log("listening on \(path) as pid \(getpid())")
    }

    private var saver: DispatchSourceTimer?
    private var terminate: DispatchSourceSignal?
    private let saveEvery = Double(ProcessInfo.processInfo.environment["CX_SAVE_EVERY"] ?? "") ?? 30

    private func startSaving() {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + saveEvery, repeating: saveEvery, leeway: .seconds(5))
        t.setEventHandler { [weak self] in
            // One at a time, so a keystroke never waits for all of them.
            for p in self?.panes.values ?? [:].values {
                DispatchQueue.main.async { [weak self, weak p] in
                    if let s = p?.changesToSave() { self?.saved.save(s) }
                }
            }
        }
        t.resume()
        saver = t
        // How the Mac says it is shutting down.
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { [weak self] in
            guard let self else { exit(0) }
            for p in self.panes.values { if let s = p.changesToSave() { self.saved.save(s) } }
            log("told to stop; saved \(self.panes.count) panes")
            unlink(CxSocket.path)
            exit(0)
        }
        s.resume()
        terminate = s
    }

    private func accept(_ listener: Int32) {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { close(fd); return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let c = Client(fd: fd, server: self)
        clients[ObjectIdentifier(c)] = c
        idle?.cancel()
        idle = nil
    }
}

func log(_ s: String) {
    FileHandle.standardError.write(Data("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".utf8))
}

signal(SIGPIPE, SIG_IGN)
signal(SIGHUP, SIG_IGN)
_ = chdir("/")
let server = Server()
do { try server.listen() } catch { log("\(error)"); exit(1) }
dispatchMain()
