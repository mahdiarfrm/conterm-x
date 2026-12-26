import CxCore
import CxSys
import Foundation

final class Server {
    private(set) var panes: [String: Pane] = [:]
    let sessions = Sessions()
    let waiters = Waiters()
    let saved = SavedPanes()
    private var clients: [ObjectIdentifier: Client] = [:]
    let tailnet = Tailnet()
    let pairing = Pairing()
    let started = Date()
    /// Copies and forwarded connections under way.
    private(set) var streams = 0
    var lent: [ObjectIdentifier: Lent] = [:]
    func takeLent(_ id: String) -> Int32? {
        for l in lent.values { if let c = l.take(id) { return c } }
        return nil
    }
    /// How the last panes to end did, for who asks after them.
    private var ended: [(id: String, code: Int32)] = []
    func exitCode(of pane: String) -> Int32? { ended.last { $0.id == pane }?.code }
    /// A runaway script stops here and not at the machine's own limit.
    private let maxPanes = ProcessInfo.processInfo.environment["CX_MAX_PANES"].flatMap(Int.init) ?? 512
    private let program = CxTools.directory + "/cxd"
    private lazy var programWas = Self.stamp(program)
    private static func stamp(_ path: String) -> [Int] {
        var s = stat()
        guard stat(path, &s) == 0 else { return [] }
        return [Int(s.st_ino), Int(s.st_size)]
    }
    private var outdated: Bool { let now = Self.stamp(program); return !now.isEmpty && now != programWas }
    /// Told to be there at all times: open to the tailnet, or started at
    /// login. The built-in Tailscale carries connections of other programs.
    private var stays: Bool { tailnet.isOn || tailnet.node.wanted || pairing.isOn || CxService.isInstalled }

    func info() -> Cx.ServerInfo {
        .init(pid: getpid(), started: started, program: program, outdated: outdated, stays: stays, panes: panes.count,
              sessions: sessions.list(live: panes).count, clients: clients.count, tailnet: tailnet.info)
    }
    var clientList: [Cx.ClientInfo] { clients.values.map(\.info).sorted { $0.since < $1.since } }

    /// Counts a stream while it runs; its connection is no client any more.
    func began() -> @Sendable () -> Void {
        streams += 1
        return { DispatchQueue.main.async { [weak self] in self?.streams -= 1; self?.checkIdle() } }
    }

    private var acceptor: DispatchSourceRead?
    private var idle: DispatchWorkItem?
    /// With nothing to keep alive the server leaves, so an updated app
    /// starts its own newer one.
    private let idleExit = Double(ProcessInfo.processInfo.environment["CX_IDLE_EXIT"] ?? "") ?? 60

    private let finishDelay = Double(ProcessInfo.processInfo.environment["CX_FINISH_DELAY"] ?? "") ?? 5

    func open(id: String, size: Cx.Size, cwd: String?, env: [String: String]) throws -> Pane {
        // A pane that was running when the Mac went down comes back where it
        // was, with its history and its conversation.
        guard panes.count < maxPanes else { throw CxSocket.Failure("\(panes.count) panes are open, which is the limit") }
        let before = saved.get(id)
        // Asked for from another machine: the user's basics are to be had here.
        let env = env["HOME"] == nil ? CxTools.basicEnvironment().merging(env) { $1 } : env
        let cwd = cwd.map { $0 == "~" || $0.hasPrefix("~/") ? (env["HOME"] ?? NSHomeDirectory()) + $0.dropFirst() : $0 }
        let p = try Pane(id: id, size: size, cwd: before?.cwd ?? cwd, env: env, history: before?.history)
        p.label = before?.label
        if let line = before?.resume?.line ?? SavedPanes.resume(before?.agent) { p.typeWhenReady(line) }
        take(p)
        tell(Cx.Event(.opened, pane: id))
        log("open \(id) pid \(p.pid)")
        return p
    }

    private func take(_ p: Pane) {
        p.onExit = { [weak self] p in
            guard let self else { return }
            var e = Cx.Event(.exited, pane: p.id, session: self.sessions.session(of: p.id))
            e.exitCode = p.exitStatus
            self.ended = self.ended.suffix(199) + [(p.id, p.exitStatus ?? -1)]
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
        p.onOutput = { [weak self, weak p] in if let self, let p { self.printed(p) } }
        panes[p.id] = p
    }

    /// The shells of a server that crashed or was replaced.
    private func adopt() {
        for h in Hold.all() {
            guard let p = Pane(h) else { log("a shell with pid \(h.pid) can't be taken over"); continue }
            take(p)
            log("took over \(p.id) pid \(p.pid)")
        }
    }

    func drop(_ c: Client) {
        clients[ObjectIdentifier(c)] = nil
        waiters.drop(c)
        lent.removeValue(forKey: ObjectIdentifier(c))?.stop()
        checkIdle()
    }

    /// Watching is not using: a watcher alone doesn't keep the server up.
    private var inUse: Bool { !panes.isEmpty || streams > 0 || clients.values.contains { !$0.watching } }

    /// Panes with output that hasn't been told yet.
    private var printing: Set<String> = []
    private func printed(_ p: Pane) {
        guard !printing.contains(p.id), clients.values.contains(where: \.watchesOutput) else { return }
        printing.insert(p.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak p] in
            guard let self, let p else { return }
            self.printing.remove(p.id)
            guard self.panes[p.id] === p else { return }
            var e = Cx.Event(.output, pane: p.id, session: self.sessions.session(of: p.id))
            e.line = p.line
            e.title = p.title
            e.changed = p.printedAt?.timeIntervalSince1970
            guard let d = try? JSONEncoder().encode(e) else { return }
            for c in self.clients.values where c.watchesOutput { c.sendEvent(d) }
        }
    }

