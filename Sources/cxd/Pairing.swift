import CxCore
import CxSys
import Foundation

/// Lets paired devices in over any network. `cx-tailnet pair` listens, checks
/// their keys and hands them over; which keys those are is decided here. It
/// runs only while there is a device or someone is pairing one, so without
/// either nothing listens. Everything here is on the main queue.
final class Pairing {
    private(set) var devices: [Cx.DeviceInfo] = []
    /// Given a device that was let in, and what to call it.
    var onClient: ((Int32, String) -> Void)?
    var onIdle: (() -> Void)?

    private struct Run { let pid: pid_t; let stdin: Int32; let began = Date(); let watch: ExitWatch }
    private struct Code { let secret: String; let until: Date; let hosts: [String] }
    private struct Question { let fd: Int32; let device: String; let name: String; let digits: String; let address: String; let gone: DispatchSourceRead }
    private struct Told: Decodable {
        var device: String?, asks: String?, name: String?, digits: String?, address: String?
        var key: String?, port: UInt16?, hosts: [String]?, problem: String?
    }
    private var run: Run?, door: Door?
    private var up: (key: String, hosts: [String])?
    private var code: Code?, question: Question?, problem: String?, ended: Cx.PairInfo.State?
    private var expiry: DispatchWorkItem?, again: DispatchWorkItem?
    private var failures = 0, waiting = 0
    private var whenUp: [() -> Void] = []
    private let work = DispatchQueue(label: "pairing", attributes: .concurrent)
    private let folder = (CxSocket.path as NSString).deletingLastPathComponent
    /// Short, as a socket's path has little room.
    private var home: String { folder + "/pair" }
    private var file: String { folder + "/devices.json" }
    static let port = ProcessInfo.processInfo.environment["CX_PAIR_PORT"].flatMap(UInt16.init) ?? 4280
    private let lasts = Double(ProcessInfo.processInfo.environment["CX_PAIR_WAIT"] ?? "") ?? 300

    private var refusal: String? { Policy.current.refusal(.pairing) }
    var isOn: Bool { refusal == nil && (!devices.isEmpty || code != nil || question != nil) }

    /// A code is out, or a device waits for an answer.
    var isPairing: Bool { code != nil || question != nil }

    func load() {
        if let d = FileManager.default.contents(atPath: file) {
            do { devices = try JSONDecoder().decode([Cx.DeviceInfo].self, from: d) } catch { log("pairing: \(file) can't be read; no device is let in") }
        }
        settle()
    }
    private func save() throws {
        guard FileManager.default.createFile(atPath: file + ".new", contents: try JSONEncoder().encode(devices), attributes: [.posixPermissions: 0o600]),
              rename(file + ".new", file) == 0 else { throw CxSocket.Failure("cannot write \(file)") }
    }

    // MARK: What the user does

