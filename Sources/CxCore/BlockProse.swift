import Foundation

/// The prose of a view, taken apart as far as every screen draws it alike:
/// headings, lists, code and paragraphs. The marks within a line are left in.
public enum BlockProse: Equatable, Sendable {
    case heading(Int, String), item(String, mark: String, depth: Int), code(String), paragraph(String)

    public static func read(_ s: String) -> [BlockProse] {
        var out: [BlockProse] = [], lines: [String] = [], code: [String]?
        func end() {
            if !lines.isEmpty { out.append(.paragraph(lines.joined(separator: " "))) }
            lines = []
        }
        for l in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { end(); code = [] }
                continue
            }
            guard code == nil else { code?.append(l); continue }
            let depth = l.prefix { $0 == " " }.count / 2, level = t.prefix { $0 == "#" }.count
            if t.isEmpty { end() }
            else if (1...6).contains(level), t.dropFirst(level).first == " " {
                end()
                out.append(.heading(level, t.dropFirst(level).trimmingCharacters(in: .whitespaces)))
            } else if let m = t.first, "-*+".contains(m), t.dropFirst().first == " " {
                end()
                out.append(.item(String(t.dropFirst(2)), mark: "•", depth: depth))
            } else if case let n = t.prefix(while: { $0.isASCII && $0.isNumber }), !n.isEmpty, n.count < 4, t.dropFirst(n.count).hasPrefix(". ") {
                end()
                out.append(.item(String(t.dropFirst(n.count + 2)), mark: "\(n).", depth: depth))
            } else { lines.append(t) }
        }
        if let code { out.append(.code(code.joined(separator: "\n"))) }
        end()
        return out
    }

    #if canImport(Darwin)
    // Foundation reads Markdown only there, and only the apps need it.
    /// The marks within a line, as a `Text` shows them. A link leads to a page
    /// or a letter and never to a file, which touching it could start.
    public static func inline(_ s: String, links: Bool = true) -> AttributedString {
        guard var a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(s) }
        for r in a.runs {
            guard let u = r.link, !links || !["http", "https", "mailto"].contains(u.scheme?.lowercased()) else { continue }
            a[r.range].link = nil
        }
        return a
    }
    #endif
}
