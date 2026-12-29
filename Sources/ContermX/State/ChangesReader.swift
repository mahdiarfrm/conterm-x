import CxCore
import Foundation

/// Reading the changes that a block shows: the line one is at, and what is
/// being said about one. Whoever makes the changes may go on meanwhile, so
/// both follow their line.
@MainActor final class ChangesReader: ObservableObject {
    @Published private(set) var changes = Changes("")
    @Published private(set) var part: BlockView.Part?
    /// Whether the keyboard is in the text, and not in the list beside it.
    @Published private(set) var isInside = false
    /// The line that it is at.
    @Published private(set) var at: Int?
    /// The next text is gone through from its end.
    var comesFromBelow = false
    /// Where to go in the text, and whether some of what is before it is to be
    /// seen too. Another each time.
    @Published private(set) var jump: Jump?
    struct Jump: Equatable { let line: Int, isFar: Bool, id: Int }
    /// What is said about a line, or in place of a note.
    struct Writing: Equatable {
        enum About: Equatable { case line(Int), note(String) }
        var about: About, text = ""
        var isSending = false
    }
    @Published private(set) var writing: Writing?
    /// Of the files that were left in the middle of a sentence.
    private var drafts: [String: Writing] = [:]
    private var row: String?

    var send: (BlockView.Call) async -> Bool = { _ in false }

    var canSay: Bool { part?.call != nil }

    // MARK: What there is

    /// Takes what is shown now. `row`: what it is of.
    func take(_ new: BlockView.Part?, of row: String?) {
        let isOther = row != self.row
        if isOther, let old = self.row { drafts[old] = writing.flatMap { $0.text.isEmpty ? nil : $0 } }
        self.row = row
        guard new != part || isOther else { return }
        let old = changes
        if new?.text != part?.text { changes = Changes(new?.text ?? "") }
        part = new
        if isOther {
            writing = nil
            at = nil
            if let d = row.flatMap({ drafts[$0] }) { writing = d.about.isKnown(in: self) ? d : nil }
            if row == nil { isInside = false }
            if isInside { begin(fromBelow: comesFromBelow) }
            comesFromBelow = false
        } else if changes != old {
            at = at.flatMap { Self.place(of: $0, in: old, now: changes) }
            if case .line(let i) = writing?.about {
                if let now = Self.place(of: i, in: old, now: changes) { writing?.about = .line(now) } else { writing = nil }
            }
        }
        if case .note(let id) = writing?.about, note(id) == nil { writing = nil }
    }

    /// Where a line is among others: the nearest one that says the same, or
    /// else the one that is there now.
    static func place(of i: Int, in old: Changes, now: Changes) -> Int? {
        guard old.lines.indices.contains(i), !now.lines.isEmpty else { return nil }
        let l = old.lines[i], isOld = l.kind == .removed, number = (isOld ? l.old : l.new) ?? 0
        func away(_ x: Changes.Line) -> Int { abs(((isOld ? x.old : x.new) ?? .max / 2) - number) }
        let can = now.lines.filter { $0.kind != .gap && ($0.kind == .removed) == isOld }
        return (can.filter { $0.text == l.text }.min { away($0) < away($1) } ?? can.min { away($0) < away($1) })?.id
            ?? min(i, now.lines.count - 1)
    }

    func note(_ id: String) -> BlockView.Note? { part?.notes?.first { $0.id == id } }

    /// The notes by the line they are below; those without one are above all,
    /// at -1. One whose line isn't shown is where that would be.
    var notes: [Int: [BlockView.Note]] {
        Dictionary(grouping: part?.notes ?? []) { n in
            guard let line = n.line else { return -1 }
            let isOld = n.was == true
            var last = -1
            for l in changes.lines {
                guard let number = isOld ? l.old : l.new else {
                    // What isn't shown here is before the next number.
                    if l.kind == .gap { last = l.id }
                    continue
                }
                if number == line { if !isOld || l.kind == .removed { return l.id } }
                if number > line { return last }
                last = l.id
            }
            return last
        }
    }
    /// Whether a note is below its own line.
    func isAtItsLine(_ n: BlockView.Note, below i: Int) -> Bool {
        guard changes.lines.indices.contains(i) else { return false }
        let l = changes.lines[i]
        return n.was == true ? l.old == n.line : l.new == n.line
    }

