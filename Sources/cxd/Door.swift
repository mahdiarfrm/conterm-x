import CxCore
import CxSys
import Foundation

/// A socket through which a helper hands over the callers it has let in.
/// Only this user can open it. On the main queue.
final class Door {
    private let source: DispatchSourceRead

    init(_ path: String, _ take: @escaping (Int32) -> Void) throws {
        unlink(path)
        let fd = cx_socket()
        let old = umask(0o177)
        let rc = try CxSocket.withAddress(path) { bind(fd, $0, $1) }
        umask(old)
        guard rc == 0, sysListen(fd, 64) == 0 else {
            let why = String(cString: strerror(errno))
            sysClose(fd)
            throw CxSocket.Failure("cannot listen on \(path): \(why)")
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler {
            let c = sysAccept(fd)
            guard c >= 0 else { return }
            var uid: uid_t = 0
            guard cx_peer_uid(c, &uid) == 0, uid == getuid() else { sysClose(c); return }
            _ = fcntl(c, F_SETFD, FD_CLOEXEC)
            _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
            cx_no_sigpipe(c)
            take(c)
        }
        source.setCancelHandler { sysClose(fd) }
        source.resume()
    }
    func close() { source.cancel() }
}
