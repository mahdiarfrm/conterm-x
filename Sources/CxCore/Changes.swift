import Foundation

/// The changes of one file as `git diff` writes them, line by line, for whoever
/// draws them.
public struct Changes: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public enum Kind: Sendable { case same, added, removed, gap }
        /// Its place among them.
        public let id: Int
        public var kind: Kind
        /// Its number in the file before, and in the one after.
        public var old: Int?, new: Int?
        /// Without the sign. Of a gap what it is in, as git found out.
        public var text: String
        /// The characters that are others than in the line it was before, or
        /// became, where only a part of it is.
        public var changed: Range<Int>?
        /// Of a gap, how many lines aren't shown.
        public var skipped = 0
    }
    public private(set) var lines: [Line] = []

    public init(_ text: String) {
        var old = 0, new = 0, oldLeft = 0, newLeft = 0, shown = 0
        func add(_ kind: Line.Kind, _ text: Substring, old: Int? = nil, new: Int? = nil, skipped: Int = 0) {
            lines.append(.init(id: lines.count, kind: kind, old: old, new: new, text: String(text), skipped: skipped))
        }
        for l in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // How long a hunk is, its head has said: a line that was removed can
            // look like the head of another file.
            if oldLeft > 0 || newLeft > 0 {
                switch l.first {
                case "+": add(.added, l.dropFirst(), new: new); new += 1; newLeft -= 1
                case "-": add(.removed, l.dropFirst(), old: old); old += 1; oldLeft -= 1
                case "\\": break
                default: add(.same, l.dropFirst(), old: old, new: new); old += 1; new += 1; oldLeft -= 1; newLeft -= 1
                }
                shown = new - 1
            } else if let h = Self.head(l) {
                (old, oldLeft, new, newLeft) = (h.old, h.oldCount, h.new, h.newCount)
                // Of a side with nothing in it, the line before is named.
                if oldLeft == 0 { old += 1 }
                if newLeft == 0 { new += 1 }
                if new - 1 > shown { add(.gap, h.within, skipped: new - 1 - shown) }
            }
        }
        // What is cut off ends in the middle of a hunk, with an empty line.
        if oldLeft > 0 || newLeft > 0, let last = lines.last, last.kind == .same, last.text.isEmpty { lines.removeLast() }
        compare()
    }

    /// `@@ -12,7 +12,9 @@ func total()`
    private static func head(_ l: Substring) -> (old: Int, oldCount: Int, new: Int, newCount: Int, within: Substring)? {
        guard l.hasPrefix("@@ -"), let end = l.dropFirst(4).range(of: " @@") else { return nil }
        let sides = l[l.index(l.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: " ")
        guard sides.count == 2, sides[1].first == "+" else { return nil }
        func side(_ s: Substring) -> (Int, Int)? {
            let p = s.split(separator: ",")
            guard let from = p.first.flatMap({ Int($0) }), let count = p.count > 1 ? Int(p[1]) : 1, from >= 0, count >= 0, from < 1 << 40, count < 1 << 40 else { return nil }
            return (from, count)
        }
        guard let a = side(sides[0]), let b = side(sides[1].dropFirst()) else { return nil }
        return (a.0, a.1, b.0, b.1, l[end.upperBound...].drop { $0 == " " })
    }

    /// Lines that stand for each other: as many added as were removed just before.
    private mutating func compare() {
        var i = 0
        while i < lines.count {
            guard lines[i].kind == .removed else { i += 1; continue }
            let from = i
            while i < lines.count, lines[i].kind == .removed { i += 1 }
            let middle = i
            while i < lines.count, lines[i].kind == .added { i += 1 }
            guard i - middle == middle - from else { continue }
            for k in 0..<(middle - from) {
                guard let (a, b) = Self.difference(lines[from + k].text, lines[middle + k].text) else { continue }
                lines[from + k].changed = a
                lines[middle + k].changed = b
            }
        }
    }

    /// What of two lines isn't the same in both, or nil if that is most of them.
    static func difference(_ a: String, _ b: String) -> (Range<Int>, Range<Int>)? {
        guard a != b, a.utf8.count < 2_000, b.utf8.count < 2_000 else { return nil }
        let a = Array(a), b = Array(b), short = min(a.count, b.count)
        var head = 0, tail = 0
        while head < short, a[head] == b[head] { head += 1 }
        while tail < short - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        // The indentation is no likeness.
        func length(_ s: some Sequence<Character>) -> Int { s.drop { $0.isWhitespace }.reduce(0) { n, _ in n + 1 } }
        guard (length(a[..<head]) + tail) * 3 >= max(length(a), length(b)) else { return nil }
        // Whole words: half of one says nothing.
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        while head > 0, isWord(a[head - 1]), head < a.count && isWord(a[head]) || head < b.count && isWord(b[head]) { head -= 1 }
        while tail > 0, isWord(a[a.count - tail]), a.count - tail > head && isWord(a[a.count - tail - 1]) || b.count - tail > head && isWord(b[b.count - tail - 1]) { tail -= 1 }
        return (head..<(a.count - tail), head..<(b.count - tail))
    }

    // MARK: What is said about them

    /// Where a line is among others: the nearest one that says the same, or
    /// else the one that is there now.
    public static func place(of i: Int, in old: Changes, now: Changes) -> Int? {
        guard old.lines.indices.contains(i), !now.lines.isEmpty else { return nil }
        let l = old.lines[i], isOld = l.kind == .removed, number = (isOld ? l.old : l.new) ?? 0
        func away(_ x: Line) -> Int { abs(((isOld ? x.old : x.new) ?? .max / 2) - number) }
        let can = now.lines.filter { $0.kind != .gap && ($0.kind == .removed) == isOld }
        return (can.filter { $0.text == l.text }.min { away($0) < away($1) } ?? can.min { away($0) < away($1) })?.id
            ?? min(i, now.lines.count - 1)
    }
    /// Notes by the line they are below; those without one are above all, at -1.
    /// One whose line isn't shown is where that would be.
    public func places(of notes: [BlockView.Note]) -> [Int: [BlockView.Note]] {
        Dictionary(grouping: notes) { n in
            guard let line = n.line else { return -1 }
            let isOld = n.was == true
            var last = -1
            for l in lines {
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
    public func isAtItsLine(_ n: BlockView.Note, below i: Int) -> Bool {
        guard lines.indices.contains(i) else { return false }
        return n.was == true ? lines[i].old == n.line : lines[i].new == n.line
    }

    public var added: Int { lines.reduce(0) { $0 + ($1.kind == .added ? 1 : 0) } }
    public var removed: Int { lines.reduce(0) { $0 + ($1.kind == .removed ? 1 : 0) } }
    /// Where each change begins: the first line of those that belong together.
    public var starts: [Int] {
        lines.indices.filter { i in
            [.added, .removed].contains(lines[i].kind) && (i == 0 || ![.added, .removed].contains(lines[i - 1].kind))
        }
    }
}

extension BlockView.Part {
    /// What is called to say something about a line of its changes.
    public func call(saying text: String, about l: Changes.Line) -> BlockView.Call? {
        let isOld = l.kind == .removed
        guard let call, let into, let at, let number = isOld ? l.old : l.new else { return nil }
        var args: [String: JSON] = [into: .text(text), at: .integer(number)]
        if isOld, let was { args[was] = .flag(true) }
        return .init(call.method, call.filled(args))
    }
}
