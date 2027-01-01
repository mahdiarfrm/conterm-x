import CxCore
import Foundation

/// Sessions that others may see over the tailnet. A guest is somebody who isn't
/// let in otherwise, and reaches the panes of those sessions and nothing else.
final class Shares {
    private(set) var all: [Cx.Share] = []
    private let file = (CxSocket.path as NSString).deletingPathExtension + "-shares.json"

    func load(sessions: Set<String>) {
        guard let d = FileManager.default.contents(atPath: file) else { return }
        do { all = try JSONDecoder().decode([Cx.Share].self, from: d).filter { sessions.contains($0.session) } } catch { log("the shares can't be read, so there are none: \(error)") }
    }

    func add(_ s: Cx.Share) throws { try keep(all.filter { !($0.session == s.session && Self.same($0.who, s.who)) } + [s]) }
    /// Nil stands for each.
    func remove(session: String?, who: String?) throws {
        try keep(all.filter { s in !((session.map { $0 == s.session } ?? true) && (who.map { Self.same($0, s.who) } ?? true)) })
    }
    private func keep(_ new: [Cx.Share]) throws {
        let d = try JSONEncoder().encode(new)
        try d.write(to: URL(fileURLWithPath: file), options: .atomic)
        chmod(file, 0o600)
        all = new
    }

    static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
    static var isOn: Bool { !Policy.current.forbids(.sharing) }

    /// What `who` may see now.
    func current(_ who: String) -> [Cx.Share] {
        guard Self.isOn else { return [] }
        return all.filter { Self.same($0.who, who) && $0.until.map { $0 > Date() } != false }
    }
    /// Those who may see anything.
    var guests: Set<String> { Self.isOn ? Set(all.filter { $0.until.map { $0 > Date() } != false }.map { $0.who.lowercased() }) : [] }
}

extension Server {
    /// The share that lets a guest at a pane or other block.
    func share(_ guest: String, of block: String) -> Cx.Share? {
        shares.current(guest).filter {
            // What it only shows of another machine isn't shared with it.
            sessions.get($0.session, live: [:]).map { $0.panes.contains(block) && $0.hosts?[block] == nil } == true
        }.max { !$0.typing && $1.typing }
    }

    /// Whether a guest is told of an event. Only what says what happened to a
    /// pane of theirs: the others ask the app for something, or tell of a
    /// change that other sessions are part of.
    func tells(_ guest: String, of e: Cx.Event) -> Bool {
        guard [.opened, .exited, .command, .work, .agent, .output, .block].contains(e.event), let id = e.pane else { return false }
        return share(guest, of: id) != nil
    }

    /// What a guest asked for, made as small as they may have it, or why not.
    /// Whatever isn't named here is refused, what a later version adds too.
    func admit(_ r: Cx.Request, from guest: String) -> Result<Cx.Request, BlockFailure> {
        let no = BlockFailure("not for a guest: only the sessions shared with you, and only what is in them")
        var r = r
        r.device = nil
        r.label = nil
        switch r.op {
        // `rest` changes nothing for one: a guest is never the one in use.
        case .ping, .list, .sessions, .rest: return .success(r)
        case .watch:
            // How the user gets to a machine is not for them, only what is on the screen.
            r.sites = nil
            return .success(r)
        case .session: return shares.current(guest).contains { $0.session == r.id } ? .success(r) : .failure(no)
        case .attach:
            // A program's own socket can do whatever the program can.
            guard let id = r.id, share(guest, of: id) != nil, r.stream == nil else { return .failure(no) }
            // Or a shell would be started for one that is gone.
            r.existingOnly = true
            return .success(r)
        case .read, .wait: return r.id.flatMap { share(guest, of: $0) } != nil ? .success(r) : .failure(no)
        case .send, .run:
            guard let s = r.id.flatMap({ share(guest, of: $0) }) else { return .failure(no) }
            return s.typing ? .success(r) : .failure(.init("this session is shared with you to watch"))
        case .block:
            guard let q = r.block else { return .failure(no) }
            if q.verb == .list { return .success(r) }
            guard let id = q.id, let s = share(guest, of: id), let b = blocks[id] else { return .failure(no) }
            switch q.verb {
            case .inspect: return .success(r)
            case .call:
                // One that only looks may still look at any file, so who
                // watches gets what is shown and no more.
                if q.method == BlockView.method.name, q.args.map({ $0.fields.isEmpty }) ?? true { return .success(r) }
                guard s.typing else { return .failure(.init("this session is shared with you to watch")) }
                return b.contract.methods.contains { $0.name == q.method && $0.effect != .end && $0.name != "rename" } ? .success(r) : .failure(no)
            default: return .failure(no)
            }
        default: return .failure(no)
        }
    }

    /// What of an answer a guest may see.
    func cut(_ a: Cx.Reply, for guest: String) -> Cx.Reply {
        var a = a
        a.panes = a.panes?.filter { share(guest, of: $0.id) != nil }.map { var p = $0; p.site = nil; return p }
        a.saved = a.saved?.filter { share(guest, of: $0) != nil }
        a.blocks = a.blocks?.filter { share(guest, of: $0.id) != nil }
        let shown = shares.current(guest).map(\.session)
        a.sessions = a.sessions?.filter { shown.contains($0.id) }
        return a
    }

    /// Ends what is no longer shared, also when its time is over.
    func checkGuests() {
        for c in clientsNow {
            guard let g = c.guest else { continue }
            if shares.current(g).isEmpty || c.attachedTo.map({ share(g, of: $0) == nil }) == true { c.sendAway() }
        }
        guestTimer?.cancel()
        guestTimer = nil
        guard let next = shares.all.compactMap(\.until).filter({ $0 > Date() }).min() else { return }
        let w = DispatchWorkItem { [weak self] in self?.checkGuests() }
        guestTimer = w
        // The clock on the wall counts, also over a sleep of the Mac.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + next.timeIntervalSinceNow + 0.1, execute: w)
    }

    /// `cx share`.
    func share(_ r: Cx.Request) throws -> [Cx.Share] {
        if let no = Policy.current.refusal(.sharing) { throw BlockFailure(no) }
        if let on = r.on {
            if on {
                guard let s = r.share, sessions.get(s.session, live: [:]) != nil else { throw BlockFailure("no such session: \(r.share?.session ?? "")") }
                guard !s.who.isEmpty, s.who != "*", !s.who.hasPrefix("tag:") else { throw BlockFailure("name one person, by their login in Tailscale") }
                try shares.add(s)
            } else { try shares.remove(session: r.sessionID, who: r.text) }
            log("shares: \(shares.all.count)")
            checkGuests()
        }
        return shares.all.filter { $0.until.map { $0 > Date() } != false }.map { s in
            var s = s
            s.here = clientsNow.contains { $0.guest.map { Shares.same($0, s.who) } == true && $0.attachedTo.map { share(s.who, of: $0)?.session == s.session } == true }
            return s
        }
    }
}