    // MARK: Going through them

    /// From the list into the text: to the first change.
    func enter() {
        isInside = true
        if at == nil { begin(fromBelow: false) }
    }
    private func begin(fromBelow: Bool) {
        if let i = (fromBelow ? changes.starts.last : changes.starts.first) ?? changes.lines.first?.id { go(to: i, isFar: true) }
    }
    func leave() {
        isInside = false
        at = nil
        if writing?.text.isEmpty == true { writing = nil }
    }
    private func go(to i: Int, isFar: Bool) {
        at = i
        jump = .init(line: i, isFar: isFar, id: (jump?.id ?? 0) + 1)
    }
    func move(by n: Int) {
        guard let at else { return }
        let can = changes.lines.filter { $0.kind != .gap }.map(\.id)
        guard let i = can.lastIndex(where: { $0 <= at }) ?? can.indices.first else { return }
        go(to: can[min(max(i + n, 0), can.count - 1)], isFar: abs(n) > 1)
    }
    /// To the change after this one, or before. False where there is none.
    @discardableResult func toChange(forward: Bool) -> Bool {
        guard let at else { return false }
        guard let next = forward ? changes.starts.first(where: { $0 > at }) : changes.starts.last(where: { $0 < at }) else { return false }
        go(to: next, isFar: true)
        return true
    }

    // MARK: Saying something

    func begin(at i: Int) {
        guard canSay, changes.lines.indices.contains(i), changes.lines[i].kind != .gap, writing?.isSending != true else { return }
        isInside = true
        at = i
        guard writing?.about != .line(i) else { return }
        // What was typed goes along to the line that is meant.
        if case .line = writing?.about { writing?.about = .line(i) } else { writing = .init(about: .line(i)) }
    }
    func begin(_ a: BlockView.Action, in n: BlockView.Note) {
        guard let into = a.into, writing?.isSending != true else { return }
        writing = .init(about: .note(n.id), text: a.call.args?[into]?.text ?? n.text)
    }
    func type(_ s: String) { if writing?.isSending == false { writing?.text = s } }
    func cancel() { writing = nil }

    func finish() {
        guard let w = writing, !w.isSending else { return }
        let text = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let call = call(for: w.about, text), !text.isEmpty else { return cancel() }
        writing?.isSending = true
        Task {
            // Refused, it stays, or it would have to be typed again.
            if await send(call) { if writing?.about == w.about { writing = nil } } else { writing?.isSending = false }
        }
    }
    private func call(for about: Writing.About, _ text: String) -> BlockView.Call? {
        switch about {
        case .line(let i):
            guard let part, let c = part.call, let into = part.into, let at = part.at, changes.lines.indices.contains(i) else { return nil }
            let l = changes.lines[i], isOld = l.kind == .removed
            guard let number = isOld ? l.old : l.new else { return nil }
            var args: [String: JSON] = [into: .text(text), at: .integer(number)]
            if isOld, let was = part.was { args[was] = .flag(true) }
            return .init(c.method, c.filled(args))
        case .note(let id):
            guard let a = note(id)?.actions?.first(where: { $0.into != nil }), let into = a.into else { return nil }
            return .init(a.call.method, a.call.filled(into, text))
        }
    }
}

private extension ChangesReader.Writing.About {
    @MainActor func isKnown(in r: ChangesReader) -> Bool {
        switch self {
        case .line(let i): r.changes.lines.indices.contains(i)
        case .note(let id): r.note(id) != nil
        }
    }
}
