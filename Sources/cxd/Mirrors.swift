import CxCore
import Foundation

/// Sessions that are kept up to date on another machine, so that they can be
/// gone on with there when this one is out of reach; and those that others keep
/// here. Such a copy is only a record. Nothing of it runs until it is opened,
/// and from then on it is a session of its own.
final class Mirrors {
    private unowned let server: Server
    private let disk = Disk.shared
    private static let base = (CxSocket.path as NSString).deletingPathExtension
    init(_ server: Server) { self.server = server }

    // MARK: Sent from here

    private struct Sent: Codable { var id: String, session: String, host: String, name: String, at: Double? = nil, taken: Bool? = nil }
    private var sent: [Sent] = []
    private struct Run { var program: ToolProgram<Cx.MirrorNews>?, failures = 0, problem: String? }
    private var runs: [String: Run] = [:]
    private static let sentPath = base + "-mirrors.json"

    func load() {
        sent = disk.contents(Self.sentPath).flatMap { try? JSONDecoder().decode([Sent].self, from: $0) } ?? []
        for s in sent where s.taken != true { run(s.id) }
    }
    private func save() { disk.write(Self.sentPath, json: sent) }

    func start(_ session: String, to host: String) throws -> Cx.Mirror {
        guard let s = server.sessions.get(session, live: [:]) else { throw BlockFailure("no such session: \(session)") }
        guard s.host == nil else { throw BlockFailure("that session is on \(s.host!)") }
        guard CxRemote.isValid(host) else { throw BlockFailure("“\(host)” is no machine") }
        if let old = sent.first(where: { $0.session == s.id && $0.host == host && $0.taken != true }) { return shown(old) }
        guard sent.count < 100 else { throw BlockFailure("\(sent.count) sessions are sent elsewhere already") }
        // One that was taken over there is another by now.
        sent.removeAll { $0.session == s.id && $0.host == host }
        let new = Sent(id: UUID().uuidString, session: s.id, host: host, name: s.name)
        sent.append(new)
        save()
        run(new.id)
        return shown(new)
    }
    func stop(_ session: String, to host: String?) throws -> [Cx.Mirror] {
        let gone = sent.filter { $0.session == session && (host == nil || $0.host == host) }
        guard !gone.isEmpty else { throw BlockFailure("that session isn't kept anywhere else") }
        for s in gone { drop(s.id) }
        return gone.map(shown)
    }
    private func drop(_ id: String) {
        sent.removeAll { $0.id == id }
        save()
        runs.removeValue(forKey: id)?.program?.end()
    }

    private func run(_ id: String) {
        guard let s = sent.first(where: { $0.id == id }) else { return }
        do {
            let p = try ToolProgram<Cx.MirrorNews>(["mirror", "--run", s.session, s.host, s.id],
                                                   env: Dictionary(uniqueKeysWithValues: ["CX_SSH", "SSH_AUTH_SOCK", "CX_MIRROR_EVERY"].map { ($0, ProcessInfo.processInfo.environment[$0]) }))
            p.onSay = { [weak self] in self?.heard($0, of: id) }
            p.onEnd = { [weak self] in self?.ended(id) }
            runs[id, default: Run()].program = p
        } catch {
            runs[id, default: Run()].problem = "\(error)"
            ended(id)
        }
    }
    private func heard(_ n: Cx.MirrorNews, of id: String) {
        guard let i = sent.firstIndex(where: { $0.id == id }) else { return }
        if n.over == true { return drop(id) }
        runs[id, default: Run()].problem = n.problem
        if n.taken == true { sent[i].taken = true; save() }
        if let at = n.at {
            runs[id]?.failures = 0
            sent[i].at = at
            save()
        }
        if let name = server.sessions.get(sent[i].session, live: [:])?.name { sent[i].name = name }
    }
    private func ended(_ id: String) {
        guard let s = sent.first(where: { $0.id == id }), s.taken != true else { runs[id] = nil; return }
        runs[id]?.program = nil
        let n = runs[id]?.failures ?? 0
        runs[id]?.failures = n + 1
        // A laptop's other machine may be away for days.
        DispatchQueue.main.asyncAfter(deadline: .now() + min(300, 5 * pow(2, Double(min(n, 6))))) { [weak self] in
            if let self, runs[id] != nil, runs[id]?.program == nil { run(id) }
        }
    }
    /// Before the server goes.
    func leave() { for r in runs.values { r.program?.endNow() } }

