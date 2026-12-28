import CxCore
import Foundation

/// The files on their way to or from this machine: the one list that the app,
/// `cx transfers` and other machines go by. The copying is done by a `cx`, which
/// tells how it goes and is told what the user wants; one that is gone before it
/// was through leaves its transfer paused here, to be gone on with.
final class Transfers {
    private struct Entry {
        var transfer: Cx.Transfer
        var by: Cx.TransferTeller
        weak var client: Client?
        /// Ours, for one whose own `cx` is gone.
        var keeper: ToolProgram<Int>?
        /// What the user asked for while there was nobody to do it.
        var owed: Cx.TransferOrder?
        /// The last one of ours ended at once, and so would the next.
        var isHopeless = false
    }
    private var all: [String: Entry] = [:]
    private var followers: [ObjectIdentifier: Client] = [:]
    private let disk = Disk.shared
    private static let path = (CxSocket.path as NSString).deletingPathExtension + "-transfers.json"
    static let wasLost = "The connection was lost"
    /// How long the `cx` that was cut off may take to come back by itself.
    private let grace = Double(ProcessInfo.processInfo.environment["CX_TRANSFER_GRACE"] ?? "") ?? 3
    private static let mostOver = 30

    var list: [Cx.Transfer] { all.values.map { shown($0) }.sorted { $0.began < $1.began } }
    private func shown(_ e: Entry) -> Cx.Transfer {
        var t = e.transfer
        t.canRestart = t.job != nil && (t.state == .failed || t.state == .stopped) ? true : nil
        t.job = nil
        return t
    }

    // MARK: Between servers

    /// Only those that this machine can go on with by itself.
    func load() {
        let kept = disk.contents(Self.path).flatMap { try? JSONDecoder().decode([Cx.Transfer].self, from: $0) } ?? []
        for var t in kept where t.job != nil && t.isActive {
            // One that the user paused stays as it was.
            if t.state == .running { t.state = .paused; t.reason = Self.wasLost }
            all[t.id] = Entry(transfer: t, by: .init(end: .home, teller: ""))
            keepSoon(t.id)
        }
    }
    private func save() {
        disk.write(Self.path, json: all.values.filter { $0.by.end == .home && $0.transfer.job != nil && $0.transfer.isActive }.map(\.transfer))
    }
    func leave() {
        for (id, e) in all {
            e.keeper?.endNow()
            all[id]?.keeper = nil
        }
    }

    // MARK: From who copies

    /// Whether it was new to us from this client.
    func tell(_ told: Cx.Transfer, by: Cx.TransferTeller, from c: Client) throws -> Bool {
        guard told.id.utf8.count <= 64, told.name.utf8.count <= 4096 else { throw BlockFailure("that is no transfer") }
        var t = told.counted
        // A machine can only say what became of its own copy.
        if by.end != .home { t.job = nil }
        let old = all[t.id]
        // One that goes on with it takes the place of the one that was cut
        // off, which may not have been missed here yet.
        if let old, let other = old.client, other !== c, old.by.end != by.end || by.end == .home && old.by != by { throw BlockFailure("it is told of already") }
        let isNew = old?.client !== c
        // Another connection has taken over since. What still trickles in by the
        // one that was cut off is from before that.
        if isNew, !c.toldTransfers.insert(t.id).inserted { return false }
        var e = old ?? Entry(transfer: t, by: by)
        e.by = by
        e.client = c
        t.job = t.job ?? old?.transfer.job
        if let owed = e.owed, isNew {
            // Said before what it tells, which is from before it knew.
            order(owed, to: c)
            // Nor is it shown as going on until it says that it has stopped.
            if owed == .stop { t.state = .stopped }
            e.owed = nil
        }
        let changed = old == nil || old?.transfer.state != t.state
        e.transfer = t
        all[t.id] = e
        if changed { save(); trim() }
        announce(t.id)
        return isNew
    }
    func drop(_ c: Client) {
        followers[ObjectIdentifier(c)] = nil
        for (id, e) in all where e.client === c {
            all[id]?.client = nil
            guard e.transfer.isActive else { continue }
            if e.transfer.state == .running {
                set(id, .paused, Self.wasLost)
            }
            if e.by.end == .home { keepSoon(id) }
        }
    }
    func job(_ id: String) -> Cx.Transfer? { all[id]?.transfer }