    func tell(_ e: Cx.Event) {
        guard let d = try? JSONEncoder().encode(e) else { return }
        for c in clients.values where c.watching { c.sendEvent(d) }
    }
    /// The phone or tablet the user typed on last, nil for a computer.
    var typedOn: String?
    /// The phone or tablet the user is at: the one typed on last, or any that
    /// looks on while there is no app on a computer.
    var phone: String? {
        let all = clients.values.filter(\.watching).compactMap(\.device)
        return all.first { $0 == typedOn } ?? (hasApp ? nil : all.first)
    }
    /// A page or file, only where the user is looking.
    func offer(_ e: Cx.Event, to phone: String?) {
        guard let d = try? JSONEncoder().encode(e) else { return }
        for c in clients.values where c.watching && c.device == phone { c.sendEvent(d) }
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
        var env = like?.baseEnv ?? r.env ?? CxTools.basicEnvironment()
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
            if self.stays {
                // Nothing would be lost, so make way for an updated one.
                guard self.outdated, !self.tailnet.node.signingIn else { return self.checkIdle() }
                log("replaced by a newer version")
                _ = withCStrings([self.program]) { execv(self.program, $0) }
            }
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
        let lock = sysOpen(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { log("already running"); exit(0) }
        sessions.load()
        saved.load(keeping: Set(sessions.list(live: [:]).flatMap(\.panes)))
        adopt()
        startSaving()
        _ = programWas
        tailnet.onClient = { [weak self] in self?.adopt($0, who: $1) }
        tailnet.load()
        pairing.onClient = { [weak self] in self?.adopt($0, who: $1) }
        pairing.onIdle = { [weak self] in self?.checkIdle() }
        pairing.load()
        unlink(path)
        let fd = cx_socket()
        let old = umask(0o177)
        let rc = try CxSocket.withAddress(path) { bind(fd, $0, $1) }
        umask(old)
        guard rc == 0, sysListen(fd, 64) == 0 else {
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
            self?.makeWay()
        }
        t.resume()
        saver = t
        // How the Mac says it is shutting down.
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { [weak self] in
            guard let self else { exit(0) }
            self.leave()
        }
        s.resume()
        terminate = s
    }

    /// Lets an updated version take over. The shells don't notice, and whoever
    /// is attached connects again.
    private func makeWay() {
        guard outdated, access(program, X_OK) == 0, access(Hold.program, X_OK) == 0, streams == 0, waiters.isEmpty,
              !tailnet.node.signingIn, !pairing.isPairing, panes.values.allSatisfy(\.isQuiet) else { return }
        for p in panes.values { if let s = p.changesToSave() { saved.save(s) } }
        log("replaced by a newer version, with \(panes.count) shells")
        _ = withCStrings([program]) { execv(program, $0) }
        log("cannot start \(program): \(String(cString: strerror(errno)))")
    }

    /// Ends the shells too, the way a restart of the machine does: the panes
    /// come back with the next server.
    func stop() -> Never {
        for p in panes.values { if let s = p.changesToSave() { saved.save(s) } }
        // Or they would start the next one at once.
        for c in clients.values where c.isAttached { c.reply(.init(ok: false, error: "the server was stopped")) }
        for p in panes.values { p.hangUp() }
        leave()
    }

    /// Ends only the server. Its shells wait for the next one.
    func leave() -> Never {
        for p in panes.values { if let s = p.changesToSave() { saved.save(s) } }
        log("told to stop; saved \(panes.count) panes")
        unlink(CxSocket.path)
        exit(0)
    }

    private func accept(_ listener: Int32) {
        let fd = sysAccept(listener)
        guard fd >= 0 else { return }
        var uid: uid_t = 0
        guard cx_peer_uid(fd, &uid) == 0, uid == getuid() else { close(fd); return }
        adopt(fd, who: nil)
    }

    private func adopt(_ fd: Int32, who: String?) {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let c = Client(fd: fd, server: self, who: who)
        clients[ObjectIdentifier(c)] = c
        idle?.cancel()
        idle = nil
    }
}

func log(_ s: String) {
    FileHandle.standardError.write(Data("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".utf8))
}

cx_unblock_signals()
signal(SIGPIPE, SIG_IGN)
signal(SIGHUP, SIG_IGN)
_ = chdir("/")
// Found now: on Linux an update moves the running program's file away.
_ = CxTools.directory
let server = Server()
do { try server.listen() } catch { log("\(error)"); exit(1) }
dispatchMain()
