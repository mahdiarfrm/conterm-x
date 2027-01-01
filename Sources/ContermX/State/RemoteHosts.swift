import CxCore
import Foundation

/// The servers on other machines that sessions have been opened on. Each is
/// asked in the background, so a slow or missing machine never holds up the app.
@MainActor
final class RemoteHosts: ObservableObject {
    static let shared = RemoteHosts()

    struct Host {
        var sessions: [Cx.SessionInfo] = []
        var panes: [Cx.PaneInfo] = []
        /// When it was asked for these, by the clock of `Pulse`.
        var listed: Double?
        /// Why it couldn't be asked, the last time it was.
        var error: String?
    }
    /// Every known machine with what it last said.
    @Published private(set) var hosts: [String: Host]
    /// Those that are followed and don't answer now. It may be over in a moment,
    /// so they stay listed: they are only out of reach once they have an error.
    @Published private(set) var silent: Set<String> = []
    private func hear(_ host: String, _ isSilent: Bool) {
        guard silent.contains(host) != isSilent else { return }
        if isSilent { silent.insert(host); lines[host]?.values.forEach { $0.doubt() } } else { silent.remove(host) }
    }

    /// The machines to follow are others now.
    var rewatch: (() -> Void)?
    var onEvent: ((String, Cx.Event) -> Void)?
    /// The machine can be reached, for the first time or again.
    var onConnect: ((String) -> Void)?
    /// What a machine had on record for a session just before it was sent
    /// ours, with the name both now have.
    var onRecord: ((String, Cx.SessionInfo) -> Void)?

    private static let key = "conterm.remoteHosts"
    private struct Lane: Hashable {
        var name: String, onlyOwn: Bool
        var isOfBlock: Bool { name != "" && name != "now" }
    }
    private var lines: [String: [Lane: HostLine]] = [:]
    private var watches: [String: HostWatch] = [:]
    private var refreshing: Set<String> = []
    private var stale: Set<String> = []
    private var soon: Set<String> = []

    /// Those that were chosen, which outlast the app.
    private var known: Set<String>
    /// Those that were found; see `AutoConnect`.
    private(set) var automatic: Set<String> = []
    /// Those that had a window since the app was started. What was left running
    /// there still has news when the window has gone elsewhere.
    private(set) var visited: Set<String> = []

    private init() {
        known = Set(InstanceState.defaults.stringArray(forKey: Self.key) ?? []).filter(CxRemote.isValid)
        hosts = Dictionary(uniqueKeysWithValues: known.map { ($0, Host()) })
    }

    func remember(_ host: String) {
        AutoConnect.shared.unhide(host)
        guard known.insert(host).inserted else { return }
        if hosts[host] == nil { hosts[host] = Host() }
        saveKnown()
    }

    func forget(_ host: String) {
        if AutoConnect.shared.isOn { AutoConnect.shared.hide(host) }
        known.remove(host)
        automatic.remove(host)
        visited.remove(host)
        hosts[host] = nil
        records[host] = nil
        saveKnown()
        rewatch?()
        DetachedSessions.shared.update()
    }

    func setAutomatic(_ found: Set<String>) {
        let found = found.filter(CxRemote.isValid), new = found.subtracting(hosts.keys)
        guard found != automatic else { return }
        for host in automatic.subtracting(found).subtracting(known) { hosts[host] = nil }
        automatic = found
        for host in new { hosts[host] = Host() }
        rewatch?()
        new.forEach(refresh)
        DetachedSessions.shared.update()
    }

    private func saveKnown() { InstanceState.defaults.set(known.sorted(), forKey: Self.key) }

    // MARK: Asking

