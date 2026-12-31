import CxCore
import Foundation
import UniformTypeIdentifiers
import WebKit

/// Documents of the block's machine, for a page to show. Each is as cut off as a
/// file is in any browser: it can show pictures and styles that lie beside it,
/// but its scripts can read no other file.
@MainActor final class PageDocument: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "conterm-doc"
    private let host: String?
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    init(host: String?) { self.host = host }

    nonisolated static func url(_ path: String) -> URL? {
        var c = URLComponents()
        c.scheme = scheme; c.host = "file"; c.path = path
        return c.url
    }
    nonisolated static func path(_ u: URL) -> String? { u.scheme == scheme ? u.path(percentEncoded: false) : nil }

    func webView(_ v: WKWebView, start task: any WKURLSchemeTask) {
        guard let u = task.request.url, let path = Self.path(u),
              // A page of the web has no business with the files here.
              task.request.mainDocumentURL?.scheme == Self.scheme else { return task.didFailWithError(URLError(.noPermissionsToReadFile)) }
        let id = ObjectIdentifier(task), host = host
        running[id] = Task { [weak self] in
            let r: Result<(Data, String, String), any Error>
            do {
                var part = BlockView.Part(.image)
                part.file = path
                r = .success(Self.dressed(try await FarFiles.picture(part, on: host), path: path))
            } catch { r = .failure(error) }
            // It must not be told anything once it was stopped.
            guard let self, !Task.isCancelled, running.removeValue(forKey: id) != nil else { return }
            switch r {
            case .success(let (data, type, rules)):
                let head = ["Content-Type": type, "Content-Length": "\(data.count)", "Content-Security-Policy": rules, "Cache-Control": "no-store",
                            // A file that is no script or style isn't taken for one.
                            "X-Content-Type-Options": "nosniff"]
                task.didReceive(HTTPURLResponse(url: u, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: head)!)
                task.didReceive(data)
                task.didFinish()
            case .failure(let e): task.didFailWithError(e)
            }
        }
    }
    func webView(_ v: WKWebView, stop task: any WKURLSchemeTask) { running.removeValue(forKey: ObjectIdentifier(task))?.cancel() }

    /// What a page gets of a file: the data, what it is, and what it may do.
    nonisolated static func dressed(_ data: Data, path: String) -> (Data, String, String) {
        let ext = (path as NSString).pathExtension.lowercased(), isText = String(data: data, encoding: .utf8) != nil
        // It has an origin that nothing else has, so it can read nothing else.
        // In a frame it can have a server of this machine, but no page of the web,
        // which would be asking for files in the document's name.
        let frames = "; frame-src \(scheme): data: blob: http://localhost:* https://localhost:* http://127.0.0.1:*"
        let open = "sandbox allow-scripts allow-forms allow-modals allow-popups allow-downloads" + frames, closed = "sandbox allow-popups" + frames
        switch ext {
        case "md", "markdown":
            let title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return (Data(MarkdownPage.html(String(decoding: data, as: UTF8.self), title: title).utf8), "text/html; charset=utf-8", closed)
        case "html", "htm", "xhtml": return (data, isText ? "text/html; charset=utf-8" : "text/html", open)
        case "css": return (data, "text/css", closed)
        case "js", "mjs": return (data, "text/javascript", closed)
        default:
            let type = UTType(filenameExtension: ext)
            if isText, type.map({ $0.conforms(to: .text) || $0.conforms(to: .json) || $0.conforms(to: .xml) || $0.conforms(to: .propertyList) }) ?? true, type?.conforms(to: .svg) != true {
                return (data, "text/plain; charset=utf-8", closed)
            }
            return (data, type?.preferredMIMEType ?? "application/octet-stream", closed)
        }
    }
}

