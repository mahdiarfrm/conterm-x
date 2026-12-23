import CxCore
import CxSys
import Foundation
#if os(macOS)
import SystemConfiguration
#endif

/// Looks after `cx-tailnet`: started when the user signs in or has signed in,
/// started again when it falls over, and gone with this server, whose end of
/// its stdin closes. Everything here is on the main queue.
final class Node {
    private(set) var status = TailNode.Status()
    /// It is to be running: signed in, or about to be.
    private(set) var wanted = false
    private(set) var signingIn = false
    /// Something in `status` changed, or it came or went.
    var onChange: (() -> Void)?
    /// A caller, its introduction still unread.
    var onArrival: ((Int32) -> Void)?

    private struct Run { let pid: pid_t; let stdin: Int32; let began = Date(); var ready = false; var asked = false; let watch: ExitWatch }
    private var run: Run?
    private var failures = 0
    private var again: DispatchWorkItem?
    private var patience: DispatchWorkItem?
    private var door: DispatchSourceRead?
    private var whenGone: [() -> Void] = []
    private let work = DispatchQueue(label: "tailnet-node", attributes: .concurrent)
    /// A page nobody goes to is not waited for all day.
    private let waits = Double(ProcessInfo.processInfo.environment["CX_LOGIN_WAIT"] ?? "") ?? 900

    /// Whether requests will be taken now.
    var isReady: Bool { run?.ready == true }

    func start() {
        wanted = true
        guard run == nil, whenGone.isEmpty else { return }
        again?.cancel(); again = nil
        guard let program = TailNode.helper() else {
            return say(.init(problem: "this copy of Conterm X came without its own Tailscale"))
        }
        do {
            try FileManager.default.createDirectory(atPath: TailNode.home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard chmod(TailNode.home, 0o700) == 0 else { throw CxSocket.Failure("cannot use \(TailNode.home)") }
            try openDoor()
        } catch { return say(.init(problem: "\(error)")) }

        var argv = [program, "--dir", TailNode.home, "--socket", TailNode.socket, "--deliver", TailNode.deliver,
                    "--hostname", TailNode.hostname(for: Self.machine())]
        if let c = TailNode.control { argv += ["--control-url", c] }
        // Nothing of the user's shell: a TS_AUTHKEY there would sign in for them.
        let env = ProcessInfo.processInfo.environment.filter { k, _ in
            ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "SSL_CERT_FILE", "SSL_CERT_DIR"].contains(k)
                || ["http_proxy", "https_proxy", "all_proxy", "no_proxy"].contains(k.lowercased())
                // A test network has no TLS for its relay.
                || TailNode.control != nil && k == "TS_DEBUG_USE_DERP_HTTP"
        }
        var fd: Int32 = -1
        let pid = withCStrings(argv) { a in withCStrings(env.map { "\($0)=\($1)" }) { e in cx_spawn_piped(program, a, e, &fd, nil) } }
        guard pid > 0 else { return fell("Tailscale could not be started: \(String(cString: strerror(errno)))") }
        log("tailscale: started as pid \(pid)")
        run = Run(pid: pid, stdin: fd, watch: ExitWatch(pid) { [weak self] in self?.ended(pid) })
        if status.state == .off { say(.init(state: .starting)) }
        follow(pid)
    }

    private func follow(_ pid: pid_t) {
        let watcher = Thread { [weak self] in
            var fd: Int32 = -1
            for _ in 0..<200 where fd < 0 {
                fd = (try? TailNode.open(["op": "watch"])) ?? -1
                if fd < 0 { usleep(50_000) }
            }
            if fd >= 0 {
                TailNode.watch(fd) { s in DispatchQueue.main.async { self?.take(s, from: pid) } }
                close(fd)
            }
            // Out of touch it is of no use, running or not.
            DispatchQueue.main.async { if self?.run?.pid == pid { self?.end() } }
        }
        watcher.start()
    }

    private func take(_ s: TailNode.Status, from pid: pid_t) {
        guard run?.pid == pid else { return }
        run?.ready = true
        var s = s
        if let p = s.page, !TailNode.isLoginPage(p) {
            s.page = nil
            s.problem = "Tailscale gave a login page that isn't safe to open"
            log("tailscale: refused a login page that isn't https")
        }
        if s.state == .running || s.state == .needsApproval { signingIn = false; patience?.cancel() }
        if signingIn { ask() }
        // Between a login's start and its page there is nothing yet to do.
        if signingIn, s.state == .off, s.problem == nil { s.state = .starting }
        say(s)
    }

    private func say(_ s: TailNode.Status) { status = s; onChange?() }

    // MARK: Signing in and out