    private func set(_ id: String, _ s: Cx.Transfer.State, _ why: String? = nil) {
        guard var t = all[id]?.transfer else { return }
        t.state = s
        t.reason = why
        t.speed = nil
        t.changed = Date().timeIntervalSince1970
        all[id]?.transfer = t
        save()
        announce(id)
        trim()
    }

    // MARK: Going on with it

    private func keepSoon(_ id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + grace) { [weak self] in
            guard let self, let e = all[id], e.transfer.isActive, !e.isHopeless else { return }
            keep(id)
        }
    }
    /// A `cx` that waits, paused, for what the user wants. It also tells the
    /// machine at the other end once that is within reach, so that they can go
    /// on from there as well.
    private func keep(_ id: String) {
        guard let e = all[id], e.client == nil, e.keeper == nil, e.transfer.job != nil else { return }
        do {
            let env = ProcessInfo.processInfo.environment
            let p = try ToolProgram<Int>(["cp", "--continue", id], env: Dictionary(uniqueKeysWithValues:
                ["CX_SSH", "SSH_AUTH_SOCK", "CX_TAILSCALE", "CX_TAILNET_PORT", "CX_TAILNET_SELF"].map { ($0, env[$0]) }))
            p.onEnd = { [weak self, weak p] in
                self?.all[id]?.keeper = nil
                self?.all[id]?.isHopeless = (p?.started.timeIntervalSinceNow ?? 0) > -5
            }
            all[id]?.keeper = p
        } catch { log("cannot go on with a transfer: \(error)") }
    }

    // MARK: What the user wants

    func order(_ o: Cx.TransferOrder, _ id: String?) throws {
        guard let id else {
            guard o == .remove else { throw BlockFailure("which transfer?") }
            for (id, e) in all where !e.transfer.isActive { forget(id) }
            return
        }
        guard let e = all[id] else { throw BlockFailure("no such transfer: \(id)") }
        switch o {
        case .remove:
            guard !e.transfer.isActive else { throw BlockFailure("it isn't over; stop it first") }
            forget(id)
        case .resume where !e.transfer.isActive:
            guard e.transfer.job != nil, e.transfer.state != .done else { throw BlockFailure("it can't be started again from here") }
            // Its `cx` may be on its way out still.
            all[id]?.client = nil
            all[id]?.transfer.moved = 0
            all[id]?.owed = .resume
            set(id, .paused)
            if e.keeper == nil { keep(id) } else { keepSoon(id) }
        case _ where !e.transfer.isActive: throw BlockFailure("it is over")
        default:
            if let c = e.client { return order(o, to: c) }
            all[id]?.owed = o
            if o == .stop {
                tidy(e.transfer)
                set(id, .stopped)
            } else if e.by.end != .home {
                set(id, .paused, o == .resume ? "Goes on once \(e.transfer.from ?? e.transfer.to ?? "the other machine") is back" : Self.wasLost)
            }
            if e.by.end == .home { keep(id) }
        }
    }
    private func order(_ o: Cx.TransferOrder, to c: Client) {
        if let d = try? JSONEncoder().encode(o) { c.sendEvent(d) }
    }
    /// Another machine may name the file, so it has to be one of ours by name.
    private func tidy(_ t: Cx.Transfer) {
        guard let p = t.part, p.hasPrefix("/"), (p as NSString).lastPathComponent == Cx.Transfer.partName(t.id) else { return }
        // Out of the way first: started again, it uses the same name.
        let gone = p + "-" + UUID().uuidString.prefix(8)
        guard rename(p, gone) == 0 else { return }
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(atPath: gone) }
    }

    private func forget(_ id: String) {
        all[id] = nil
        tell(.init(removed: id))
    }
    private func trim() {
        let over = all.values.filter { !$0.transfer.isActive && $0.owed == nil }.sorted { $0.transfer.changed < $1.transfer.changed }
        for e in over.dropLast(Self.mostOver) { forget(e.transfer.id) }
    }

    // MARK: To who follows

    func follow(_ c: Client) { followers[ObjectIdentifier(c)] = c }
    private func announce(_ id: String) { if let e = all[id] { tell(.init(transfer: shown(e))) } }
    private func tell(_ n: Cx.TransferNews) {
        guard !followers.isEmpty, let d = try? JSONEncoder().encode(n) else { return }
        for c in followers.values { c.sendEvent(d) }
    }
}
