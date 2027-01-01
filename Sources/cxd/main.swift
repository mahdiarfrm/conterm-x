import CxCore
import CxSys
import Foundation

final class Server {
    private(set) var blocks: [String: any Block] = [:]
    /// Those with a screen to attach to, by the block's ID, which is the same.
    var panes: [String: Pane] { blocks.compactMapValues(\.terminal) }
    func pane(_ id: String?) -> Pane? { id.flatMap { blocks[$0]?.terminal } }
    let sessions = Sessions()
    let waiters = Waiters()
    let store = BlockStore()
    private(set) lazy var mirrors = Mirrors(self)
    let transfers = Transfers()
    private(set) var journal = Journal()
    private var clients: [ObjectIdentifier: Client] = [:]
    var clientsNow: [Client] { Array(clients.values) }
    let shares = Shares()
    var guestTimer: DispatchWorkItem?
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
    let maxBlocks = ProcessInfo.processInfo.environment["CX_MAX_PANES"].flatMap(Int.init) ?? 512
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
        var i = Cx.ServerInfo(pid: getpid(), started: started, program: program, outdated: outdated, stays: stays, panes: panes.count,
                              sessions: sessions.list(live: blocks).count, clients: clientList.count, tailnet: tailnet.info)
        i.version = Cx.version
        return i
    }
    /// Whoever was let in and has asked for nothing yet is judged by who may come
    /// in now: they have to come again.
    func dropUnused() { clients.values.filter { $0.who != nil && !$0.hasSpoken }.forEach { $0.close() } }
    var clientList: [Cx.ClientInfo] { clients.values.filter(\.hasSpoken).map(\.info).sorted { $0.since < $1.since } }

    /// Counts a stream while it runs; its connection is no client any more.
    func began() -> @Sendable () -> Void {
        streams += 1
        return { DispatchQueue.main.async { [weak self] in self?.streams -= 1; self?.checkIdle() } }
    }

    private var acceptor: FileWatch?
    private var idle: DispatchWorkItem?
    /// With nothing to keep alive the server leaves, so an updated app
    /// starts its own newer one.
    private let idleExit = Double(ProcessInfo.processInfo.environment["CX_IDLE_EXIT"] ?? "") ?? 60

    private let finishDelay = Double(ProcessInfo.processInfo.environment["CX_FINISH_DELAY"] ?? "") ?? 5

    /// `set` was asked for by name, so it goes before what the user's file says.
    func open(id: String, size: Cx.Size, cwd: String?, env: [String: String], set: [String: String] = [:]) throws -> Pane {
        // A pane that was running when the Mac went down comes back where it
        // was, with its history and its conversation.
        try checkRoom()
        let before = store.pane(id)
        // Asked for from another machine: the user's basics are to be had here.
        let theirs = TerminalFile.shared.program
        let env = env["HOME"] == nil ? CxTools.basicEnvironment().merging(env) { $1 } : env
        let cwd = Self.folder(cwd ?? theirs.folder, env)
        let p = try Pane(id: id, size: size, cwd: before?.cwd ?? cwd, env: env,
                         own: (theirs.env ?? [:]).merging(set) { $1 }, history: before?.history)
        p.comesBack(from: before)
        if let line = before?.resumeLine(home: Pane.home(of: env)) { p.typeWhenReady(line) }
        take(p)
        store.dropEnded(id)
        opened(p)
        log("open \(id) pid \(p.pid)")
        return p
    }

    /// Tells of a block of any type, and lets go of it once it has ended.
    private func take(_ b: any Block) {
        b.onState = { [weak self, weak b] in
            guard let self, let b else { return }
            self.stateChanged(b)
            guard b.savesChanges, self.saving.insert(b.id).inserted else { return }
            // Several changes make one write.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak b] in
                guard let self, let b else { return }
                self.saving.remove(b.id)
                if self.blocks[b.id] === b { b.save(to: self) }
            }
        }
        b.onEvent = { [weak self, weak b] in if let self, let b { self.happened(b, $0, $1) } }
        b.onClosed = { [weak self, weak b] in if let self, let b, self.blocks[b.id] === b { self.ended(b, $0) } }
        blocks[b.id] = b
        noteRunning()
        if let p = b.terminal { follow(p, of: b) }
        if let f = b as? FileBlock {
            f.makeTerminal = { [weak self] program, f in
                guard let self else { throw BlockFailure("the server is gone") }
                return try self.terminal(for: f, program)
            }
            f.askPage = { [weak self, weak f] what, within, answer in
                guard let self, let f else { return }
                tell(asked(asks.add(what, of: f.id, within: within, answer), of: f.id))
            }
        }
    }
    private func asked(_ id: String, of block: String) -> Cx.Event {
        var e = Cx.Event(.asked, session: sessions.session(of: block))
        e.block = block
        e.text = id
        return e
    }
    /// To an app that begins to listen because a page is to be shown there.
    func tellAsked(_ c: Client) {
        guard c.guest == nil else { return }
        for a in asks.open { if let d = try? JSONEncoder().encode(asked(a.id, of: a.block)) { c.sendEvent(d) } }
    }
    private var saving: Set<String> = []
    let asks = PageAsks()

    /// What is worth finding again in the session's timeline.
    private func remember(_ e: Cx.Event, _ p: Pane) {
        guard let session = e.session else { return }
        if e.event == .agent {
            guard let a = e.agent, a.phase != .working else { return }
            sessions.note(.init(event: "agent", pane: p.id, text: "\(a.tool) \(a.phase.rawValue)"), in: session)
        } else if let status = e.exitCode, let c = e.command, !c.isEmpty, !c.hasPrefix(" ") {
            // One typed after a space isn't to be remembered, as shells have it.
            sessions.note(.init(event: "command", pane: p.id, text: String(c.prefix(1000)), status: status, seconds: p.activity.began.map { -$0.timeIntervalSinceNow }), in: session)
        }
    }

    private func ended(_ b: any Block, _ status: Int32?) {
        let session = sessions.session(of: b.id), isAttachable = b.contract.isAttachable
        blocks[b.id] = nil
        asks.drop(of: b.id)
        if isAttachable || session != nil {
            var e = Cx.Event(.exited, pane: b.id, session: session)
            e.exitCode = status
            tell(e)
            if let session { sessions.note(.init(event: "exited", pane: b.id, status: status), in: session) }
        }
        closed(b, status: status)
        guard isAttachable else {
            if let session {
                sessions.dropFinished(after: b.id, live: blocks, isAttachable: false)
                forget(b.id, from: session)
            } else { store.remove(b.id) }
            return checkIdle()
        }
        ended = ended.suffix(199) + [(b.id, status ?? -1)]
        if let s = b.terminal?.changesToSave() { store.save(s) }
        checkIdle()
        // At a restart every shell ends moments before the server does.
        // The wait keeps that from looking like the user finishing.
        DispatchQueue.main.asyncAfter(deadline: .now() + finishDelay) {
            self.sessions.dropFinished(after: b.id, live: self.blocks)
            if self.blocks[b.id] == nil { self.forget(b.id, from: session) }
            self.noteRunning()
        }
    }
    /// For a restart of the machine: what starts again then.
    private func noteRunning() {
        guard !isNoting else { return }
        isNoting = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isNoting = false
            store.note(running: Set(blocks.values.lazy.filter { $0.terminal != nil }.map(\.id)).union(toStart))
        }
    }
    private var isNoting = false
    /// Those that are still to be started again.
    private var toStart: Set<String> = []
    /// While its session is there the layout can be taken back to when it was.
    private func forget(_ id: String, from session: String?) {
        if let session, sessions.has(session) { store.setAside(id, from: session) } else { store.remove(id) }
    }

    /// Takes back the last change to a session's layout. A pane that was closed
    /// starts again where it was, with its history; one that was opened is
    /// closed, unless something runs in it.
    func undo(_ id: String, again: Bool, who: String?) throws -> [LayoutChange] {
        let (all, undoes) = try sessions.undoing(id, again: again)
        for c in all where c.kind == .remove {
            if let p = c.pane.flatMap({ blocks[$0] })?.terminal, p.running { throw BlockFailure("\(p.activity.command ?? "a program") runs in the pane it would close, \(p.id)") }
        }
        try checkRoom()
        let made = try sessions.make(all, undoes: undoes, in: id, who: who)
        for c in made {
            guard let p = c.pane else { continue }
            if c.kind == .place, c.host == nil, blocks[p] == nil { bringBack(p, in: id, folder: c.cwd, type: c.type) }
            tell(c, in: id)
        }
        for c in made where c.kind == .remove { if let p = c.pane { blocks[p]?.close() } }
        return made
    }
    private func bringBack(_ id: String, in session: String, folder: String?, type: String? = nil) {
        // What is kept of it is newer than what was put away when it ended.
        if store.pane(id) == nil, store.records[id] == nil { _ = store.takeBack(id) }
        if let r = store.records[id] { return bring(back: r) }
        guard type == nil else { return }
        do { _ = try open(id: id, size: store.pane(id)?.size ?? .init(cols: 100, rows: 30), cwd: folder, env: shellEnvironment(like: nil, in: session, or: nil)) }
        catch { log("cannot bring back \(id): \(error)") }
    }

    /// After a restart of the machine every shell that ran starts again, with its
    /// history and the agent that was in it, whether or not a window comes to
    /// show it. When it isn't known what ran, all that have a place do.
    private func startAgain(_ known: Set<String>?) {
        sessions.reopen()
        let ran = known ?? Set(sessions.terminals.flatMap { $0.panes.map(\.id) })
        toStart = ran
        // It says what every shell starts with.
        TerminalFile.shared.read { [weak self] in
            guard let self else { return }
            startAgain(sessions.terminals.map { s in (s.session, s.panes.filter { ran.contains($0.id) }) }[...])
        }
    }
    /// One session after the other: all agents at once would hold up a login.
    /// The shells of one start together, or it would seem finished should the
    /// first of them end at once.
    private func startAgain(_ left: ArraySlice<(session: String, panes: [(id: String, folder: String?)])>) {
        guard let next = left.first else {
            toStart = []
            return noteRunning()
        }
        // A window may have been faster, or have closed it.
        let missing = next.panes.filter { blocks[$0.id] == nil && !store.unreadable.contains($0.id) && sessions.session(of: $0.id) == next.session }
        for p in missing { bringBack(p.id, in: next.session, folder: p.folder) }
        toStart.subtract(next.panes.map(\.id))
        DispatchQueue.main.asyncAfter(deadline: .now() + (missing.isEmpty ? 0 : 0.3)) { [weak self] in self?.startAgain(left.dropFirst()) }
    }

    /// Tells what happens in a block's terminal, as a pane and as the block.
    private func follow(_ p: Pane, of b: any Block) {
        let file = b as? FileBlock
        p.onExit = { [weak b, weak file] p in if let file { file.terminalClosed(p.exitStatus) } else { b?.onClosed?(p.exitStatus) } }
        p.activity.onChange = { [weak self, weak p, weak b, weak file] kind in
            guard let self, let p, let b else { return }
            var e = Cx.Event(kind, pane: p.id, session: self.sessions.session(of: p.id))
            if kind == .agent { e.agent = p.activity.agent }
            else { e.command = p.activity.command; e.exitCode = p.activity.exitCode; e.did = p.activity.did }
            self.tell(e)
            self.remember(e, p)
            let data = kind == .agent ? p.activity.agent.map(Pane.json) ?? .object([:])
                : .object(some: ["command": e.command.map { .text($0) }, "status": e.exitCode.map { .integer(Int($0)) }])
            self.happened(b, kind.rawValue, data)
            self.stateChanged(b)
            file?.heard(kind.rawValue, data)
        }
        p.onWork = { [weak self, weak p] work in
            guard let self, let p else { return }
            var e = Cx.Event(.work, pane: p.id, session: self.sessions.session(of: p.id))
            e.work = work
            self.pass(e) { $0.watchesWork }
        }
        p.onSite = { [weak self, weak p] site in
            guard let self, let p else { return }
            var e = Cx.Event(.site, pane: p.id, session: self.sessions.session(of: p.id))
            e.site = site
            self.pass(e) { $0.watchesSites }
        }
        p.onTool = { [weak self, weak p] call in
            guard let self, let p else { return }
            var e = Cx.Event(.tool, pane: p.id, session: self.sessions.session(of: p.id))
            e.text = call
            self.pass(e) { $0.watchesTools }
        }
        p.onOutput = { [weak self, weak b] in if let self, let b { self.printed(b) } }
        if file != nil { p.onState = { [weak b] in b?.onState?() } }
        p.sharesName = { [weak self, weak p] name in self?.panes.values.first { $0.label == name && $0 !== p }?.id }
    }

    /// To those that asked for its kind. The journal doesn't keep it.
    private func pass(_ e: Cx.Event, to wants: (Client) -> Bool) {
        guard let d = try? JSONEncoder().encode(e) else { return }
        for c in clients.values where wants(c) && c.topics.contains(.pane) && c.hears(e) { c.sendEvent(d) }
    }

    /// The first program of a block's terminal, with what was on its screen
    /// before the machine went down.
    private func terminal(for f: FileBlock, _ program: BlockHost.Program) throws -> Pane {
        let before = store.pane(f.id), size = opening[f.id]
        let env = shellEnvironment(like: nil, in: sessions.session(of: f.id), or: nil)
        let p = try Pane(id: f.id, size: size ?? .init(cols: 100, rows: 30), cwd: Self.folder(program.folder ?? f.folder, env),
                         env: env, own: program.env ?? [:], history: before?.history, command: program.command)
        opening[f.id] = nil
        p.comesBack(from: before)
        p.call(it: f.contract.type)
        follow(p, of: f)
        log("\(f.contract.type) \(f.id) runs pid \(p.pid)")
        return p
    }
    /// The size of what a new block is beside, until its program starts.
    private var opening: [String: Cx.Size] = [:]
    private static func folder(_ f: String?, _ env: [String: String]) -> String? {
        f.map { $0 == "~" || $0.hasPrefix("~/") ? (env["HOME"] ?? NSHomeDirectory()) + $0.dropFirst() : $0 }
    }

    // MARK: Blocks

    private func checkRoom() throws {
        guard blocks.count < maxBlocks else { throw CxSocket.Failure("\(blocks.count) panes are open, which is the limit") }
    }

    /// Where a new block is shown; without a session, on another machine.
    struct Spot { var session: String?, beside: (any Block)?, axis: Cx.Axis? }

    /// Opens a block of any type and gives its ID.
    func open(type: String, args: JSON, folder: String?, in spot: Spot?, _ done: @escaping (Result<String, BlockFailure>) -> Void) {
        do {
            try checkRoom()
            if let builtIn = builtInBlock(type) {
                let args = try builtIn.contract.takes.check(args, of: "opening a \(type)")
                return done(.success(try builtIn.open(args, folder: folder, in: spot, on: self).id))
            }
            let path = try BlockFiles.path(type)
            var b: FileBlock?
            b = FileBlock(path: path, args: args, folder: Self.folder(folder, CxTools.basicEnvironment())) { [weak self] r in
                // Until now nothing else held it.
                defer { b = nil }
                guard let self else { return }
                done(r.flatMap { b in
                    if spot != nil, !b.contract.isVisible {
                        b.close()
                        return .failure(.init("\(b.contract.type) can't be shown: its file has no view"))
                    }
                    self.take(b)
                    b.save(to: self)
                    self.opening[b.id] = spot?.beside?.terminal?.size
                    self.opened(b)
                    log("open \(b.contract.type) \(b.id)")
                    guard let spot, let session = spot.session else { return .success(b.id) }
                    do {
                        // It may have been closed while this one got ready.
                        let beside = spot.beside.flatMap { self.blocks[$0.id] }
                        try self.place(b, in: session, beside: beside, axis: spot.axis, cwd: b.state["folder"]?.text, title: b.contract.type)
                        return .success(b.id)
                    } catch { b.close(); return .failure(.init("\(error)")) }
                })
            }
        } catch { done(.failure(error as? BlockFailure ?? .init("\(error)"))) }
    }

    /// What was last told of each block's state.
    private var told: [String: JSON] = [:]
    private func opened(_ b: any Block) {
        told[b.id] = b.state
        if b.contract.isAttachable { tell(Cx.Event(.opened, pane: b.id)) }
        happened(b, "opened", .object(["type": .text(b.contract.type)]))
    }
    private func closed(_ b: any Block, status: Int32?) {
        told[b.id] = nil
        happened(b, "closed", .object(some: ["status": status.map { .integer(Int($0)) }]))
    }
    /// Tells only what is new in it, if anything.
    private func stateChanged(_ b: any Block) {
        guard blocks[b.id] === b, let before = told[b.id]?.fields else { return }
        let now = b.state.fields
        var new = now.filter { before[$0.key] != $0.value }
        for k in before.keys where now[k] == nil { new[k] = .null }
        guard !new.isEmpty else { return }
        told[b.id] = .object(now)
        happened(b, "changed", .object(["state": .object(new)]))
        // Apps have the streams from the lists, and draw the pane by them.
        if b.contract.streams.contains(where: { s in s.at.map { (before[$0]?.text == "") != (now[$0]?.text == "") } == true }), let session = sessions.session(of: b.id) {
            tell(Cx.Event(.arranged, pane: b.id, session: session))
        }
    }
    /// Of a block that is there for one call, only what it has to tell the user
    /// is for others.
    func noticed(_ b: any Block, _ name: String, _ data: JSON) { if name == "notice" { happened(b, name, data) } }
    private func happened(_ b: any Block, _ name: String, _ data: JSON) {
        var e = Cx.Event(.block, session: sessions.session(of: name == "notice" ? data["pane"]?.text ?? b.id : b.id))
        e.block = b.id; e.name = name; e.data = data
        tell(e, aboutTerminal: b.contract.isAttachable)
    }
    func info(_ b: any Block) -> BlockInfo {
        .init(id: b.id, type: b.contract.type, created: b.created, session: sessions.session(of: b.id), state: b.state, problem: b.problem,
              terminal: b.contract.isAttachable ? true : nil, starting: b.isStarting ? true : nil)
    }

    /// The shells of a server that crashed or was replaced.
    private func adopt() {
        var found: [String: Pane] = [:]
        for h in Hold.all() {
            let p = Pane(h)
            found[p.id] = p
            log("took over \(p.id) pid \(p.pid)")
        }
        for r in store.records.values { bring(back: r, terminal: found.removeValue(forKey: r.id)) }
        var all: [any Block] = []
        for p in found.values {
            // A program whose block is gone is of no use to anyone. One whose
            // block can't be read may be, and goes on as a terminal.
            if p.isProgram, !store.unreadable.contains(p.id) { end(p) } else { all.append(p) }
        }
        for b in all {
            take(b)
            told[b.id] = b.state
        }
    }
    /// Held until it is gone, or nobody would see to it that it is.
    private var ending: [String: Pane] = [:]
    private func end(_ p: Pane) {
        ending[p.id] = p
        p.onExit = { [weak self] in self?.ending[$0.id] = nil }
        p.kill()
    }
    /// A block from its record.
    func bring(back r: FileBlock.Record, terminal: Pane? = nil) {
        let b = FileBlock(r, terminal: terminal)
        if terminal == nil { b.resume = store.pane(r.id)?.resumeLine(home: Pane.home(of: ProcessInfo.processInfo.environment)) }
        take(b)
        told[b.id] = b.state
    }

    func drop(_ c: Client) {
        clients[ObjectIdentifier(c)] = nil
        for s in sent where s.client == ObjectIdentifier(c) { keep(s.offer) }
        sent.removeAll { $0.client == ObjectIdentifier(c) }
        waiters.drop(c)
        transfers.drop(c)
        lent.removeValue(forKey: ObjectIdentifier(c))?.stop()
        checkIdle()
    }

    /// Watching is not using: a watcher alone doesn't keep the server up.
    private var inUse: Bool { !blocks.isEmpty || streams > 0 || clients.values.contains { !$0.watching && !$0.followsTransfers } }

    /// Panes with output that hasn't been told yet.
    private var printing: Set<String> = []
    private func printed(_ b: any Block) {
        guard let p = b.terminal, !printing.contains(p.id), clients.values.contains(where: { $0.watchesOutput || $0.topics.contains(.terminal) }) else { return }
        printing.insert(p.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak p, weak b] in
            guard let self, let p, let b else { return }
            self.printing.remove(p.id)
            guard self.blocks[p.id] === b else { return }
            self.stateChanged(b)
            var e = Cx.Event(.output, pane: p.id, session: self.sessions.session(of: p.id))
            e.line = p.line
            e.title = p.title
            e.changed = p.printedAt?.timeIntervalSince1970
            guard let d = try? JSONEncoder().encode(e) else { return }
            for c in self.clients.values where c.watchesOutput && c.topics.contains(.pane) && c.hears(e) { c.sendEvent(d) }
        }
    }

    func tell(_ c: LayoutChange, in session: String) {
        var e = Cx.Event(c.kind == .name ? .renamed : .arranged, pane: c.pane, session: session)
        e.change = c
        if c.kind == .name { e.label = c.title }
        tell(e)
    }
    func tell(_ e: Cx.Event, aboutTerminal: Bool = false) {
        var e = e
        let topic: Topic = e.event != .block ? .pane : aboutTerminal ? .terminal : .other
        if Journal.keeps(e) { e.number = journal.next() }
        guard let d = try? JSONEncoder().encode(e) else { return }
        if let n = e.number { journal.add(d, n, topic) }
        for c in clients.values where c.watching && c.topics.contains(topic) && c.hears(e) { c.sendEvent(d) }
        // A pane may have gone to another session.
        if e.event != .block, clients.values.contains(where: { $0.guest != nil }) { checkGuests() }
    }
    /// The phone or tablet the user typed on last, nil for a computer.
    var typedOn: String? { didSet { typedAt = Date() } }
    private var typedAt = Date.distantPast
    enum Recipient { case computer, phone(String), later(String?) }
    /// Where a page or file goes: to the phone or tablet typed on last, or to
    /// any that looks on while there is no app on a computer. A locked phone is
    /// gone for the server, which is no reason to give it to another device.
    func recipient(_ target: String?) -> Recipient {
        let all = clients.values.filter { $0.watching && $0.guest == nil }.compactMap(\.device)
        if target == "mac" { return .computer }
        if let d = all.first(where: { $0 == typedOn }) { return .phone(d) }
        if target == "phone" { return all.first.map(Recipient.phone) ?? .later(typedOn) }
        if let typedOn, typedAt.timeIntervalSinceNow > -1800 { return .later(typedOn) }
        return hasApp ? .computer : all.first.map(Recipient.phone) ?? .computer
    }
    /// Offers for a phone: those it isn't there for, and those sent to one that
    /// has yet to say that they arrived. It may have been falling asleep.
    private struct Offer { var event: Cx.Event, device: String?, at = Date() }
    private var waiting: [Offer] = [], sent: [(client: ObjectIdentifier, offer: Offer)] = []
    /// A page or file, only to the device it is for.
    func offer(_ e: Cx.Event, to r: Recipient) {
        var phone: String?
        switch r {
        case .later(let d): return keep(.init(event: e, device: d))
        case .phone(let d): phone = d
        case .computer: break
        }
        guard let d = try? JSONEncoder().encode(e) else { return }
        for c in clients.values where c.watching && c.device == phone && c.guest == nil {
            c.sendEvent(d)
            if phone != nil, c.confirms { sent.append((ObjectIdentifier(c), .init(event: e, device: phone))) }
        }
    }
    private func keep(_ o: Offer) {
        waiting.removeAll { $0.event.text == o.event.text && $0.device == o.device || $0.at.timeIntervalSinceNow < -86400 }
        waiting = waiting.suffix(9) + [o]
    }
    /// One ping for each, in their order. A phone that has it has it, by
    /// whichever of its connections.
    func confirmed(by c: Client) {
        guard let o = sent.first(where: { $0.client == ObjectIdentifier(c) })?.offer else { return }
        sent.removeAll { $0.offer.device == o.device && $0.offer.event.text == o.event.text }
    }
    /// A phone looks on again. Its connection of before may not be missed yet.
    func offerWaiting(to c: Client) {
        guard let device = c.device, c.guest == nil else { return }
        for s in sent where s.offer.device == device && s.client != ObjectIdentifier(c) { keep(s.offer) }
        sent.removeAll { $0.offer.device == device && $0.client != ObjectIdentifier(c) }
        let its = waiting.filter { $0.device == nil || $0.device == device }
        waiting.removeAll { $0.device == nil || $0.device == device }
        for o in its where o.at.timeIntervalSinceNow > -86400 { offer(o.event, to: .phone(device)) }
    }
    /// Whether an app is there to act on `show` and `focus`.
    var hasApp: Bool { clients.values.contains { $0.isApp } }

    /// A pane started from the command line, with its place in a session.
    /// The session that a pane beside another is in.
    func home(of b: any Block) throws -> String {
        if let s = sessions.session(of: b.id) { return s }
        guard !b.isShown else { throw BlockFailure("that pane is not in a session") }
        // One on its own becomes a session to be split.
        let session = UUID().uuidString
        _ = try sessions.add(.init(pane: b.id, cwd: b.state["folder"]?.text, type: b.placedType, streams: b.placedStreams), to: session, label: nil,
                             title: b.state["title"]?.text ?? b.untitled)
        return session
    }

    /// Shows a block in a session, beside a pane or in a tab of its own.
    func place(_ b: any Block, in session: String, beside: (any Block)?, axis: Cx.Axis?, cwd: String?, label: String? = nil, title: String) throws {
        let place = Cx.Placement(pane: b.id, beside: beside?.id, axis: beside == nil ? nil : axis ?? .horizontal, cwd: cwd,
                                 type: b.placedType, streams: b.placedStreams)
        try record(place, in: session, label: label, title: title)
    }

    /// The same for one on another machine, which this server only has a place
    /// for. Gives the session.
    func place(_ p: Cx.Placement, in session: String?, title: String?) throws -> String {
        guard let host = p.host, CxRemote.isValid(host) else { throw BlockFailure("place needs the machine it runs on") }
        // Panes are told apart by their IDs alone, on every machine.
        guard let id = UUID(uuidString: p.pane)?.uuidString, blocks[id] == nil, sessions.session(of: id) == nil else {
            throw BlockFailure("\(p.pane) can't be placed: it is no ID, or has a place already")
        }
        var p = p
        p.pane = id
        let home: String
        if let beside = p.beside {
            if let b = blocks[beside] { home = try self.home(of: b) }
            else if let s = sessions.session(of: beside) { home = s }
            else { throw BlockFailure("no such pane: \(beside)") }
            p.axis = p.axis ?? .horizontal
        } else {
            guard let session, sessions.get(session, live: [:]) != nil else { throw BlockFailure("no such session: \(session ?? "")") }
            home = session
            p.axis = nil
        }
        if let there = sessions.get(home, live: [:])?.host { throw BlockFailure("that session is on \(there)") }
        try record(p, in: home, label: nil, title: title ?? p.type ?? "Shell")
        return home
    }

    private func record(_ place: Cx.Placement, in session: String, label: String?, title: String) throws {
        let change = try sessions.add(place, to: session, label: label, title: title)
        var e = Cx.Event(.placed, pane: place.pane, session: session)
        e.placement = place
        e.change = change
        tell(e)
    }

    /// The nearest shell the app started knows the app's terminal settings;
    /// without one the client's own suggestion has to do.
    private func shellEnvironment(like beside: Pane?, in session: String?, or given: [String: String]?) -> [String: String] {
        let recorded = session.flatMap { sessions.get($0, live: blocks)?.panes } ?? []
        let like = beside ?? recorded.lazy.compactMap { self.pane($0) }.first
            ?? panes.values.filter { $0.baseEnv["GHOSTTY_RESOURCES_DIR"] != nil }.max { $0.created < $1.created }
        var env = like?.lends ?? given ?? CxTools.basicEnvironment()
        for k in ["CONTERM_RESTORE_COMMAND", "CONTERM_RESTORE_SCROLLBACK"] { env[k] = nil }
        return env
    }

    /// `beside` may be a block of any type; from one with a terminal the new one
    /// takes its size and settings too.
    /// Without a session it is nowhere to be seen here.
    func start(_ r: Cx.Request, in session: String?, beside block: (any Block)?) throws -> Pane {
        let beside = block?.terminal
        let env = shellEnvironment(like: beside, in: session, or: r.env)
        let cwd = r.cwd ?? block?.state["folder"]?.text
        let p = try open(id: UUID().uuidString, size: beside?.size ?? .init(cols: 100, rows: 30), cwd: cwd, env: env, set: r.set ?? [:])
        let title = r.text ?? cwd.map { ($0 as NSString).lastPathComponent } ?? "Session"
        if let session { do { try place(p, in: session, beside: block, axis: r.axis, cwd: cwd, label: r.label, title: title) } catch { p.kill(); throw error } }
        if let c = r.text, !c.isEmpty { p.typeWhenReady(c) }
        return p
    }

    func checkIdle() {
        idle?.cancel()
        idle = nil
        guard !inUse else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.inUse else { return }
            Disk.shared.flush()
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
        sessions.onStored = { [weak self] in
            guard let self, clients.values.contains(where: { $0.guest != nil }) else { return }
            // Whoever changes them isn't done yet.
            DispatchQueue.main.async { [weak self] in self?.checkGuests() }
        }
        sessions.onGone = { [weak self] in self?.store.forgetEnded(of: $0) }
        sessions.onRemoved = { [weak self] id, c in self?.tell(c, in: id) }
        let were = journal.takeOver()
        store.load(sessions: sessions.isWhole ? Set(sessions.list(live: [:]).flatMap(\.panes)) : nil)
        let ran = store.ran()
        adopt()
        if Journal.machineRestarted() { startAgain(ran) }
        // Ended while no server was there to tell.
        for id in were where blocks[id] == nil { tell(.init(.exited, pane: id, session: sessions.session(of: id))) }
        startSaving()
        cleanUploads()
        mirrors.load()
        transfers.load()
        _ = programWas
        tailnet.onClient = { [weak self] in self?.adopt($0, who: $1, guest: $2) }
        tailnet.guests = { [weak self] in self?.shares.guests ?? [] }
        shares.load(sessions: Set(sessions.list(live: [:]).map(\.id)))
        checkGuests()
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
        let s = watchFile(fd)
        s.setEventHandler { [weak self] in self?.accept(fd) }
        acceptor = s
        s.resume()
        checkIdle()
        log("listening on \(path) as pid \(getpid())")
    }

    private var saver: DispatchSourceTimer?
    private var terminate: DispatchSourceSignal?
    private let saveEvery = Double(ProcessInfo.processInfo.environment["CX_SAVE_EVERY"] ?? "") ?? 30

    /// Now and every hour: a server can stay for months, and a closed pane is
    /// to be gone after a day.
    private func cleanUploads() {
        Uploads.clean()
        store.clean()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3600) { [weak self] in self?.cleanUploads() }
    }

    private func startSaving() {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + saveEvery, repeating: saveEvery, leeway: .seconds(5))
        t.setEventHandler { [weak self] in
            // One at a time, so a keystroke never waits for all of them.
            for b in (self?.blocks ?? [:]).values {
                DispatchQueue.main.async { [weak self, weak b] in if let self { b?.save(to: self) } }
            }
            LogFile.trim()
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
              !tailnet.node.signingIn, !pairing.isPairing, blocks.values.allSatisfy(\.isQuiet) else { return }
        saveAll()
        journal.leave(blocks: blocks.values.filter(\.contract.isAttachable).map(\.id))
        Disk.shared.flush()
        log("replaced by a newer version, with \(blocks.count) shells")
        _ = withCStrings([program]) { execv(program, $0) }
        log("cannot start \(program): \(String(cString: strerror(errno)))")
    }

    /// Ends the shells too, the way a restart of the machine does: the panes
    /// come back with the next server.
    func stop() -> Never {
        // Or they would start the next one at once.
        for c in clients.values where c.isAttached { c.reply(.init(ok: false, error: "the server was stopped")) }
        saveAll()
        for p in panes.values { p.hangUp() }
        leave(goesOn: false)
    }

    /// Ends only the server. Its shells wait for the next one.
    func leave(goesOn: Bool = true) -> Never {
        if goesOn { journal.leave(blocks: blocks.values.filter(\.contract.isAttachable).map(\.id)) }
        saveAll()
        log("told to stop; saved \(panes.count) panes")
        unlink(CxSocket.path)
        exit(0)
    }

    /// Before the server goes. The programs of blocks go with it.
    private func saveAll() {
        mirrors.leave()
        transfers.leave()
        for b in blocks.values {
            (b as? FileBlock)?.leave()
            b.save(to: self)
        }
        Disk.shared.flush()
    }

    private func accept(_ listener: Int32) {
        let fd = sysAccept(listener)
        guard fd >= 0 else { return }
        var uid: uid_t = 0
        guard cx_peer_uid(fd, &uid) == 0, uid == getuid() else { close(fd); return }
        adopt(fd, who: nil)
    }

    private func adopt(_ fd: Int32, who: String?, guest: String? = nil) {
        if let guest, clients.values.count(where: { $0.guest.map { Shares.same($0, guest) } == true }) >= 16 {
            log("a guest has too many connections")
            sysClose(fd)
            return
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let c = Client(fd: fd, server: self, who: who, guest: guest)
        clients[ObjectIdentifier(c)] = c
        idle?.cancel()
        idle = nil
    }
}


if CommandLine.arguments.dropFirst().first == Access.argument { Access.answer() }
if CommandLine.arguments.dropFirst().first == "--version" { print("cxd \(Cx.version)"); exit(0) }
cx_unblock_signals()
signal(SIGPIPE, SIG_IGN)
signal(SIGHUP, SIG_IGN)
_ = chdir("/")
Files.raise()
// Found now: on Linux an update moves the running program's file away.
_ = CxTools.directory
let server = Server()
do { try server.listen() } catch { log("\(error)"); exit(1) }
dispatchMain()
