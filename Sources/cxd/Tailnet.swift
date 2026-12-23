import CxCore
import CxSys
import Foundation

/// Lets the user's other machines in over Tailscale: listens on this
/// machine's tailnet addresses and nowhere else, and asks Tailscale who each
/// caller is before a byte of theirs is read. Off until it is turned on.
final class Tailnet {
    struct Settings: Codable { var on = false; var allow: [String] = [] }
    private(set) var settings = Settings()
    private(set) var problem: String?
    private(set) var name: String?
    private var listeners: [String: DispatchSourceRead] = [:]
    private var timer: DispatchSourceTimer?
    private var me: Tailscale.Machine?
    /// Given a socket whose owner was let in, and who that is.
    var onClient: ((Int32, String) -> Void)?
    private var asking = false
    private let work = DispatchQueue(label: "tailnet", attributes: .concurrent)
    private var waiting = 0
    private let file = (CxSocket.path as NSString).deletingLastPathComponent + "/tailscale.json"
    /// Tests have but one machine to call from.
    private let admitsSelf = ProcessInfo.processInfo.environment["CX_TAILNET_SELF"] == "1"

    var isOn: Bool { settings.on && !Policy.current.forbids(.tailscale) }

    func load() {
        if let d = FileManager.default.contents(atPath: file), let s = try? JSONDecoder().decode(Settings.self, from: d) { settings = s }
        if isOn { start() }
    }

    func set(on: Bool, allow: [String]?) throws {
        if on, let no = Policy.current.refusal(.tailscale) { throw CxSocket.Failure(no) }
        settings.on = on
        if let allow { settings.allow = allow }
        let d = try JSONEncoder().encode(settings)
        guard FileManager.default.createFile(atPath: file, contents: d, attributes: [.posixPermissions: 0o600]) else {
            throw CxSocket.Failure("cannot write \(file)")
        }
        if on { start() } else { stop() }
    }

    var info: Cx.TailnetInfo {
        .init(on: isOn, listening: !listeners.isEmpty, name: name, addresses: listeners.keys.sorted(), port: Tailscale.port,
              allow: settings.allow, problem: isOn && listeners.isEmpty ? problem : nil)
    }

    /// The machines that could be opened, this one left out.
    func machines(_ then: @escaping (Result<[Cx.MachineInfo], Error>) -> Void) {
        work.async {
            let r = Result<[Cx.MachineInfo], Error> {
                let found = try Tailscale.status().peers.filter(\.canServe)
                let lock = NSLock()
                var open: Set<String> = []
                DispatchQueue.concurrentPerform(iterations: found.count) { i in
                    if Tailscale.answers(found[i]) { lock.lock(); open.insert(found[i].id); lock.unlock() }
                }
                return found.map { .init(name: $0.name, os: $0.os, online: $0.online, open: open.contains($0.id)) }
            }
            DispatchQueue.main.async { then(r) }
        }
    }

    private func start() {
        look()
        guard timer == nil else { return }
        // Tailscale comes and goes: at login, on a plane, on another account.
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(2))
        t.setEventHandler { [weak self] in self?.look() }
        t.resume()
        timer = t
    }

    private func stop() {
        timer?.cancel(); timer = nil
        for l in listeners.values { l.cancel() }
        listeners = [:]; me = nil; name = nil; problem = nil
    }

    private var waitingFor: [() -> Void] = []
    /// After Tailscale was next asked; at once when off.
    func settled(_ f: @escaping () -> Void) { if isOn && asking { waitingFor.append(f) } else { f() } }

    private func look() {
        guard !asking else { return }
        asking = true
        work.async { [weak self] in
            let r = Result { try Tailscale.status() }
            DispatchQueue.main.async { self?.found(r) }
        }
    }

    private func found(_ r: Result<Tailscale.Status, Error>) {
        asking = false
        defer { let w = waitingFor; waitingFor = []; for f in w { f() } }
        guard isOn else { return }
        guard case .success(let s) = r else {
            if case .failure(let e) = r { problem = "\(e)" }
            for l in listeners.values { l.cancel() }
            listeners = [:]; me = nil
            return
        }
        me = s.me
        name = s.me.name
        for (a, l) in listeners where !s.me.addresses.contains(a) { l.cancel(); listeners[a] = nil }
        for a in s.me.addresses where listeners[a] == nil {
            let fd = cx_tcp_listen(a, Tailscale.port)
            guard fd >= 0 else {
                problem = errno == EADDRINUSE ? "port \(Tailscale.port) is taken" : String(cString: strerror(errno))
                continue
            }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            src.setEventHandler { [weak self] in self?.accept(fd) }
            src.setCancelHandler { sysClose(fd) }
            src.resume()
            listeners[a] = src
            problem = nil
            log("listening on the tailnet, \(a) port \(Tailscale.port)")
        }
    }

    private func accept(_ listener: Int32) {
        let fd = sysAccept(listener)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
        cx_tcp_tune(fd)
        // Strangers can't make us ask Tailscale without end.
        guard waiting < 16, let me else { sysClose(fd); return }
        waiting += 1
        let allowed = settings.allow, admitsSelf = admitsSelf
        work.async { [weak self] in
            var buf = [CChar](repeating: 0, count: 64), port: UInt16 = 0
            let r = Result<String, Error> {
                guard cx_tcp_peer(fd, &buf, buf.count, &port) == 0 else { throw CxSocket.Failure("it left") }
                let address = String(cString: buf)
                // From this very machine it could be any of its users.
                if me.addresses.contains(address), !admitsSelf { throw CxSocket.Failure("this is the same machine") }
                let c = try Tailscale.caller(address, port)
                guard Tailscale.admits(c, to: me, allowed: allowed) else {
                    throw CxSocket.Failure("\(me.name) doesn't let \(c.tags.first ?? c.login) in")
                }
                return "\(c.login.isEmpty ? c.tags.joined(separator: ",") : c.login) on \(c.machine)"
            }
            DispatchQueue.main.async {
                self?.waiting -= 1
                switch r {
                case .success(let who) where self?.isOn == true:
                    log("tailnet: \(who)")
                    guard CxSocket.writeAll(fd, Data(CxRemote.greeting.utf8)) else { sysClose(fd); return }
                    self?.onClient?(fd, who)
                case .failure(let e):
                    log("tailnet: refused, \(e)")
                    let line = "\(e)".split(whereSeparator: \.isNewline).first ?? ""
                    _ = CxSocket.writeAll(fd, Data("\(CxRemote.refusal)\(line)\n".utf8))
                    sysClose(fd)
                default: sysClose(fd)
                }
            }
        }
    }
}
