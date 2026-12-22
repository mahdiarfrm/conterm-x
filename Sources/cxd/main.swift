import CxCore
import Darwin
import Foundation

final class Server {
    private(set) var panes: [String: Pane] = [:]
    let sessions = Sessions()
    private var clients: [ObjectIdentifier: Client] = [:]
    private var acceptor: DispatchSourceRead?
    private var idle: DispatchWorkItem?
    /// With nothing to keep alive the server leaves, so an updated app
    /// starts its own newer one.
    private let idleExit = Double(ProcessInfo.processInfo.environment["CX_IDLE_EXIT"] ?? "") ?? 60

    private let finishDelay = Double(ProcessInfo.processInfo.environment["CX_FINISH_DELAY"] ?? "") ?? 5

    func open(id: String, size: Cx.Size, cwd: String?, env: [String: String]) throws -> Pane {
        let p = try Pane(id: id, size: size, cwd: cwd, env: env)
        p.onExit = { [weak self] p in
            guard let self else { return }
            self.panes[p.id] = nil
            self.checkIdle()
            // At a restart every shell ends moments before the server does.
            // The wait keeps that from looking like the user finishing.
            DispatchQueue.main.asyncAfter(deadline: .now() + self.finishDelay) {
                self.sessions.dropFinished(after: p.id, live: self.panes)
            }
        }
        panes[id] = p
        log("open \(id) pid \(p.pid)")
        return p
    }

    func drop(_ c: Client) { clients[ObjectIdentifier(c)] = nil; checkIdle() }

    func checkIdle() {
        idle?.cancel()
        idle = nil
        guard panes.isEmpty, clients.isEmpty else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.panes.isEmpty, self.clients.isEmpty else { return }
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