/// Markdown as a page to read.
enum MarkdownPage {
    static func html(_ text: String, title: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><title>\(escaped(title))</title><style>\(style)</style></head><body>\(body(text))</body></html>
        """
    }

    static func body(_ text: String) -> String {
        var text = text.replacing("\r\n", with: "\n"), out = ""
        // What tools write above it is not a part of the text.
        if text.hasPrefix("---\n"), let end = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            out += "<pre class=\"head\">" + escaped(String(text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound])) + "</pre>"
            text = String(text[end.upperBound...])
        }
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let all = try? AttributedString(markdown: text, options: options) else { return "<pre>" + escaped(text) + "</pre>" }
        var open: [PresentationIntent.IntentType] = [], seen: Set<String> = []
        /// The first words of a list's item, which may say that it is done.
        var begins = false
        func close(to n: Int) { while open.count > n { out += end(open.removeLast(), in: open) } }
        for run in all.runs {
            let path = Array((run.presentationIntent?.components ?? []).reversed())
            let common = zip(open, path).prefix { $0.identity == $1.identity }.count
            close(to: common)
            var words = String(all[run.range].characters)
            for c in path.dropFirst(common) {
                if case .paragraph = c.kind, isTight(open), !begins { out += "<br><br>" }
                if case .header = c.kind {
                    let name = heading(all, c.identity), id = unique(slug(name), &seen)
                    out += begin(c, in: open, id: id)
                } else { out += begin(c, in: open, id: nil) }
                if case .listItem = c.kind { begins = true }
                open.append(c)
            }
            if case .codeBlock = path.last?.kind { out += escaped(words); continue }
            if case .thematicBreak = path.last?.kind { continue }
            let inline = run.inlinePresentationIntent ?? []
            if inline.contains(.blockHTML) || inline.contains(.inlineHTML) { out += words; continue }
            if inline.contains(.lineBreak) { out += "<br>"; continue }
            if begins {
                begins = false
                if words.hasPrefix("[ ] ") { out += "<span class=\"box\">☐</span> "; words.removeFirst(4) }
                else if words.lowercased().hasPrefix("[x] ") { out += "<span class=\"box\">☑</span> "; words.removeFirst(4) }
            }
            if let image = run.imageURL {
                out += "<img src=\"\(escaped(image.relativeString))\" alt=\"\(escaped(words))\">"
                continue
            }
            var before = "", after = ""
            func wrap(_ tag: String, _ more: String = "") { before += "<\(tag)\(more)>"; after = "</\(tag)>" + after }
            if let link = run.link { wrap("a", " href=\"\(escaped(link.relativeString))\"") }
            if inline.contains(.stronglyEmphasized) { wrap("strong") }
            if inline.contains(.emphasized) { wrap("em") }
            if inline.contains(.strikethrough) { wrap("s") }
            if inline.contains(.code) { wrap("code") }
            out += before + escaped(words) + after
        }
        close(to: 0)
        return out
    }

    private static func begin(_ c: PresentationIntent.IntentType, in open: [PresentationIntent.IntentType], id: String?) -> String {
        switch c.kind {
        case .paragraph: isTight(open) ? "" : "<p>"
        case .header(let n): "<h\(n) id=\"\(escaped(id ?? ""))\">"
        case .orderedList: "<ol>"
        case .unorderedList: "<ul>"
        case .listItem(let n): isOrdered(open) ? "<li value=\"\(n)\">" : "<li>"
        case .codeBlock: "<pre><code>"
        case .blockQuote: "<blockquote>"
        case .thematicBreak: "<hr>"
        case .table: "<div class=\"wide\"><table>"
        case .tableHeaderRow, .tableRow: "<tr>"
        case .tableCell(let n): "<\(cell(open))\(aligned(n, open))>"
        @unknown default: ""
        }
    }
    private static func end(_ c: PresentationIntent.IntentType, in open: [PresentationIntent.IntentType]) -> String {
        switch c.kind {
        case .paragraph: isTight(open) ? "" : "</p>"
        case .header(let n): "</h\(n)>"
        case .orderedList: "</ol>"
        case .unorderedList: "</ul>"
        case .listItem: "</li>"
        case .codeBlock: "</code></pre>"
        case .blockQuote: "</blockquote>"
        case .thematicBreak: ""
        case .table: "</table></div>"
        case .tableHeaderRow, .tableRow: "</tr>"
        case .tableCell: "</\(cell(open))>"
        @unknown default: ""
        }
    }
    /// The words of an item stand by themselves, without the room of a paragraph.
    private static func isTight(_ open: [PresentationIntent.IntentType]) -> Bool { if case .listItem = open.last?.kind { true } else { false } }
    private static func isOrdered(_ open: [PresentationIntent.IntentType]) -> Bool { if case .orderedList = open.last?.kind { true } else { false } }
    private static func cell(_ open: [PresentationIntent.IntentType]) -> String { if case .tableHeaderRow = open.last?.kind { "th" } else { "td" } }
    private static func aligned(_ n: Int, _ open: [PresentationIntent.IntentType]) -> String {
        for c in open { if case .table(let columns) = c.kind, columns.indices.contains(n) {
            switch columns[n].alignment {
            case .center: return " align=\"center\""
            case .right: return " align=\"right\""
            default: return ""
            }
        } }
        return ""
    }
    private static func heading(_ all: AttributedString, _ identity: Int) -> String {
        all.runs.filter { $0.presentationIntent?.components.contains { $0.identity == identity } == true }.map { String(all[$0.range].characters) }.joined()
    }
    /// As links within a document name its headings.
    static func slug(_ s: String) -> String {
        String(s.lowercased().compactMap { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : $0 == " " ? "-" : nil })
    }
    private static func unique(_ s: String, _ seen: inout Set<String>) -> String {
        var name = s, n = 0
        while !seen.insert(name).inserted { n += 1; name = "\(s)-\(n)" }
        return name
    }
    static func escaped(_ s: String) -> String {
        s.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }

    private static let style = """
    :root { color-scheme: light dark; font: 15px/1.6 -apple-system, sans-serif; --line: color-mix(in srgb, currentColor 14%, transparent); --soft: color-mix(in srgb, currentColor 6%, transparent) }
    body { max-width: 46rem; margin: 0 auto; padding: 2rem 1.5rem 4rem; overflow-wrap: break-word }
    h1, h2, h3, h4 { line-height: 1.25; margin: 2em 0 .6em; font-weight: 600 } h1 { font-size: 1.9rem; margin-top: 0 } h2 { font-size: 1.35rem } h3 { font-size: 1.1rem }
    a { color: inherit; text-decoration: underline; text-decoration-color: color-mix(in srgb, currentColor 40%, transparent); text-underline-offset: 2px }
    code, pre { font: .87em/1.5 ui-monospace, monospace } code { background: var(--soft); padding: .15em .35em; border-radius: 5px }
    pre { background: var(--soft); padding: .9rem 1.1rem; border-radius: 10px; overflow-x: auto } pre code { background: none; padding: 0 } pre.head { opacity: .6 }
    blockquote { margin: 1em 0; padding-left: 1em; border-left: 3px solid var(--line); opacity: .8 } hr { border: 0; border-top: 1px solid var(--line); margin: 2.5em 0 }
    img { max-width: 100%; border-radius: 8px } li { margin: .3em 0 } li:has(> .box) { list-style: none; margin-left: -1.4em } .wide { overflow-x: auto }
    table { border-collapse: collapse } th, td { padding: .45em .9em .45em 0; border-bottom: 1px solid var(--line); text-align: left; vertical-align: top } th { font-weight: 600 }
    [align=right] { text-align: right } [align=center] { text-align: center }
    """
}
