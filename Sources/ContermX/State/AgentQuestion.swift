import Foundation

/// What an agent asks on its screen: the question, what it is about, and the
/// answers with the one its cursor is on.
struct AgentQuestion: Equatable, Sendable {
    /// The lines over the question: the command to run, or the file to change.
    var about: [String]
    /// More lines stood over it than `about` has.
    var isCut = false
    var title: String
    var options: [String]
    var marked: Int

    private static let cursors: Set<Character> = ["❯", "›", ">", "▸", "●"]
    private static let most = 9, aboutLines = 4

    /// The last list on the screen with a cursor in it. Nil when there is none,
    /// so that nothing offers an answer the agent didn't.
    init?(screen: String) {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(Self.unframed)
        // The prompt of a shell or of the agent has the same mark, and is one line.
        for i in lines.indices.reversed() {
            guard let mark = Self.mark(lines[i]) else { continue }
            var first = i, last = i
            while first > 0, Self.option(lines[first - 1], at: mark.column) != nil { first -= 1 }
            while last + 1 < lines.count, Self.option(lines[last + 1], at: mark.column) != nil { last += 1 }
            let found = (first...last).compactMap { $0 == i ? mark.text : Self.option(lines[$0], at: mark.column) }
            guard found.count > 1, found.count <= Self.most else { continue }
            let above = Self.above(lines[..<first])
            guard let title = above.last else { continue }
            self.title = title
            about = Array(above.dropLast().suffix(Self.aboutLines))
            isCut = above.count - 1 > Self.aboutLines
            options = found.map(Self.unnumbered)
            marked = i - first
            return
        }
        return nil
    }

    /// The keys that take the cursor to an answer. The agent draws in between,
    /// so each is sent by itself, and Return after them all.
    func keys(to option: Int) -> [String] {
        Array(repeating: option > marked ? "\u{1b}[B" : "\u{1b}[A", count: abs(option - marked)) + ["\r"]
    }

    /// The same question, wherever its cursor is by now.
    func isSame(as other: AgentQuestion) -> Bool {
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

    private static func unnumbered(_ s: String) -> String {
        s.replacing(/^\d+[.)]\s+/, with: "")
    }
}
