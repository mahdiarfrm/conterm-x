import Foundation

/// How a block looks now, in words any screen can draw: what is there and what
/// can be done with it, never how. A block that has the method `view` gives
/// one, and is asked again whenever its state changes. The apps draw it with
/// their own controls, `cx attach` as text.
public struct BlockView: Codable, Equatable, Sendable {
    /// What touching something calls.
    public struct Call: Codable, Equatable, Sendable {
        public var method: String, args: JSON?
        public init(_ method: String, _ args: JSON? = nil) { self.method = method; self.args = args }
    }
    public struct Action: Codable, Equatable, Sendable {
        public var title: String, icon: String?, call: Call
        /// Of one that is turned on and off.
        public var on: Bool?
        /// Asked before it is done.
        public var confirm: String?
    }
    public struct Row: Codable, Equatable, Sendable, Identifiable {
        /// The same as long as it stands for the same thing.
        public var id: String
        public var title: String, detail: String?, icon: String?
        public var call: Call?
        /// A file on the block's machine, by its full path. Without a `call`,
        /// touching the row opens it.
        public var file: String?
        /// The ID of a pane on the block's machine. Touching the row goes there,
        /// on the screen that was touched.
        public var pane: String?
        public var actions: [Action]?
        /// Whether touching it does anything.
        public var isUsed: Bool { call != nil || file != nil || pane != nil }
    }
    /// One of several things that a view shows, one below the other.
    public struct Part: Codable, Equatable, Sendable {
        /// One of `Kind`, or of a newer version, which is left out.
        public var kind: String
        public var title: String?, detail: String?
        /// `text`, `prose`: what to read, prose with the marks of Markdown.
        public var text: String?
        /// `image`: a file on the block's machine, by its full path, or the
        /// image itself as base64. `version` is another when the file is, or
        /// when a `page` is to be loaded again.
        public var file: String?, data: String?, version: String?
        /// `image`, `page`: what is to be seen, for who doesn't see it.
        public var about: String?
        /// `page`: an address, which may be of a server on the block's machine,
        /// or the page itself, which can call the block's methods.
        public var url: String?, html: String?
        /// `image`, `page`: how high it is at most, in points. A page that is
        /// all there is takes what there is.
        public var height: Double?
        public var rows: [Row]?
        /// `meter`: from 0 to 1.
        public var value: Double?
        /// `field`: what is in it at first, and the argument of `call` that is
        /// given what was typed.
        public var typed: String?, into: String?, call: Call?
    }
    public enum Kind: String, CaseIterable, Sendable { case text, prose, image, page, rows, meter, field }

    public var title: String, detail: String?, icon: String?
    /// To where it was opened from.
    public var back: Call?
    public var actions: [Action]?
    public var rows: [Row]?
    /// Instead of rows, something to read.
    public var text: String?
    /// Instead of rows or text, several things.
    public var parts: [Part]?
    /// Why there is nothing to see.
    public var note: String?
    /// False if links in its prose lead nowhere: an address can carry something
    /// away. Set by who runs the block, never by the block.
    public var links: Bool?

    /// What the method `view` gives, as every contract says it.
    public static let method = BlockContract.Method("view", "How it looks now, for whoever draws it", .look, gives: [
        .init("title", .text, "What it shows", required: true),
        .init("detail", .text, "More about it, in a few words"),
        .init("icon", .text, "What it is, by one of the names in PLUGINS.md"),
        .init("back", .object, "The call that goes back: method, args"),
        .init("actions", .list, "What can be done: title, icon, call, on, confirm"),
        .init("rows", .list, "A list to choose from: id, title, detail, icon, one of call, file and pane, actions"),
        .init("text", .text, "Instead of rows, text to read"),
        .init("parts", .list, "Instead of both, several things: kind, which is text, prose, image, page, rows, meter or field, and what that takes"),
        .init("note", .text, "Why there is nothing to see"),
    ])

    /// With an empty list where an empty object stands for one: Lua has one
    /// empty table for both, and whoever draws the view tells them apart.
    public static func tidy(_ v: JSON) -> JSON {
        guard case .object(let o) = v else { return v }
        return .object(Dictionary(uniqueKeysWithValues: o.map { k, v in
            guard ["parts", "rows", "actions"].contains(k) else { return (k, v) }
            return switch v {
            case .object(let e) where e.isEmpty: (k, .list([]))
            case .list(let l): (k, .list(l.map(tidy)))
            default: (k, v)
            }
        }))
    }

    /// Checked against the methods it can call, so that a mistake is found
    /// where it is made and not when something is touched.
    public init(_ v: JSON, of c: BlockContract) throws {
        do { self = try JSONDecoder().decode(BlockView.self, from: JSONEncoder().encode(v)) } catch let e as DecodingError {
            let (path, why): ([any CodingKey], String) = switch e {
            case .keyNotFound(let k, let x): (x.codingPath + [k], "is missing")
            case .typeMismatch(_, let x), .valueNotFound(_, let x): (x.codingPath, "is of the wrong kind")
            case .dataCorrupted(let x): (x.codingPath, "can't be read")
            @unknown default: ([], "can't be read")
            }
            let place = path.map { k in k.intValue.map { "\($0 + 1)" } ?? k.stringValue }.joined(separator: " ")
            throw BlockFailure("the view's \(place) \(why)")
        }
        for (i, p) in (parts ?? []).enumerated() {
            if let why = p.problem { throw BlockFailure("the view's part \(i + 1) \(why)") }
        }
        let rows = (rows ?? []) + (parts ?? []).flatMap { $0.rows ?? [] }
        var ids: Set<String> = []
        for r in rows where !ids.insert(r.id).inserted { throw BlockFailure("two rows of the view have the id “\(r.id)”") }
        for r in rows where [r.call != nil, r.file != nil, r.pane != nil].filter({ $0 }).count > 1 {
            throw BlockFailure("the row “\(r.title)” can have only one of call, file and pane")
        }
        for r in rows { if let p = r.pane, UUID(uuidString: p) == nil { throw BlockFailure("the row “\(r.title)” needs the full ID of its pane") } }
        let calls = [back].compactMap { $0 } + (actions ?? []).map(\.call) + rows.compactMap(\.call) + rows.flatMap { ($0.actions ?? []).map(\.call) }
        for call in calls { _ = try c.method(call.method).takes.check(call.args ?? .null, of: call.method) }
        for p in parts ?? [] {
            guard let call = p.call, let into = p.into else { continue }
            _ = try c.method(call.method).takes.check(call.filled(into, ""), of: call.method)
        }
    }

