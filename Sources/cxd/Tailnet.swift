import CxCore
import CxSys
import Foundation

/// Lets the user's other machines in over Tailscale: listens on this
/// machine's tailnet addresses and nowhere else, and asks Tailscale who each
/// caller is before a byte of theirs is read. Off until it is turned on.
/// Through the built-in node when the user is signed in to it.
final class Tailnet {
    private(set) var settings = TailNode.Settings()
    let node = Node()
    /// The node takes callers; it has been told to.
    private var nodeListens = false, telling = false
    private(set) var problem: String?
    private(set) var name: String?
    private var listeners: [String: FileWatch] = [:]
    private var timer: DispatchSourceTimer?
    private var me: Tailscale.Machine?
    /// Given a socket whose owner was let in, and who that is.
    var onClient: ((Int32, String, _ guest: String?) -> Void)?
    /// The logins that some session is shared with, in small letters.
    var guests: () -> Set<String> = { [] }
    private var asking = false
    private let work = DispatchQueue(label: "tailnet", attributes: .concurrent)
    private var waiting = 0
    private let file = TailNode.settingsFile
    /// Tests have but one machine to call from.
    private let admitsSelf = ProcessInfo.processInfo.environment["CX_TAILNET_SELF"] == "1"

    var isOn: Bool { settings.on && !Policy.current.forbids(.tailscale) }

    func load() {
        settings = TailNode.settings
        node.onChange = { [weak self] in self?.nodeChanged() }
        node.onArrival = { [weak self] in self?.arrived($0) }
        if settings.signedIn == true, !Policy.current.forbids(.tailscale) { node.start() }
        if isOn { start() }
    }

    func set(on: Bool, allow: [String]?) throws {
        if on, let no = Policy.current.refusal(.tailscale) { throw CxSocket.Failure(no) }
        settings.on = on
        if let allow { settings.allow = allow }
        try save()
        if on { start() } else { stop() }
    }

    func set(insideVPN: Bool) throws {
        settings.insideVPN = insideVPN ? true : nil
        try save()
        // Whoever asked may be connected through the node, and has yet to get
        // the answer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.node.renew() }
    }

    private func save() throws {
        let d = try JSONEncoder().encode(settings)
        guard FileManager.default.createFile(atPath: file, contents: d, attributes: [.posixPermissions: 0o600]) else {
            throw CxSocket.Failure("cannot write \(file)")
        }
    }

    var info: Cx.TailnetInfo {
        let mine = way == .node
        let listening = mine ? nodeListens : !listeners.isEmpty
        return .init(on: isOn, listening: listening, name: mine ? node.status.me.map { Tailscale.plain($0.name) } : name,
                     addresses: mine ? (listening ? node.status.me?.addresses ?? [] : []) : listeners.keys.sorted(), port: Tailscale.port,
                     allow: settings.allow, problem: isOn && !listening ? (way == .waits ? waitsFor : problem) : nil,
                     uses: way == .installed ? (Tailscale.isInstalled ? "installed" : nil) : "built-in")
    }

    // MARK: The built-in node

    /// Whose network we are on. Signed in to the node it is the node's, and
    /// while that is only starting nothing else takes its place. Nor does later
    /// what would go around a VPN, if that isn't wanted.
    private enum Way { case node, waits, installed }
    private var way: Way {
        guard settings.signedIn == true, node.wanted else { return .installed }
        switch node.status.state {
        case .running: return .node
        case .starting: return .waits
        case .off, .needsLogin, .needsApproval: return settings.insideVPN == true ? .waits : .installed
        }
    }
    private var waitsFor: String? {
        node.status.state == .starting ? node.status.problem : TailNode.explain(node.status)
    }

    var nodeInfo: Cx.NodeInfo {
        let s = node.status
        return .init(available: TailNode.helper() != nil && !Policy.current.forbids(.tailscale), signedIn: settings.signedIn == true,
                     signingIn: node.signingIn, state: s.state, loginURL: node.signingIn ? s.page : nil,
                     name: s.me.map { Tailscale.plain($0.name) }, account: s.me.flatMap { $0.login.isEmpty ? nil : $0.login },
                     problem: Policy.current.refusal(.tailscale) ?? s.problem, insideVPN: settings.insideVPN == true)
    }