    func login() {
        guard status.state != .running, status.state != .needsApproval else { return }
        signingIn = true
        failures = 0
        status.problem = nil
        patience?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.signingIn else { return }
            log("tailscale: nobody signed in")
            self.giveUp("nobody signed in in time; try again")
        }
        patience = w
        DispatchQueue.main.asyncAfter(deadline: .now() + waits, execute: w)
        run?.asked = false
        if isReady { ask() } else { start() }
    }

    private func ask() {
        guard let r = run, r.ready, !r.asked else { return }
        run?.asked = true
        work.async { [weak self] in
            let result = Result { try TailNode.perform(["op": "login"], within: 30_000) }
            DispatchQueue.main.async {
                guard let self, self.signingIn, self.run?.pid == r.pid, case .failure(let e) = result else { return }
                self.giveUp("\(e)")
            }
        }
    }

    /// Leaves a login unfinished. One who was signed in before stays with the
    /// node, whose sign-in has then ended.
    func giveUp(_ why: String? = nil) {
        guard signingIn else { return }
        signingIn = false
        patience?.cancel()
        let keep = TailNode.settings.signedIn == true
        stop { [weak self] in
            guard let self else { return }
            if keep, !self.signingIn { self.start() } else { self.status.problem = why; self.onChange?() }
        }
    }

    /// Forgets the sign-in. What went wrong is told, but it is gone from here
    /// either way.
    func logout(_ then: @escaping (String?) -> Void) {
        signingIn = false
        patience?.cancel()
        let ready = isReady
        work.async { [weak self] in
            var why: String?
            if ready {
                do { try TailNode.perform(["op": "logout"], within: 15_000) } catch { why = "\(error)" }
            } else { why = "it wasn't running" }
            DispatchQueue.main.async {
                self?.stop {
                    // The key is in there.
                    do {
                        if access(TailNode.home, F_OK) == 0 { try FileManager.default.removeItem(atPath: TailNode.home) }
                    } catch { why = "\(TailNode.home) could not be removed" }
                    then(why)
                }
            }
        }
    }

    // MARK: Its end

    /// Stops it, and says when it is gone.
    func stop(_ then: @escaping () -> Void = {}) {
        wanted = false
        again?.cancel(); again = nil
        failures = 0
        whenGone.append(then)
        if run == nil { gone() } else { end() }
    }

    private func end() {
        guard let r = run else { return }
        shutdown(r.stdin, Int32(SHUT_RDWR))
        for (after, how) in [(3.0, SIGTERM), (5.0, SIGKILL)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
                if self?.run?.pid == r.pid { sysKill(r.pid, how) }
            }
        }
    }

    private func ended(_ pid: pid_t) {
        guard let r = run, r.pid == pid else { return }
        var s: Int32 = 0
        waitpid(pid, &s, 0)
        r.watch.cancel()
        sysClose(r.stdin)
        run = nil
        log("tailscale: pid \(pid) ended")
        guard wanted, whenGone.isEmpty else { return gone() }
        if -r.began.timeIntervalSinceNow > 60 { failures = 0 }
        fell(failures < 2 ? nil : "Tailscale keeps stopping here; trying again")
    }

    private func gone() {
        door?.cancel(); door = nil
        status = .init()
        let all = whenGone
        whenGone = []
        for f in all { f() }
        onChange?()
        // Asked for again while it was leaving.
        if wanted { start() }
    }

    private func fell(_ why: String?) {
        failures += 1
        let wait = min(0.5 * pow(2, Double(failures - 1)), 60)
        let w = DispatchWorkItem { [weak self] in if self?.wanted == true { self?.start() } }
        again = w
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
        say(.init(state: .starting, problem: why))
    }

    // MARK: Callers

    private func openDoor() throws {
        guard door == nil else { return }
        unlink(TailNode.deliver)
        let fd = cx_socket()
        let old = umask(0o177)
        let rc = try CxSocket.withAddress(TailNode.deliver) { bind(fd, $0, $1) }
        umask(old)
        guard rc == 0, sysListen(fd, 64) == 0 else {
            let why = String(cString: strerror(errno))
            sysClose(fd)
            throw CxSocket.Failure("cannot listen on \(TailNode.deliver): \(why)")
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in
            let c = sysAccept(fd)
            guard c >= 0 else { return }
            var uid: uid_t = 0
            guard cx_peer_uid(c, &uid) == 0, uid == getuid(), let take = self?.onArrival else { sysClose(c); return }
            _ = fcntl(c, F_SETFD, FD_CLOEXEC)
            _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
            cx_no_sigpipe(c)
            take(c)
        }
        s.setCancelHandler { sysClose(fd) }
        s.resume()
        door = s
    }

    /// What the user calls this machine.
    static func machine() -> String {
        // For tests, which run several on one machine.
        if TailNode.control != nil, let n = ProcessInfo.processInfo.environment["CX_TAILNET_NAME"], !n.isEmpty { return n }
        #if os(macOS)
        // The host name can be whatever the last network gave out.
        if let n = SCDynamicStoreCopyLocalHostName(nil) as String?, !n.isEmpty { return n }
        #endif
        var buf = [CChar](repeating: 0, count: 256)
        return gethostname(&buf, buf.count - 1) == 0 ? String(cString: buf) : ""
    }
}