    /// Those that this version knows.
    public var known: [Part] { (parts ?? []).filter { Kind(rawValue: $0.kind) != nil } }

    /// The SF Symbol of an icon. One that isn't known has none, so that a block
    /// made for a newer version still shows.
    public static func symbol(_ icon: String?) -> String? { icon.flatMap { symbols[$0] } }
    public static let symbols = [
        "folder": "folder", "file": "doc", "image": "photo", "code": "chevron.left.forwardslash.chevron.right", "archive": "archivebox",
        "home": "house", "up": "arrow.up", "add": "plus", "remove": "trash", "edit": "pencil", "refresh": "arrow.clockwise",
        "search": "magnifyingglass", "show": "eye", "hide": "eye.slash", "play": "play", "pause": "pause", "stop": "stop",
        "link": "link", "person": "person", "clock": "clock", "calendar": "calendar", "check": "checkmark", "warning": "exclamationmark.triangle",
        "star": "star", "terminal": "terminal", "branch": "arrow.triangle.branch", "settings": "gearshape", "server": "server.rack",
        "message": "bubble", "download": "arrow.down.circle", "upload": "arrow.up.circle",
    ]
}

extension BlockView.Call {
    /// What a field calls once something was typed in it.
    public func filled(_ into: String, _ text: String) -> JSON {
        var all = args?.fields ?? [:]
        all[into] = .text(text)
        return .object(all)
    }
}

extension BlockView.Part {
    /// What it lacks to be shown.
    var problem: String? {
        guard let kind = BlockView.Kind(rawValue: kind) else { return nil }
        switch kind {
        case .text, .prose: return text == nil ? "needs text" : nil
        case .rows: return rows == nil ? "needs rows" : nil
        case .image:
            guard (file == nil) != (data == nil) else { return "needs either file or data" }
            if let file, !file.hasPrefix("/") { return "needs the full path of its file" }
            if let data, Data(base64Encoded: data) == nil { return "has data that is not base64" }
            return about == nil ? "needs about: what the image shows, in words" : nil
        case .page:
            guard (url == nil) != (html == nil) else { return "needs either url or html" }
            if let url, address == nil { return "can't show \(url): only http and https" }
            return about == nil ? "needs about: what the page shows, in words" : nil
        case .meter: return value.map { (0...1).contains($0) } == true ? nil : "needs a value from 0 to 1"
        case .field: return call == nil || into == nil ? "needs a call, and into: the argument that takes what is typed" : nil
        }
    }
    public var address: URL? {
        guard let u = url.flatMap(URL.init(string:)), ["http", "https"].contains(u.scheme?.lowercased()), u.host?.isEmpty == false else { return nil }
        return u
    }
    /// The port of a page that only the block's own machine can open.
    public var ownPort: Int? {
        guard let u = address, let h = u.host?.lowercased(),
              ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(h) || h.hasSuffix(".localhost") else { return nil }
        return u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80)
    }
}

extension BlockContract {
    /// What a tab with a new one is called at first. Nil leaves that to the server.
    public func title(opening args: JSON?) -> String? { type == Self.terminal.type ? args?["command"]?.text : type }
    /// Whether it can be shown, in a pane or elsewhere.
    public var isVisible: Bool { isAttachable || methods.contains { $0.name == BlockView.method.name } }
}

extension BlockView {
    /// What it shows, as plain text: for `cx read`, and wherever there is no
    /// room for its controls.
    public var words: String {
        var lines = [Self.line(title, detail)]
        if let note { lines += ["", note] }
        if let text { lines += ["", text] }
        if let rows, !rows.isEmpty { lines.append(""); lines += Self.lines(of: rows) }
        for p in known {
            lines.append("")
            if let title = p.title { lines.append(Self.line(title, p.detail)) }
            if let text = p.text { lines.append(text) }
            if let value = p.value { lines.append("\(Int((min(max(value, 0), 1) * 100).rounded())) %") }
            if let about = p.about { lines.append(about) }
            if let rows = p.rows { lines += Self.lines(of: rows) }
        }
        return lines.joined(separator: "\n")
    }

    private static func line(_ title: String, _ detail: String?) -> String {
        detail.map { $0.isEmpty ? title : "\(title)  \($0)" } ?? title
    }

    /// The details under each other, as far as the names let them.
    private static func lines(of rows: [Row]) -> [String] {
        let width = min(rows.filter { $0.detail != nil }.map(\.title.count).max() ?? 0, 40)
        return rows.map { r in
            guard let detail = r.detail, !detail.isEmpty else { return "  " + r.title }
            return "  " + r.title + String(repeating: " ", count: max(width - r.title.count, 0) + 2) + detail
        }
    }
}