    func begin(hosts: [String]) throws {
        if let refusal { throw CxSocket.Failure(refusal) }
        guard TailNode.helper() != nil else { throw CxSocket.Failure("this copy of Conterm X came without cx-tailnet, which pairing needs") }
        guard hosts.allSatisfy(PairLink.isHost) else { throw CxSocket.Failure("not an address: \(hosts.first { !PairLink.isHost($0) } ?? "")") }
        cancel()
        ended = nil; problem = nil; failures = 0
        var secret = [UInt8](repeating: 0, count: 16), g = SystemRandomNumberGenerator()
        for i in secret.indices { secret[i] = .random(in: 0...255, using: &g) }
        code = Code(secret: PairLink.base64(Data(secret)), until: Date().addingTimeInterval(lasts), hosts: hosts)
        let w = DispatchWorkItem { [weak self] in self?.finish(.expired) }
        expiry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + lasts, execute: w)
        settle()
    }

    func cancel() { if code != nil || question != nil { finish(.cancelled) } }

    func answer(_ yes: Bool) throws {
        guard let q = question else { throw CxSocket.Failure("no device is asking") }
        guard yes else { return finish(.refused) }
        let before = devices
        devices.removeAll { $0.id == q.device }
        devices.append(.init(id: q.device, name: unused(q.name), added: Date()))
        do { try save() } catch { devices = before; finish(.refused); throw error }
        log("pairing: \(q.name) was paired")
        // The key has to be known before the device hears that it is in.
        code = nil
        tell()
        _ = CxSocket.writeAll(q.fd, Data("{\"ok\":true}\n".utf8))
        finish(.paired)
    }

    func remove(_ what: String) throws {
        let found = devices.filter { $0.id == what || $0.name == what }
        guard found.count == 1 else { throw CxSocket.Failure(found.isEmpty ? "no device is called \(what)" : "\(found.count) devices are called \(what); use the ID") }
        let before = devices
        devices.removeAll { $0.id == found[0].id }
        do { try save() } catch { devices = before; throw error }
        log("pairing: \(found[0].name) was removed")
        settle()
        onIdle?()
    }

    private func unused(_ name: String) -> String {
        guard devices.contains(where: { $0.name == name }) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { n in !self.devices.contains { $0.name == n } }!
    }

    private func finish(_ how: Cx.PairInfo.State) {
        expiry?.cancel(); expiry = nil
        code = nil
        if let q = question { question = nil; q.gone.cancel() }
        ended = how
        settle()
        onIdle?()
    }

    var info: Cx.PairInfo {
        var i = Cx.PairInfo(state: question != nil ? .asking : code != nil ? .waiting : ended ?? .off, port: Self.port, listening: up != nil)
        i.problem = refusal ?? problem
        i.name = question?.name; i.digits = question?.digits; i.address = question?.address
        i.until = code?.until
        if let code, let up {
            var hosts = code.hosts
            if hosts.isEmpty {
                hosts = Array(up.hosts.prefix(2))
                #if os(macOS)
                // Still right once the network has given out another address.
                hosts.append(Node.machine() + ".local")
                #endif
            }
            i.link = PairLink(name: Node.machine(), hosts: hosts, port: Self.port, key: up.key, code: code.secret).text
        }
        return i
    }

    /// Once it listens, or won't.
    func settled(_ f: @escaping () -> Void) {
        guard isOn, up == nil, problem == nil else { return f() }
        whenUp.append(f)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.flush() }
    }
    private func flush() { let w = whenUp; whenUp = []; for f in w { f() } }

    // MARK: The helper

    private func settle() {
        if isOn { return run == nil ? start() : tell() }
        // Nobody is let in from here on, but one who was refused is still to
        // hear it.
        tell()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in if let self, !self.isOn { self.stop() } }
    }

    private func start() {
        guard again == nil || failures == 0 else { return }
        again?.cancel(); again = nil
        guard let program = TailNode.helper() else { return problem = "cx-tailnet is missing" }
        do {
            try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard chmod(home, 0o700) == 0 else { throw CxSocket.Failure("cannot use \(home)") }
            if door == nil { door = try Door(home + "/in") { [weak self] in self?.arrived($0) } }
        } catch { problem = "\(error)"; return flush() }
        let env = ProcessInfo.processInfo.environment.filter { ["HOME", "PATH", "TMPDIR", "LANG"].contains($0.key) }
        var fd: Int32 = -1
        let argv = [program, "pair", "--key", home + "/key", "--port", "\(Self.port)", "--deliver", home + "/in"]
        let pid = withCStrings(argv) { a in withCStrings(env.map { "\($0)=\($1)" }) { e in cx_spawn_piped(program, a, e, &fd, nil) } }
        guard pid > 0 else { problem = "cx-tailnet could not be started: \(String(cString: strerror(errno)))"; return flush() }
        run = Run(pid: pid, stdin: fd, watch: ExitWatch(pid) { [weak self] in self?.left(pid) })
        tell()
    }

    private func tell() {
        guard let run else { return }
        struct State: Encodable { var devices: [String], code: String?, seconds: Int? }
        let s = State(devices: devices.map(\.id), code: code?.secret, seconds: code.map { Int($0.until.timeIntervalSinceNow) })
        guard var d = try? JSONEncoder().encode(s) else { return }
        d.append(0x0A)
        _ = CxSocket.writeAll(run.stdin, d)
    }

    private func stop() {
        again?.cancel(); again = nil
        up = nil
        guard let r = run else { door?.close(); door = nil; return }
        // It ends with its stdin.
        shutdown(r.stdin, Int32(SHUT_RDWR))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.run?.pid == r.pid { sysKill(r.pid, SIGKILL) } }
    }

    private func left(_ pid: pid_t) {
        guard let r = run, r.pid == pid else { return }
        var s: Int32 = 0
        waitpid(pid, &s, 0)
        r.watch.cancel()
        sysClose(r.stdin)
        run = nil; up = nil
        guard isOn else { door?.close(); door = nil; return }
        failures = -r.began.timeIntervalSinceNow > 60 ? 1 : failures + 1
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.again = nil
            if self.isOn, self.run == nil { self.start() }
        }
        again = w
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.5 * pow(2, Double(failures - 1)), 60), execute: w)
        if failures > 2, problem == nil { problem = "the listener keeps stopping" }
        if problem != nil { flush() }
    }

    // MARK: Callers

    private func arrived(_ fd: Int32) {
        guard waiting < 64 else { sysClose(fd); return }
        waiting += 1
        work.async { [weak self] in
            let t = TailNode.line(fd, within: 5000).flatMap { try? JSONDecoder().decode(Told.self, from: $0) }
            DispatchQueue.main.async {
                guard let self else { sysClose(fd); return }
                self.waiting -= 1
                guard let t else { sysClose(fd); return }
                self.heard(t, fd)
            }
        }
    }

    private func heard(_ t: Told, _ fd: Int32) {
        if let id = t.device {
            guard isOn, let i = devices.firstIndex(where: { $0.id == id }), CxSocket.writeAll(fd, Data(CxRemote.greeting.utf8)) else { sysClose(fd); return }
            devices[i].seen = Date()
            try? save()
            log("pairing: \(devices[i].name) from \(t.address ?? "?")")
            onClient?(fd, "\(devices[i].name), paired")
        } else if let id = t.asks {
            // One question at a time, and only to a code that is out.
            guard code != nil, question == nil, id.utf8.count == 43, let digits = t.digits, digits.utf8.count == 6, digits.utf8.allSatisfy({ (48...57).contains($0) })
            else { sysClose(fd); return }
            let gone = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            // It says no more; readable means that the device has left.
            gone.setEventHandler { [weak self] in if self?.question?.fd == fd { self?.finish(.left) } }
            gone.setCancelHandler { sysClose(fd) }
            gone.resume()
            question = Question(fd: fd, device: id, name: PairLink.plain(t.name ?? ""), digits: digits, address: PairLink.plain(t.address ?? ""), gone: gone)
        } else {
            sysClose(fd)
            if let key = t.key { up = (key, t.hosts ?? []); problem = nil; failures = 0; log("pairing: listening on port \(Self.port)") }
            if let p = t.problem { problem = p; log("pairing: \(p)") }
            flush()
        }
    }
}