    /// Runs `work` on a connection to `host`. It throws only when the machine
    /// can't be reached; a refusal is an answer.
    /// `now`: somebody waits for it, so it doesn't stand in line behind what is
    /// fetched to be at hand. `lane`: what it only has to wait for its own kind of.
    func ask<T: Sendable>(_ host: String, now: Bool = false, lane: String? = nil, _ work: @escaping @Sendable (Int32) throws -> T,
                                  then: @escaping @MainActor (Result<T, any Error>) -> Void) {
        line(to: host, lane ?? (now ? "now" : "")).ask(work) { result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if case .failure(let e) = result { self.note(host, error: "\(e)") } else { self.note(host, error: nil) }
                    then(result)
                }
            }
        }
    }

    private func line(to host: String, _ name: String) -> HostLine {
        // Found by its name, which may be another's by now.
        let lane = Lane(name: name, onlyOwn: automatic.contains(host))
        if let l = lines[host]?[lane] { return l }
        // An ssh is a program of its own for as long as it is kept, and a server
        // allows ten in one login unless told otherwise. Each block has lanes.
        let l = HostLine("\(host) \(name)", keeps: CxRemote.tailnetName(host) != nil ? 90 : lane.isOfBlock ? 5 : 30) { try CxRemote.connect(host, unattended: true, onlyOwn: lane.onlyOwn) }
        lines[host, default: [:]][lane] = l
        return l
    }
    /// Nobody will ask in this lane again.
    func leave(_ lane: String, on host: String) { for own in [true, false] { lines[host]?[.init(name: lane, onlyOwn: own)] = nil } }

    /// The answer is the machine's own, a refusal included.
    func send(_ r: Cx.Request, to host: String, now: Bool = false, lane: String? = nil, then: @escaping @MainActor (Result<Cx.Reply, any Error>) -> Void) {
        ask(host, now: now, lane: lane, { try CxSocket.call($0, r, timeoutMS: 15_000) }, then: then)
    }

    func note(_ site: Cx.Site, of pane: String, on host: String) {
        guard let i = hosts[host]?.panes.firstIndex(where: { $0.id == pane }) else { return }
        hosts[host]?.panes[i].site = site
    }

    private func note(_ host: String, error: String?) {
        guard hosts[host] != nil, hosts[host]?.error != error else { return }
        hosts[host]?.error = error
        DetachedSessions.shared.update()
    }

    /// Something changed there, and more may at once.
    func refreshSoon(_ host: String) {
        guard soon.insert(host).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
            soon.remove(host)
            refresh(host)
        }
    }

    /// A pane has got through to it, so this can wait no longer either.
    func isThere(_ host: String) { watches[host]?.hurry() }

    func refresh() { hosts.keys.forEach(refresh) }

    func refresh(_ host: String) {
        guard hosts[host] != nil else { return }
        // What it is answering now may be from before the last change.
        guard refreshing.insert(host).inserted else { stale.insert(host); return }
        ask(host, { fd in
            let at = Pulse.now
            return (try CxSocket.call(fd, .init(op: .sessions)).sessions ?? [], try CxSocket.call(fd, .init(op: .list)).panes ?? [], at)
        }) { [self] r in
            refreshing.remove(host)
            if stale.remove(host) != nil { refreshSoon(host) }
            if case .success(let (sessions, panes, at)) = r { heard(from: host, sessions, panes, asked: at) }
        }
    }

    func heard(from host: String, _ sessions: [Cx.SessionInfo], _ panes: [Cx.PaneInfo], asked: Double = Pulse.now) {
        guard hosts[host] != nil else { return }
        hosts[host]?.listed = asked
        hosts[host]?.sessions = sessions
        hosts[host]?.panes = panes
        DetachedSessions.shared.update()
        fetchRecords(from: host)
    }

    // MARK: At hand

    /// What the machine says now, without asking: it is followed, and tells of
    /// every change.
    func current(_ host: String) -> [Cx.SessionInfo]? {
        guard watches[host] != nil, !silent.contains(host), let there = hosts[host], there.error == nil, there.listed != nil else { return nil }
        return there.sessions
    }

    /// The sessions a window is likely to go to next, with their layouts.
    private var records: [String: [String: Cx.SessionInfo]] = [:]
    nonisolated static let recordsKept = 4
    /// Those to have at hand: with something running, the last one shown here
    /// before the others.
    nonisolated static func likely(_ all: [Cx.SessionInfo], last: String?) -> [Cx.SessionInfo] {
        let live = all.filter { ($0.live ?? 0) > 0 && $0.revision != nil }.sorted { ($0.id == last ? 1 : 0, $0.updated) > ($1.id == last ? 1 : 0, $1.updated) }
        return Array(live.prefix(recordsKept))
    }
    /// Whether what was fetched is still what the machine lists.
    nonisolated static func isCurrent(_ record: Cx.SessionInfo, _ listed: Cx.SessionInfo) -> Bool {
        record.revision != nil && record.revision == listed.revision && record.panes == listed.panes
    }

    private func fetchRecords(from host: String) {
        guard let all = current(host) else { return records[host] = nil }
        let wanted = Self.likely(all, last: DetachedSessions.last(on: host)), have = records[host] ?? [:]
        records[host] = have.filter { id, _ in wanted.contains { $0.id == id } }
        let missing = wanted.filter { s in have[s.id].map { !Self.isCurrent($0, s) } ?? true }.map(\.id)
        guard !missing.isEmpty else { return }
        ask(host, { fd in try CxSocket.calls(fd, missing.map { .init(op: .session, id: $0) }, timeoutMS: 15_000) }) { [self] r in
            guard case .success(let replies) = r, records[host] != nil else { return }
            for s in replies.compactMap(\.sessions?.first) { records[host]?[s.id] = s }
        }
    }

    /// A session with its layout, if that is at hand as it is now.
    func record(_ id: String, on host: String) -> Cx.SessionInfo? {
        guard let listed = current(host)?.first(where: { $0.id == id }), var s = records[host]?[id], Self.isCurrent(s, listed) else { return nil }
        s.label = listed.label
        agreed.updateValue(s.label, forKey: s.id)
        s.host = host
        return s
    }

    /// A session with its layout, or the shell `pane` when no session has it;
    /// nil when the machine knows neither.
    func session(_ id: String?, pane: String? = nil, on host: String,
                 then: @escaping @MainActor (Result<Cx.SessionInfo?, any Error>) -> Void) {
        remember(host)
        ask(host, now: true, { fd in
            if let id, let s = try CxSocket.call(fd, .init(op: .session, id: id)).sessions?.first { return s }
            return try CxSocket.call(fd, .init(op: .list)).panes?.first { $0.id == pane ?? id }.map(DetachedSessions.loose)
        }) { [self] (r: Result<Cx.SessionInfo?, any Error>) in
            then(r.map { found in
                guard var s = found else { return nil }
                agreed.updateValue(s.label, forKey: s.id)
                s.host = host
                return s
            })
        }
    }

    // MARK: Records

    /// The name of each session when both machines last had the same one. It
    /// tells a rename there from a rename here.
    private var agreed: [String: String?] = [:]
    private var sending: Set<String> = []
    /// The newest record of a session whose last one is still on its way.
    private var waiting: [String: (record: Cx.SessionInfo, window: String)] = [:]

    nonisolated static func label(ours: String?, theirs: String?, agreed: String?) -> String? {
        theirs == agreed ? ours : theirs
    }

    func put(_ s: Cx.SessionInfo, from window: String, on host: String) {
        remember(host)
        guard sending.insert(s.id).inserted else { waiting[s.id] = (s, window); return }
        if !s.open { showAsLeft(s, on: host) }
        let known = agreed[s.id] ?? s.label
        ask(host, { fd in
            var there = try CxSocket.call(fd, .init(op: .session, id: s.id)).sessions?.first
            var mine = s
            mine.host = nil
            mine.open = false
            mine.openElsewhere = s.open
            if let theirs = there { mine.label = Self.label(ours: s.label, theirs: theirs.label, agreed: known) }
            var r = Cx.Request(op: .put)
            r.session = mine
            r.window = window
            r.elsewhere = true
            let reply = try CxSocket.call(fd, r), ok = reply.ok
            there?.changes = reply.changes
            there?.revision = reply.revision
            there?.label = mine.label
            there?.layout = nil
            return (ok: ok, label: mine.label, there: there)
        }) { [self] r in
            sending.remove(s.id)
            if case .success(let got) = r, got.ok {
                agreed.updateValue(got.label, forKey: s.id)
                if let there = got.there { onRecord?(host, there) }
                if !s.open { refresh(host) }
            } else {
                SessionStore.forgetSent(s.id)
            }
            if let next = waiting.removeValue(forKey: s.id) { put(next.record, from: next.window, on: host) }
        }
    }

    /// Lists a session at once as its window closes, ahead of the answer.
    private func showAsLeft(_ s: Cx.SessionInfo, on host: String) {
        var row = s
        row.layout = nil
        row.host = nil
        row.live = s.panes.count
        row.attached = 0
        hosts[host]?.sessions.removeAll { $0.id == s.id }
        hosts[host]?.sessions.insert(row, at: 0)
    }

    func rename(_ id: String, _ label: String?, on host: String) {
        var r = Cx.Request(op: .rename, id: id)
        r.label = label
        if let i = hosts[host]?.sessions.firstIndex(where: { $0.id == id }) { hosts[host]?.sessions[i].label = label }
        ask(host, { [r] in try CxSocket.call($0, r).ok }) { self.refreshOrReport($0, host) }
    }

    // MARK: Ending

    /// What was asked to end and has not been confirmed, as `cx` arguments.
    private var unfinished: [UUID: (host: String, arguments: [String])] = [:]

    func end(_ id: String, panes: [String], on host: String) {
        var r = Cx.Request(op: .end, id: id)
        r.panes = panes
        // One still to be sent would bring the record back.
        waiting[id] = nil
        hosts[host]?.sessions.removeAll { $0.id == id }
        hosts[host]?.panes.removeAll { panes.contains($0.id) }
        finish(r, on: host, ["end", id])
    }

    func kill(_ pane: UUID, on host: String) {
        finish(.init(op: .kill, id: pane.uuidString), on: host, ["kill", pane.uuidString])
    }

    /// Forget a session whose shells have all exited.
    func forgetIfDead(_ id: String, on host: String) {
        var r = Cx.Request(op: .end, id: id)
        r.onlyIfDead = true
        waiting[id] = nil
        ask(host, { [r] in try CxSocket.call($0, r).ok }) { _ in self.refresh(host) }
    }

    private func finish(_ r: Cx.Request, on host: String, _ arguments: [String]) {
        let key = UUID()
        unfinished[key] = (host, arguments)
        ask(host, { try CxSocket.call($0, r).ok }) { [self] in
            unfinished[key] = nil
            refreshOrReport($0, host)
        }
    }

    private func refreshOrReport(_ r: Result<Bool, any Error>, _ host: String) {
        guard case .failure(let e) = r else { return refresh(host) }
        DropAlert(topic: "Sessions", title: "Can't reach \(CxRemote.display(host))",
                  message: "The change was not made there. \(e)", tone: .bad).ask()
    }

    /// The app is going: what is still to be ended is left to `cx`, which
    /// needs nobody to wait for it.
    func handOver() {
        guard let tool = CxServer.toolPath else { return }
        for (host, arguments) in unfinished.values {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["-S", host] + arguments
            p.environment = ProcessInfo.processInfo.environment.merging(["SSH_ASKPASS_REQUIRE": "never"]) { $1 }
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }

    // MARK: Watching

    /// Follows the machines that have or had a window, those that were found by
    /// themselves, and no others.
    func watch(_ inWindows: Set<String>) {
        visited.formUnion(inWindows)
        let wanted = visited.union(automatic)
        for (host, w) in watches where !wanted.contains(host) {
            w.stop()
            watches[host] = nil
            hear(host, false)
        }
        for host in wanted where watches[host] == nil {
            if hosts[host] == nil { remember(host) }
            let w = HostWatch(host: host, onlyOwn: automatic.contains(host), changed: { [weak self] error in
                self?.note(host, error: error)
                if error == nil {
                    self?.onConnect?(host)
                    self?.refreshSoon(host)
                }
            }, silent: { [weak self] in self?.hear(host, $0) }, event: { [weak self] in self?.onEvent?(host, $0) })
            watches[host] = w
            w.start()
        }
    }
}

