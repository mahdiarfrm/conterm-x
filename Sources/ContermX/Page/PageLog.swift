import CxCore
import Foundation

/// What a page wrote to its console since it was loaded, and what went wrong.
struct PageLog: Equatable {
    enum Kind: String { case debug, log, info, warn, error, failed }
    struct Line: Equatable, Identifiable {
        let id: Int, kind: Kind, text: String
        /// How often it was said, one time after the other.
        var times = 1
        var isWrong: Bool { kind == .error || kind == .failed }
        var words: String { (kind == .log ? "" : "\(kind.rawValue): ") + text + (times > 1 ? " (\(times) times)" : "") }
    }
    private(set) var all: [Line] = []
    /// How many there have been, over all pages.
    private(set) var count = 0
    /// How many things went wrong.
    var problems: Int { all.lazy.filter(\.isWrong).count }
    /// A page can write without an end.
    private static let most = 300

    mutating func add(_ kind: Kind, _ text: String) {
        let text = text.withoutControls
        if let l = all.last, l.kind == kind, l.text == text { all[all.count - 1].times += 1; return }
        count += 1
        all.append(.init(id: count, kind: kind, text: text))
        // What went wrong is worth more than the rest.
        if all.count > Self.most { all.remove(at: all.firstIndex { !$0.isWrong } ?? 0) }
    }
    mutating func begin() { all = [] }

    func lines(onlyErrors: Bool, after n: Int = 0) -> [String] {
        all.filter { $0.id > n && (!onlyErrors || $0.isWrong) }.map(\.words)
    }

    /// The lines that came and went, or nil when it is quicker to read it all.
    static func changes(from old: [String], to new: [String]) -> [String]? {
        guard !old.isEmpty else { return nil }
        let start = zip(old, new).prefix { $0 == $1 }.count
        let end = zip(old.dropFirst(start).reversed(), new.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        let was = Array(old[start..<old.count - end]), now = Array(new[start..<new.count - end])
        // Comparing takes the square of it, and a page can have any number of lines.
        guard max(was.count, now.count) <= 2000 else { return nil }
        let d = now.difference(from: was)
        guard d.count <= max(12, new.count / 2) else { return nil }
        // In the order of the page: what went is told where it was.
        var out: [(at: Int, isNew: Bool, line: String)] = []
        for c in d {
            switch c {
            case .remove(let i, let l, _): out.append((i, false, "- " + l))
            case .insert(let i, let l, _): out.append((i, true, "+ " + l))
            }
        }
        return out.sorted { ($0.at, $0.isNew ? 1 : 0) < ($1.at, $1.isNew ? 1 : 0) }.map(\.line)
    }
}
