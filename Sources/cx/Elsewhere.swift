import CxCore
import Foundation

// A session is kept on one machine, and its panes may run on others. The server
// that keeps it knows only their places, and no server talks to another: cx
// reaches each machine itself.

/// The machines of the panes that run on another than their session is kept on.
func elsewhere() throws -> [String: String] {
    (try request(.init(op: .sessions)).sessions ?? []).reduce(into: [:]) { all, s in
        // Of a session that is itself on another machine this is only a note.
        if s.host == nil { all.merge(s.hosts ?? [:]) { a, _ in a } }
    }
}

/// Runs `body` with another machine as the one that is asked.
func on<T>(_ there: String?, _ body: () throws -> T) rethrows -> T {
    let before = host
    host = there
    defer { host = before }
    return try body()
}

/// Where a pane given with `--on` goes, and what it is opened beside. A pane
/// beside one of another machine runs there too, unless `--on` says otherwise.
struct Elsewhere {
    var machine: String
    var beside: String?
    var session: String?
    var axis: Cx.Axis?

    /// Nil when the new pane runs where its session is kept.
    init?(_ a: Arguments, beside: String?, session: String? = nil) throws {
        let named = a.values["--on"]?.last
        if let named { guard CxRemote.isValid(named) else { fail("--on needs a machine", 64) } }
        guard let there = try named ?? beside.flatMap({ try elsewhere()[$0] }), there != host else { return nil }
        machine = there
        self.beside = beside
        self.session = session
        axis = beside == nil ? nil : a.flags.contains("--down") ? .vertical : .horizontal
    }

    /// Gives what was opened over there its place here, or ends it.
    func place(_ pane: String, cwd: String?, type: String? = nil, title: String?) throws -> String? {
        var r = Cx.Request(op: .place)
        r.placement = .init(pane: pane, beside: beside, axis: axis, cwd: cwd, type: type, host: machine)
        r.sessionID = session
        r.text = title
        let reply = Result { try request(r) }
        if case .success(let ok) = reply, ok.ok { return ok.session }
        _ = try? on(machine) { try request(.init(op: .kill, id: pane)) }
        switch reply {
        case .success(let no): fail(no.error == "unreadable request" ? "the server that keeps this session is too old for --on; update it" : no.error ?? "refused")
        case .failure(let e): throw e
        }
    }
}

/// Ends a pane, and its place when that is on another machine.
func kill(_ arg: String) throws {
    let keeper = host, id = try resolve(arg)
    guard host != keeper else { return try done(ask(.init(op: .kill, id: id))) }
    let reply = try request(.init(op: .kill, id: id), timeout: 15)
    // One that has ended already still has its place.
    guard reply.ok || reply.error?.hasPrefix("no such pane") == true else { fail(reply.error ?? "refused") }
    // An app that shows it may have been quicker to take it away.
    _ = try on(keeper) { try request(.init(op: .kill, id: id)) }
    try done(.init(ok: true))
}

/// Ends a session with the panes it has on other machines.
func end(_ arg: String) throws {
    let id = try resolveSession(arg)
    let far = (try ask(.init(op: .sessions)).sessions ?? []).first { $0.id == id }?.hosts ?? [:]
    let reply = try ask(.init(op: .end, id: id))
    var left: [String] = []
    for (pane, machine) in far.sorted(by: { $0.key < $1.key }) {
        do {
            let r = try on(machine) { try request(.init(op: .kill, id: pane), timeout: 15) }
            if !r.ok, r.error?.hasPrefix("no such pane") != true { left.append("\(pane) on \(machine): \(r.error ?? "refused")") }
        } catch { left.append("\(pane) on \(machine): \(error)") }
    }
    guard left.isEmpty else { fail("ended here, but still running:\n" + left.joined(separator: "\n")) }
    try done(reply)
}