    private func shown(_ s: Sent) -> Cx.Mirror {
        var m = Cx.Mirror(id: s.id, name: s.name)
        m.to = s.host; m.session = s.session; m.at = s.at; m.taken = s.taken
        m.problem = runs[s.id]?.problem
        return m
    }

    // MARK: Kept here

    /// Of one that is opened only `taken` stays, so that no more is sent to it.
    private struct Kept: Codable { var from: String, at: Double, parcel: Parcel? = nil, taken: String? = nil }
    private static let dir = base + "-mirrored"
    private func head(_ id: String) -> String { Self.dir + "/" + id + ".json" }
    private func file(_ id: String, _ pane: String) -> String { Self.dir + "/" + id + "." + pane + ".json" }
    private func kept(_ id: String) throws -> Kept? {
        guard UUID(uuidString: id)?.uuidString == id else { throw BlockFailure("not an ID: \(id)") }
        return disk.contents(head(id)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
    }
    static let isTaken = "it was opened there"

    /// What is here of it. Nil in the place of what is missing.
    func known(_ id: String) throws -> [String: String] {
        guard let k = try kept(id) else { return [:] }
        guard let p = k.parcel else { throw BlockFailure(Self.isTaken) }
        let files = disk.names(in: Self.dir)
        return (p.known ?? [:]).filter { $0.key.isEmpty || files.contains(id + "." + $0.key + ".json") }
    }
    func keep(_ id: String, _ d: Data, from: String) throws -> [String: String] {
        if let k = try kept(id), k.parcel == nil { throw BlockFailure(Self.isTaken) }
        let old = try known(id)
        guard var p = try? JSONDecoder().decode(Parcel.self, from: d) else { throw BlockFailure("it can't be read; update Conterm X on both machines") }
        // It has to be fit to be opened later, and its IDs become file names.
        _ = try p.unpacked(home: "/")
        let known = (p.known ?? [:]).filter { k, mark in k.isEmpty || old[k] == mark || p.panes.contains { $0.id == k } }
        for s in p.panes { disk.write(file(id, s.id), json: s) }
        for k in old.keys where !k.isEmpty && known[k] == nil { disk.remove(file(id, k)) }
        p.panes = []
        p.known = known
        disk.write(head(id), json: Kept(from: String(from.prefix(200)), at: Date().timeIntervalSince1970, parcel: p))
        return known
    }
    /// Makes it a session of this machine.
    func open(_ id: String) throws -> String {
        guard let k = try kept(id) else { throw BlockFailure("no such copy: \(id)") }
        if let t = k.taken { return t }
        guard var p = k.parcel else { throw BlockFailure("no such copy: \(id)") }
        p.panes = (p.known ?? [:]).keys.filter { !$0.isEmpty }.compactMap { disk.contents(file(id, $0)).flatMap { try? JSONDecoder().decode(SavedPane.self, from: $0) } }
        let new = try server.take(p, foreign: true)
        clear(id)
        disk.write(head(id), json: Kept(from: k.from, at: k.at, taken: new))
        return new
    }
    func remove(_ id: String) throws {
        guard try kept(id) != nil else { throw BlockFailure("no such copy: \(id)") }
        clear(id)
    }
    private func clear(_ id: String) { for n in disk.names(in: Self.dir) where n.hasPrefix(id + ".") { disk.remove(Self.dir + "/" + n) } }

    var all: [Cx.Mirror] {
        sent.map(shown) + disk.names(in: Self.dir).sorted().filter { $0.count == 41 }.compactMap { n in
            let id = String(n.dropLast(5))
            guard let k = try? kept(id), let p = k.parcel else { return nil }
            var m = Cx.Mirror(id: id, name: p.session.name)
            m.from = k.from; m.at = k.at
            return m
        }
    }
}
