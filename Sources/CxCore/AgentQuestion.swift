import Foundation

/// What an agent asks on its screen: the question, what it is about, and the
/// answers with the one its cursor is on.
public struct AgentQuestion: Equatable, Sendable {
    /// The lines over the question: the command to run, or the file to change.
    public var about: [String]
    /// More lines stood over it than `about` has.
    public var isCut = false
    public var title: String
    public var options: [String]
    public var marked: Int
    /// The agent says under it which keys answer. Something typed over several
    /// lines after the same mark looks like a list as well.
    public var isAsked = false

    private static let cursors: Set<Character> = ["❯", "›", ">", "▸", "●"]
    private static let most = 9, aboutLines = 4

    /// The last list on the screen with a cursor in it. Nil when there is none,
    /// so that nothing offers an answer the agent didn't.
    public init?(screen: String) {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(Self.unframed)
        let width = lines.map(\.count).max() ?? 0
        // The prompt of a shell or of the agent has the same mark, and is one line.
        for i in lines.indices.reversed() {
            guard let mark = Self.mark(lines[i]) else { continue }
            // An answer goes on in the next line, or has a few words under it.
            var first = i, last = i, at = i
            while at > 0 {
                at -= 1
                if Self.option(lines[at], at: mark.column) != nil { first = at } else if !Self.isUnder(lines[at], mark.column) { break }
            }
            while last + 1 < lines.count, Self.option(lines[last + 1], at: mark.column) != nil || Self.isUnder(lines[last + 1], mark.column) { last += 1 }
            var found: [String] = [], marked = 0
            for n in first...last {
                if n == i { marked = found.count }
                if let text = n == i ? mark.text : Self.option(lines[n], at: mark.column) { found.append(text) }
                else if Self.goesOn(lines[n - 1], in: lines[n], width: width) { found[found.count - 1] += " " + lines[n].trimmingCharacters(in: .whitespaces) }
            }
            guard found.count > 1, found.count <= Self.most else { continue }
            let above = Self.above(lines[..<first])
            guard let title = above.last else { continue }
            self.title = title
            about = Array(above.dropLast().suffix(Self.aboutLines))
            isCut = above.count - 1 > Self.aboutLines
            options = found.map(Self.unnumbered)
            self.marked = marked
            let hint = lines[(last + 1)...].lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !Self.isRule($0) }?.lowercased() ?? ""
            isAsked = ["to cancel", "to confirm", "to select"].contains(where: hint.contains)
            return
        }
        return nil
    }

    /// The keys that take the cursor to an answer. The agent draws in between,
    /// so each is sent by itself, and Return after them all.
    public func keys(to option: Int) -> [String] {
        Array(repeating: option > marked ? "\u{1b}[B" : "\u{1b}[A", count: abs(option - marked)) + ["\r"]
    }

    /// The same question, wherever its cursor is by now.
    public func isSame(as other: AgentQuestion) -> Bool {
        title == other.title && about == other.about && options == other.options
    }

    /// What stands over the answers, up to the rule that parts it from the talk.
    private static func above(_ lines: ArraySlice<String>) -> [String] {
        var out: [String] = []
        for line in lines.reversed() {
            let text = line.trimmingCharacters(in: .whitespaces)
            if isRule(text) { if out.isEmpty { continue } else { break } }
            if !text.isEmpty { out.append(text) }
            if out.count > 12 { break }
        }
        return out.reversed()
    }

    private static func isRule(_ s: String) -> Bool {
        s.count > 3 && s.allSatisfy { "─━═╌┄-╭╮╰╯┌┐└┘".contains($0) }
    }

    /// Without the box some agents draw around a question.
    private static func unframed(_ line: Substring) -> String {
        var s = String(line)
        while let c = s.last, c.isWhitespace || c == "│" || c == "┃" { s.removeLast() }
        if let c = s.first(where: { !$0.isWhitespace }), c == "│" || c == "┃", let i = s.firstIndex(of: c) {
            s.replaceSubrange(i...i, with: " ")
        }
        return s
    }

    private static func mark(_ line: String) -> (column: Int, text: String)? {
        guard let i = line.firstIndex(where: { !$0.isWhitespace }), cursors.contains(line[i]) else { return nil }
        let rest = line[line.index(after: i)...]
        guard let t = rest.firstIndex(where: { !$0.isWhitespace }), t != rest.startIndex else { return nil }
        return (line.distance(from: line.startIndex, to: t), String(line[t...]))
    }

    /// The text of a line that begins where the marked answer's does.
    private static func option(_ line: String, at column: Int) -> String? {
        guard let i = line.firstIndex(where: { !$0.isWhitespace }), line.distance(from: line.startIndex, to: i) == column else { return nil }
        return String(line[i...])
    }

    /// Further in than the answers are.
    private static func isUnder(_ line: String, _ column: Int) -> Bool {
        line.firstIndex { !$0.isWhitespace }.map { line.distance(from: line.startIndex, to: $0) > column } ?? false
    }

    /// The first word of `next` had no room left in `line`.
    private static func goesOn(_ line: String, in next: String, width: Int) -> Bool {
        line.count + 2 + (next.split(separator: " ").first?.count ?? 0) > width
    }

    private static func unnumbered(_ s: String) -> String {
        s.replacing(/^\d+[.)]\s+/, with: "")
    }
}