    func login(_ on: Bool) throws {
        guard on else { return node.giveUp() }
        if let no = Policy.current.refusal(.tailscale) { throw CxSocket.Failure(no) }
        guard TailNode.helper() != nil else { throw CxSocket.Failure("this copy of Conterm X came without its own Tailscale") }
        node.login()
    }

    func logout(_ then: @escaping (String?) -> Void) {
        nodeListens = false
        node.logout { [weak self] why in
            guard let self else { return }
            let was = self.settings.signedIn == true
            self.settings.signedIn = nil
            do { try self.save() } catch { return then("\(error)") }
            then(was ? why : nil)
        }
    }

    private func nodeChanged() {
        let s = node.status
        if s.state == .running || s.state == .needsApproval, settings.signedIn != true, node.wanted {
            settings.signedIn = true
            do { try save() } catch { log("tailnet: \(error)") }
        }
        if s.state != .running { nodeListens = false }
        tell()
        if way != .installed { closeListeners() }
        else if isOn, listeners.isEmpty { look() }
        flush()
    }

    /// Has the node take callers, or not, as the user set it.
    private func tell() {
        guard way == .node, node.isReady, isOn != nodeListens, !telling else { return }
        telling = true
        let on = isOn
        work.async { [weak self] in
            let r = Result { try TailNode.perform(["op": "listen", "on": on]) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.telling = false
                switch r {
                case .success:
                    // It may have gone while it was asked.
                    self.nodeListens = on && self.way == .node
                    if on { self.problem = nil; log("listening on the tailnet, as \(self.info.name ?? "?")") }
                    if self.isOn != on { self.tell() }
                case .failure(let e):
                    self.problem = "\(e)"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.tell() }
                }
                self.flush()
            }
        }
    }

    private func arrived(_ fd: Int32) {
        guard isOn, way == .node, waiting < 16, let me = node.status.me, me.user != 0 || !me.tags.isEmpty else { sysClose(fd); return }
        waiting += 1
        let allowed = settings.allow, guests = guests(), admitsSelf = admitsSelf
        work.async { [weak self] in
            // One who isn't introduced gets no answer at all.
            guard let c = TailNode.line(fd, within: 5000).flatMap(TailCaller.init(line:)) else {
                sysClose(fd)
                DispatchQueue.main.async { self?.waiting -= 1; log("tailnet: dropped a caller without a name") }
                return
            }
            self?.judge(fd, me, allowed, guests) {
                // Over the Tailscale app it could be any user of this machine.
                if !admitsSelf, me.addresses.contains(c.address) || cx_is_own_address(c.address) != 0 {
                    throw CxSocket.Failure("this is the same machine")
                }
                return c.caller
            }
        }
    }

    /// The machines that could be opened, this one left out.
    func machines(_ then: @escaping (Result<[Cx.MachineInfo], Error>) -> Void) {
        work.async { [weak self] in
            var open: Set<String> = []
            let r = Result<[Cx.MachineInfo], Error> {
                let found = try Tailscale.status().computers.filter(\.canServe)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: found.count) { i in
                    if Tailscale.answers(found[i]) { lock.lock(); open.insert(found[i].id); lock.unlock() }
                }
                return found.map { .init(name: $0.name, os: $0.os, online: $0.online || open.contains($0.id), open: open.contains($0.id)) }
            }
            DispatchQueue.main.async { [open] in
                if case .success = r { self?.opened = (open, Date()) }
                then(r)
            }
        }
    }
    /// The ones that answered when they were last tried.
    private var opened: (ids: Set<String>, at: Date)?
    private var isTrying = false

    /// `onlyKnown`: for somebody who can't wait until each was tried. Which of
    /// them are there is known at once, and which are open from the last time.
    /// Only the user's own: an agent is told of them, and a tailnet can have
    /// machines of many people.
    func machines(onlyKnown: Bool, _ then: @escaping (Result<[Cx.MachineInfo], Error>) -> Void) {
        guard onlyKnown else { return machines(then) }
        let isNew = opened == nil
        // For the next one who asks.
        if !isTrying, opened.map({ $0.at.timeIntervalSinceNow < -60 }) ?? true {
            isTrying = true
            machines { [weak self] _ in self?.isTrying = false }
        }
        // Most of them answer within a second.
        DispatchQueue.main.asyncAfter(deadline: .now() + (isNew ? 1 : 0)) { [weak self] in
            let ids = self?.opened?.ids ?? []
            self?.work.async {
                let r = Result<[Cx.MachineInfo], Error> {
                    let all = try Tailscale.status()
                    return all.computers.filter { $0.canServe && all.isOwn($0) }
                        .map { .init(name: $0.name, os: $0.os, online: $0.online, open: $0.online && ids.contains($0.id)) }
                }
                DispatchQueue.main.async { then(r) }
            }
        }
    }

    private func start() {
        tell()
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
        closeListeners()
        name = nil; problem = nil
        tell()
    }
    private func closeListeners() {
        for l in listeners.values { l.cancel() }
        listeners = [:]; me = nil
    }

    private var waitingFor: [() -> Void] = []
    private var unsettled: Bool { asking || telling || way == .waits }
    /// After Tailscale was next asked; at once when off.
    func settled(_ f: @escaping () -> Void) {
        guard isOn && unsettled else { return f() }
        waitingFor.append(f)
        // A node without a network may take for ever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.flush(force: true) }
    }
    private func flush(force: Bool = false) {
        guard force || !isOn || !unsettled else { return }
        let w = waitingFor
        waitingFor = []
        for f in w { f() }
    }

    private func look() {
        guard !asking, way == .installed else { return }
        asking = true
        work.async { [weak self] in
            let r = Result {
                guard Tailscale.isInstalled else { throw CxSocket.Failure("nobody is signed in to Tailscale here; cx tailscale login") }
                return try Tailscale.installed()
            }
            DispatchQueue.main.async { self?.found(r) }
        }
    }

    private func found(_ r: Result<Tailscale.Status, Error>) {
        asking = false
        defer { flush() }
        guard isOn, way == .installed else { return }
        guard case .success(let s) = r else {
            if case .failure(let e) = r { problem = "\(e)" }
            return closeListeners()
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
            let src = watchFile(fd)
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
        let allowed = settings.allow, guests = guests(), admitsSelf = admitsSelf
        work.async { [weak self] in
            self?.judge(fd, me, allowed, guests) {
                var buf = [CChar](repeating: 0, count: 64), port: UInt16 = 0
                guard cx_tcp_peer(fd, &buf, buf.count, &port) == 0 else { throw CxSocket.Failure("it left") }
                let address = String(cString: buf)
                // From this very machine it could be any of its users.
                if me.addresses.contains(address), !admitsSelf { throw CxSocket.Failure("this is the same machine") }
                return try Tailscale.caller(address, port)
            }
        }
    }

    /// Lets a caller in or says why not, once `ask` has said who it is.
    private func judge(_ fd: Int32, _ me: Tailscale.Machine, _ allowed: [String], _ guests: Set<String>, _ ask: () throws -> Tailscale.Caller) {
        var guest: String?
        let r = Result<String, Error> {
            let c = try ask()
            if !Tailscale.admits(c, to: me, allowed: allowed) {
                // A machine with a tag is nobody's, whatever login it tells.
                if c.tags.isEmpty, !c.login.isEmpty, guests.contains(c.login.lowercased()) { guest = c.login }
            }
            guard guest != nil || Tailscale.admits(c, to: me, allowed: allowed) else {
                throw CxSocket.Failure("\(Tailscale.plain(me.name)) doesn't let \(c.tags.first ?? c.login) in")
            }
            return "\(c.login.isEmpty ? c.tags.joined(separator: ",") : c.login) on \(c.machine)"
        }
        DispatchQueue.main.async { [weak self, guest] in
            self?.waiting -= 1
            switch r {
            case .success(let who) where self?.isOn == true:
                log("tailnet: \(who)")
                guard CxSocket.writeAll(fd, Data(CxRemote.greeting.utf8)) else { sysClose(fd); return }
                self?.onClient?(fd, who, guest)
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