/// One machine's events, read on a thread of its own for as long as it is
/// wanted. A lost connection is tried again. Only listening, it would never
/// notice a loss by itself: `Pulse` does.
private final class HostWatch: @unchecked Sendable {
    private let host: String
    private let onlyOwn: Bool
    private let changed: @MainActor (String?) -> Void
    private let silent: @MainActor (Bool) -> Void
    private let event: @MainActor (Cx.Event) -> Void
    private let lock = NSLock()
    private let beat = Beat()
    private let nudge = Nudge()
    private var fd: Int32 = -1
    private var stopped = false

    init(host: String, onlyOwn: Bool, changed: @escaping @MainActor (String?) -> Void,
         silent: @escaping @MainActor (Bool) -> Void, event: @escaping @MainActor (Cx.Event) -> Void) {
        self.host = host
        self.onlyOwn = onlyOwn
        self.changed = changed
        self.silent = silent
        self.event = event
    }

    func start() { Thread.detachNewThread { self.run() } }

    func hurry() {
        if lock.withLock({ fd < 0 && !stopped }) { nudge.give() }
    }

    func stop() {
        lock.withLock {
            stopped = true
            // Ends the read; the thread closes it.
            if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func deliver(_ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { if !self.isStopped { body() } } }
    }

    private func run() {
        // Tries that may follow one another quickly: it was there a moment ago.
        var failures = 0, quick = 0
        while !isStopped {
            do {
                let new = try CxRemote.connect(host, unattended: true, timeout: quick > 0 ? 5 : 10, onlyOwn: onlyOwn)
                failures = 0
                lock.withLock { fd = new }
                let began = Pulse.now
                if !isStopped { listen(new) }
                lock.withLock { fd = -1; _ = close(new) }
                // One that was there a moment ago most likely is again.
                if Pulse.now - began > 30 { quick = 10; continue }
            } catch {
                failures += 1
                quick -= 1
                deliver { self.changed("\(error)"); self.silent(true) }
            }
            guard !isStopped else { return }
            beat.wait(quick > 0 ? 2 : Double(CxRemote.retryDelay(after: failures, to: host)), or: nudge)
        }
    }

    private func listen(_ fd: Int32) {
        // Not as an app: `cx open` over there is for the app over there.
        var r = Cx.Request(op: .watch)
        r.others = true
        r.work = true
        r.tools = true
        r.sites = true
        guard let ask = try? Cx.frame(json: r), CxSocket.writeAll(fd, ask) else { return }
        deliver { self.changed(nil); self.silent(false) }
        var parser = Cx.Parser(), pulse = Pulse()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = pulse.receive(from: fd, beat, into: &buf, ask: { _ = CxSocket.writeAll(fd, Pulse.question) }) { [self] quiet in
                deliver { self.silent(quiet) }
            }
            guard n > 0 else { return deliver { self.silent(true) } }
            parser.push(Data(buf[0..<n]))
            do {
                while let (kind, payload) = try parser.next() {
                    guard kind == .event, let e = try? JSONDecoder().decode(Cx.Event.self, from: payload) else { continue }
                    deliver { self.event(e) }
                }
            } catch { return }
        }
    }
}
