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
            at = at.flatMap { place(of: $0, in: old) }
            if case .line(let i) = writing?.about {
                if let now = place(of: i, in: old) { writing?.about = .line(now) } else { writing = nil }
            }
        }
        if case .note(let id) = writing?.about, note(id) == nil { writing = nil }
    }

    private func place(of i: Int, in old: Changes) -> Int? { old.lines.indices.contains(i) ? changes.place(of: old.lines[i]) : nil }

    func note(_ id: String) -> BlockView.Note? { part?.notes?.first { $0.id == id } }

    /// The notes by the line they are below, at -1 those that have none.
    var notes: [Int: [BlockView.Note]] { changes.places(of: part?.notes ?? []) }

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
            return changes.lines.indices.contains(i) ? part?.call(saying: text, about: changes.lines[i]) : nil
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
