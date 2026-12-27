import CxCore
import Foundation

/// What became of a session's layout, change by change, in memory and in a file
/// beside its record. With it the server can tell what a window changed from
/// what it had, take a change back, and go back to any earlier point.
///
/// The file has a line for each thing that happened. A line with a whole layout
/// is where reading can start; those after it are carried out on it.
final class History {
    struct Moment: Codable, Equatable {
        var revision: UInt64
        var label: String?
        var layout: Data?

        init(_ revision: UInt64, _ label: String?, _ all: Arrangement) { self.revision = revision; self.label = label; layout = all.data }
    }
    struct Line: Codable {
        var at: Double
        var start: Moment?
        var change: LayoutChange?
        /// Something else that happened then.
        var event: Cx.Moment?
    }
    /// How the session was arranged once.
    struct State {
        var layout: Arrangement
        var label: String?

        mutating func make(_ c: LayoutChange) { if c.kind == .name { label = c.title } else { layout.apply(c) } }
    }

    private let path: String
    private let disk = Disk.shared
    private var start: Moment
    /// Each with the number after that of the one before.
    private(set) var changes: [LayoutChange] = []
    var revision: UInt64 { changes.last?.revision ?? start.revision }
    private var lines = 0
    /// More than anybody will want back, and still read in no time.
    static let most = Int(ProcessInfo.processInfo.environment["CX_HISTORY"] ?? "") ?? 4000

    init(path: String, revision: UInt64, label: String?, _ all: Arrangement) {
        self.path = path
        start = Moment(revision, label, all.plain)
    }

    /// Begins a new one.
    func begin() { write(Line(at: Date().timeIntervalSince1970, start: start)) }

    /// Reads the one there is. Nil if it can't be gone on with.
    init?(path: String) {
        self.path = path
        let all = Self.lines(path)
        guard let i = all.lastIndex(where: { $0.start != nil }), let s = all[i].start else { return nil }
        start = s
        lines = all.count
        // Half a line at the end would spoil the next one.
        if disk.contents(path)?.last != 0x0A { disk.append(path, Data([0x0A])) }
        for l in all[(i + 1)...] { if let c = l.change { guard c.revision == revision + 1 else { return nil }; changes.append(c) } }
    }

    func add(_ c: LayoutChange) {
        changes.append(c)
        write(Line(at: c.at ?? Date().timeIntervalSince1970, change: c))
    }
    func note(_ m: Cx.Moment) { write(Line(at: m.at, event: m)) }

    /// The last `n`, the oldest first.
    func timeline(_ n: Int) -> [Cx.Moment] {
        var number: UInt64 = 0
        return Self.lines(path).compactMap { l -> Cx.Moment? in
            if let s = l.start { number = s.revision; return nil }
            if let c = l.change { number = c.revision; return Cx.Moment(at: l.at, number: number, change: c, pane: c.pane) }
            var m = l.event
            m?.number = number
            return m
        }.suffix(n)
    }

    /// The next to take back, or with `again` the last that was taken back.
    /// Changes made together go together.
    func last(again: Bool) -> (batch: UInt64, before: State, after: State)? {
        var over: Set<UInt64> = [], undoes: [UInt64: UInt64] = [:], order: [UInt64] = []
        for c in changes {
            let b = c.batch ?? c.revision
            guard order.last != b else { continue }
            order.append(b)
            if let u = c.undoes {
                undoes[b] = u
                over.insert(u)
                if let was = undoes[u] { over.remove(was) }
            }
        }
        let open = order.filter { !over.contains($0) }
        // One that was undone can be done again until something new is.
        let found = again ? open.last { b in undoes[b].map { undoes[$0] == nil } ?? true }.flatMap { undoes[$0] == nil ? nil : $0 } : open.last { undoes[$0] == nil }
        guard let b = found, let i = changes.firstIndex(where: { ($0.batch ?? $0.revision) == b }), let end = changes[i...].last(where: { ($0.batch ?? $0.revision) == b }),
              let before = state(at: changes[i].revision - 1), let after = state(at: end.revision) else { return nil }
        return (b, before, after)
    }

    /// Nil if it is longer ago than what is kept.
    func state(at n: UInt64) -> State? {
        guard n >= start.revision, n <= revision, let a = start.layout.map(Arrangement.init) ?? Arrangement() else { return nil }
        var s = State(layout: a, label: start.label)
        for c in changes { guard c.revision <= n else { break }; s.make(c) }
        return s
    }

    /// Forgets the older half.
    private func shorten() {
        let old = Self.lines(path).filter { $0.start == nil }.suffix(Self.most / 2)
        let from = old.lazy.compactMap(\.change?.revision).first.map { $0 - 1 } ?? revision
        guard let s = state(at: from) else { return }
        start = Moment(from, s.label, s.layout)
        changes.removeAll { $0.revision <= from }
        let all = [Line(at: old.first?.at ?? Date().timeIntervalSince1970, start: start)] + old
        lines = all.count
        disk.write(path) { all.reduce(into: Data()) { $0 += Self.data($1) } }
    }

    private func write(_ l: Line) {
        disk.append(path, Self.data(l))
        lines += 1
        if lines > Self.most { shorten() }
    }
    private static func data(_ l: Line) -> Data { ((try? JSONEncoder().encode(l)) ?? Data()) + [0x0A] }
    /// The last may be half of one, when the machine stopped while it was
    /// written.
    private static func lines(_ path: String) -> [Line] {
        (Disk.shared.contents(path) ?? Data()).split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Line.self, from: $0) }
    }
}
