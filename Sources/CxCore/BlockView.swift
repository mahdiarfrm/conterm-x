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
        /// The argument of `call` that is asked for before it is done. What the
        /// call has for it is there at first, so that the call is a whole one
        /// for a screen that can't ask.
        public var into: String?
        /// The argument of `call` that is a list. Done to several rows at once,
        /// their lists are put together in one call.
        public var many: String?
        /// A shortcut, written as in init.lua.
        public var key: String?
    }
    /// Where files can be dropped.
    public struct Drop: Codable, Equatable, Sendable {
        /// Told of the files by their full paths on the block's machine, in the
        /// argument `into`. Those of another machine are copied to it before.
        public var call: Call, into: String
        /// The argument that says whether to move them. Without it they can
        /// only be copied.
        public var move: String?
    }
    /// Where what is shown is, in something larger.
    public struct Place: Codable, Equatable, Sendable {
        public struct Step: Codable, Equatable, Sendable {
            public var title: String, call: Call
        }
        /// The way there, from the outside in; the last is what is shown.
        public var trail: [Step]
        /// The same as a text, which can be typed over: `call` is then given it
        /// in its argument `into`.
        public var typed: String?, call: Call?, into: String?
        /// Places to choose from while one is typed. Those that have what was typed
        /// in them stay.
        public var offers: [Offer]?
    }
    public struct Offer: Codable, Equatable, Sendable {
        public var title: String, detail: String?, icon: String?
        /// What is given to the `call` of the place, as if it had been typed.
        public var typed: String
        public init(title: String, detail: String? = nil, icon: String? = nil, typed: String) {
            self.title = title; self.detail = detail; self.icon = icon; self.typed = typed
        }
    }
    /// Who has to be told of the rows that are selected.
    public struct Choose: Codable, Equatable, Sendable {
        /// Told of all of them by their ids, in the argument `into`.
        public var call: Call, into: String
        /// The field of the state that has the ids of those that are. It changes
        /// what is selected on every screen, without another view.
        public var at: String
    }
    public struct Row: Codable, Equatable, Sendable, Identifiable {
        /// The same as long as it stands for the same thing.
        public var id: String
        public var title: String, detail: String?, icon: String?
        /// More of it, in a line or two below the title.
        public var text: String?
        /// What it is one of. Rows of the same that follow each other are shown
        /// under it.
        public var group: String?
        public var call: Call?
        /// A file on the block's machine, by its full path. Without a `call`,
        /// touching the row opens it.
        public var file: String?
        /// The ID of a pane on the block's machine. Touching the row goes there,
        /// on the screen that was touched.
        public var pane: String?
        public var actions: [Action]?
        /// What it stands for on the block's machine, a file or a folder, by its
        /// full path: to drag it somewhere or to use its path. Of a `file` it
        /// is known.
        public var path: String?
        public var drop: Drop?
        /// Whether there is more to see of it than the row shows: the view that
        /// is given for `of` and its id.
        public var view: Bool?
        /// Called when it is touched, in place of opening its `file`. That can
        /// still be opened, as a second choice.
        public var instead: Call?
        /// The title of the one of its actions that a click on its icon does, as
        /// one ticks something off.
        public var mark: String?
        /// The page that it leads to: an address, or the full path of a document.
        /// In a part `rows` it is then a card, with a picture of the page as it was
        /// when it was last seen.
        public var page: String?
        public init(id: String, title: String, icon: String? = nil) { self.id = id; self.title = title; self.icon = icon }
        /// Whether touching it does anything.
        public var isUsed: Bool { call != nil || file != nil || pane != nil }
        /// The full path of what it stands for, if there is any.
        public var item: String? { (path ?? file).flatMap { $0.hasPrefix("/") ? $0 : nil } }
        public var marking: Action? { mark.flatMap { m in actions?.first { $0.title == m } } }
        /// What Return and two clicks do, unless they open what it stands for.
        public var first: Action? { actions?.first { $0.key == "enter" } }
    }
    /// Where something is typed, below whatever there is to see. What an action
    /// asks for is typed there too, and what is pasted there as files goes to
    /// the `drop` of the view.
    public struct Entry: Codable, Equatable, Sendable {
        /// What it is for, in a few words, shown while it is empty.
        public var title: String
        /// Given what was typed in its argument `into`.
        public var call: Call, into: String
    }
    /// Something said about a line.
    public struct Note: Codable, Equatable, Sendable, Identifiable {
        /// The same as long as it stands for the same thing.
        public var id: String
        /// The number of the line it is below, in the file as it is now; of one
        /// that `was` there, in the file before. Without one it is above all.
        public var line: Int?, was: Bool?
        /// Of a `page` instead: the CSS selector of what it is about.
        public var at: String?
        public var text: String, detail: String?
        /// What it shows instead of a bubble, if nobody has said it.
        public var icon: String?
        public var actions: [Action]?
    }
    /// One of several things that a view shows, one below the other.
    public struct Part: Codable, Equatable, Sendable {
        /// One of `Kind`, or of a newer version, which is left out.
        public var kind: String
        public var title: String?, detail: String?
        /// `text`, `prose`: what to read, prose with the marks of Markdown.
        /// `changes`: those of one file, as `git diff` writes them.
        public var text: String?
        /// `image`, `file`, `page`: a file on the block's machine, by its full path.
        /// Or the image itself as base64. `version` is another when the file is, or
        /// when a `page` is to be loaded again.
        public var file: String?, data: String?, version: String?
        /// `image`, `page`, `file`: what is to be seen, for who doesn't see it.
        public var about: String?
        /// `page`: an address, which may be of a server on the block's machine,
        /// or the page itself, which can call the block's methods. Or a document,
        /// as `file`: HTML, Markdown, a PDF, a picture or text.
        public var url: String?, html: String?
        /// `page`: whoever looks can go on from it, to any address, and the page
        /// stays as it is while the pane is there. `call` is told of each page in
        /// `into`: address, title. The block asks it with `self:page`.
        public var browses: Bool?
        /// `page`: how wide it is laid out at most, in points.
        public var width: Int?
        /// `page` to browse: `light` or `dark`, whatever the system is.
        public var look: String?
        /// `page` to browse: called when whoever looks wants it as another screen
        /// has it, with `width`, `height` and `look`; what isn't given is up to the pane
        /// and the system.
        public var screen: Call?
        /// `page` to browse: called when whoever looks has pointed at something on it
        /// and said what about it. The argument `at` gets it all, as an object; the
        /// `notes` are what was said until now.
        public var point: Call?
        /// `image`, `page`, `file`: how high it is at most, in points. A page that is
        /// all there is takes what there is.
        public var height: Double?
        public var rows: [Row]?
        /// `meter`: from 0 to 1.
        public var value: Double?
        /// `field`: what is in it at first, and the argument of `call` that is
        /// given what was typed. `changes`: what is called with something to say
        /// about a line.
        public var typed: String?, into: String?, call: Call?
        /// `changes`: the argument of `call` that gets the number of the line,
        /// and the one that says it is of a line that was there before.
        public var at: String?, was: String?
        /// `changes`, `page`: what was said about lines, or about what is on it.
        public var notes: [Note]?

        public init(_ kind: Kind, text: String? = nil, rows: [Row]? = nil) { self.kind = kind.rawValue; self.text = text; self.rows = rows }
    }
    public enum Kind: String, CaseIterable, Sendable {
        case text, prose, image, page, rows, meter, field
        /// As the system of who looks shows such a file, a PDF for example.
        case file
        case changes
    }

    public var title: String, detail: String?, icon: String?
    /// To where it was opened from.
    public var back: Call?
    public var place: Place?
    public var choose: Choose?
    public var field: Entry?
    /// False if what a row has to show beside the list isn't shown before it is
    /// asked for.
    public var aside: Bool?
    public var actions: [Action]?
    public var rows: [Row]?
    /// For files that are dropped beside the rows.
    public var drop: Drop?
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
    public static let method = BlockContract.Method("view", "How it looks now, for whoever draws it", .look, takes: [
        .init("of", .text, "The id of a row that says it has a view, for that instead"),
    ], gives: [
        .init("title", .text, "What it shows", required: true),
        .init("detail", .text, "More about it, in a few words"),
        .init("icon", .text, "What it is, by one of the names in PLUGINS.md"),
        .init("back", .object, "The call that goes back: method, args"),
        .init("actions", .list, "What can be done: title, icon, call, on, confirm, into, many, key"),
        .init("place", .object, "Where what it shows is: trail, a list of title and call, and typed, call, into to type it"),
        .init("rows", .list, "A list to choose from: id, title, detail, icon, text, group, one of call, file and pane, instead, actions, mark, path, drop, view"),
        .init("choose", .object, "What is told of the selected rows: call, into, at"),
        .init("drop", .object, "What takes files that are dropped on it: call, into, move"),
        .init("field", .object, "Where something is typed, below all: title, call, into"),
        .init("aside", .flag, "False if what a row has to show is only shown when it is asked for"),
        .init("text", .text, "Instead of rows, text to read"),
        .init("parts", .list, "Instead of both, several things: kind, which is text, prose, image, page, rows, meter, field, file or changes, and what that takes"),
        .init("note", .text, "Why there is nothing to see"),
    ])

    /// One that only says something.
    public init(title: String, note: String? = nil) { self.title = title; self.note = note }

    /// With an empty list where an empty object stands for one: Lua has one
    /// empty table for both, and whoever draws the view tells them apart.
    public static func tidy(_ v: JSON) -> JSON {
        guard case .object(let o) = v else { return v }
        return .object(Dictionary(uniqueKeysWithValues: o.map { k, v in
            if k == "place" { return (k, tidy(v)) }
            guard ["parts", "rows", "actions", "trail", "notes", "offers"].contains(k) else { return (k, v) }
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
        for call in [back].compactMap({ $0 }) + rows.compactMap(\.call) { _ = try c.method(call.method).takes.check(call.args ?? .null, of: call.method) }
        for r in rows where r.mark != nil && r.marking == nil { throw BlockFailure("the row “\(r.title)” has no action “\(r.mark!)” for its mark") }
        for r in rows {
            guard let call = r.instead else { continue }
            guard r.file != nil else { throw BlockFailure("the row “\(r.title)” has instead, but no file") }
            _ = try c.method(call.method).takes.check(call.args ?? .null, of: call.method)
        }
        for s in place?.trail ?? [] { _ = try c.method(s.call.method).takes.check(s.call.args ?? .null, of: s.call.method) }
        if let call = place?.call {
            let m = try c.method(call.method)
            guard let into = place?.into else { throw BlockFailure("the view's place needs into, the argument of \(m.name) for what is typed") }
            try m.has(into, .text, for: "what is typed")
        }
        if let choose {
            try c.method(choose.call.method).has(choose.into, .list, for: "the rows that are selected")
            guard c.state.contains(where: { $0.name == choose.at && $0.kind == .list }) else {
                throw BlockFailure("the state has no list “\(choose.at)” for the rows that are selected")
            }
        }
        if let field {
            let m = try c.method(field.call.method)
            try m.has(field.into, .text, for: "what is typed")
            _ = try m.takes.check(field.call.filled(field.into, ""), of: m.name)
        }
        let notes = (parts ?? []).flatMap { $0.notes ?? [] }
        for a in (actions ?? []) + rows.flatMap({ $0.actions ?? [] }) + notes.flatMap({ $0.actions ?? [] }) { try a.check(c) }
        for d in [drop].compactMap({ $0 }) + rows.compactMap(\.drop) {
            let m = try c.method(d.call.method)
            _ = try m.takes.check(d.filled([]).args ?? .null, of: m.name)
            try m.has(d.into, .list, for: "files that are dropped")
            if let move = d.move { try m.has(move, .flag, for: "whether they are moved") }
        }
        for r in rows {
            guard let p = r.page else { continue }
            guard p.hasPrefix("/") || Self.isAddress(p) else { throw BlockFailure("the row “\(r.title)” needs an address or a full path as its page") }
        }
        for p in parts ?? [] {
            if let point = p.point {
                guard let at = p.at else { throw BlockFailure("the page needs at: the argument of \(point.method) for what was pointed at") }
                let m = try c.method(point.method)
                try m.has(at, .object, for: "what was pointed at")
                _ = try m.takes.check(point.filled(at, .object([:])), of: m.name)
            }
            if let screen = p.screen {
                let m = try c.method(screen.method)
                try m.has("width", .integer, for: "how wide the page is")
                try m.has("height", .integer, for: "how high the page is")
                try m.has("look", .text, for: "whether it is light or dark")
                _ = try m.takes.check(screen.args ?? .null, of: m.name)
            }
            guard let call = p.call, let into = p.into else { continue }
            let m = try c.method(call.method)
            if p.kind == Kind.page.rawValue {
                try m.has(into, .object, for: "the page that is shown")
                _ = try m.takes.check(call.filled(into, .object([:])), of: m.name)
                continue
            }
            guard p.kind == Kind.changes.rawValue, let at = p.at else { _ = try m.takes.check(call.filled(into, ""), of: m.name); continue }
            try m.has(at, .integer, for: "the number of a line")
            if let was = p.was { try m.has(was, .flag, for: "a line that was there before") }
            _ = try m.takes.check(call.filled([into: .text(""), at: .integer(1)]), of: m.name)
        }
    }

    static func isAddress(_ s: String) -> Bool {
        guard let u = URL(string: s) else { return false }
        return ["http", "https"].contains(u.scheme?.lowercased()) && u.host?.isEmpty == false
    }

    /// The first part with changes to go through.
    public var changes: Part? { parts?.first { $0.kind == Kind.changes.rawValue } }

    /// Those that this version knows.
    public var known: [Part] { (parts ?? []).filter { Kind(rawValue: $0.kind) != nil } }

    /// The SF Symbol of an icon. One that isn't known has none, so that a block
    /// made for a newer version still shows.
    public static func symbol(_ icon: String?) -> String? { icon.flatMap { symbols[$0] } }
    public static let symbols = [
        "folder": "folder", "file": "doc", "image": "photo", "code": "chevron.left.forwardslash.chevron.right", "archive": "archivebox",
        "home": "house", "up": "arrow.up", "add": "plus", "remove": "trash", "edit": "pencil", "rename": "character.cursor.ibeam", "refresh": "arrow.clockwise",
        "search": "magnifyingglass", "show": "eye", "hide": "eye.slash", "play": "play", "pause": "pause", "stop": "stop",
        "link": "link", "person": "person", "clock": "clock", "calendar": "calendar", "check": "checkmark", "warning": "exclamationmark.triangle",
        "star": "star", "terminal": "terminal", "branch": "arrow.triangle.branch", "settings": "gearshape", "server": "server.rack",
        "globe": "globe", "phone": "iphone", "point": "cursorarrow.rays", "message": "bubble", "download": "arrow.down.circle", "upload": "arrow.up.circle",
        "new-folder": "folder.badge.plus", "undo": "arrow.uturn.backward", "check-all": "checkmark.rectangle.stack", "changes": "plusminus", "checklist": "checklist", "verified": "checkmark.seal", "circle": "circle", "circle-check": "checkmark.circle", "working": "circle.dotted", "testing": "circle.dotted",
    ]
}

extension BlockContract.Method {
    fileprivate func has(_ name: String, _ kind: BlockContract.Kind, for what: String) throws {
        guard takes.contains(where: { $0.name == name && $0.kind == kind }) else {
            throw BlockFailure("\(self.name) takes no \(kind.rawValue) “\(name)” for \(what)")
        }
    }
}

extension BlockView.Action {
    fileprivate func check(_ c: BlockContract) throws {
        let m = try c.method(call.method)
        _ = try m.takes.check(call.args ?? .null, of: m.name)
        if let into { try m.has(into, .text, for: "what is typed") }
        if let many {
            try m.has(many, .list, for: "several rows")
            guard into == nil else { throw BlockFailure("“\(title)” can have only one of into and many") }
        }
        // Return is what a touch does, for a row that has something to ask first.
        guard let key, key != "enter" else { return }
        do { guard try !KeyChord(parsing: key).isTyping else { throw KeyChord.Problem("“\(key)” needs cmd or ctrl, since it types something") } }
        catch let e as KeyChord.Problem { throw BlockFailure("the key of “\(title)”: \(e)") }
    }

    /// What can be done with all of these rows, each as one call.
    public static func common(to rows: [BlockView.Row]) -> [BlockView.Action] {
        guard rows.count > 1, let first = rows.first else { return rows.first?.actions ?? [] }
        return (first.actions ?? []).compactMap { a in
            guard let many = a.many else { return nil }
            var all: [JSON] = []
            for r in rows {
                guard let same = r.actions?.first(where: { $0.title == a.title && $0.call.method == a.call.method && $0.many == many }) else { return nil }
                all += same.call.args?[many]?.items ?? []
            }
            var a = a, args = a.call.args?.fields ?? [:]
            args[many] = .list(all)
            a.call.args = .object(args)
            return a
        }
    }
}

extension BlockView.Drop {
    public func filled(_ paths: [String], moving: Bool = false) -> BlockView.Call {
        var all = call.args?.fields ?? [:]
        all[into] = .list(paths.map { .text($0) })
        if let move { all[move] = .flag(moving) }
        return .init(call.method, .object(all))
    }
}

extension BlockView.Call {
    /// What a field calls once something was typed in it.
    public func filled(_ into: String, _ text: String) -> JSON { filled(into, .text(text)) }
    public func filled(_ into: String, _ value: JSON) -> JSON { filled([into: value]) }
    public func filled(_ more: [String: JSON]) -> JSON { .object((args?.fields ?? [:]).merging(more) { $1 }) }
}

extension BlockView {
    /// Tells the places apart that one block shows, one after the other.
    public var whereabouts: String { place?.typed ?? title }
}

extension BlockView.Part {
    /// What it lacks to be shown.
    var problem: String? {
        guard let kind = BlockView.Kind(rawValue: kind) else { return nil }
        switch kind {
        case .text, .prose: return text == nil ? "needs text" : nil
        case .changes:
            if text == nil { return "needs text: the changes as git diff writes them" }
            return call == nil || into != nil && at != nil ? nil : "needs into and at: the arguments that take what is said, and the line"
        case .rows: return rows == nil ? "needs rows" : nil
        case .image:
            guard (file == nil) != (data == nil) else { return "needs either file or data" }
            if let file, !file.hasPrefix("/") { return "needs the full path of its file" }
            if let data, Data(base64Encoded: data) == nil { return "has data that is not base64" }
            return about == nil ? "needs about: what the image shows, in words" : nil
        case .file:
            guard file?.hasPrefix("/") == true else { return "needs the full path of its file" }
            return about == nil ? "needs about: what the file shows, in words" : nil
        case .page:
            guard [url, html, file].compactMap({ $0 }).count == 1 else { return "needs one of url, html and file" }
            if let file, !file.hasPrefix("/") { return "needs the full path of its file" }
            if browses == true, html != nil { return "can't browse from html: that is the block's own" }
            if let width, width < 200 { return "can't be narrower than 200" }
            if let look, !["light", "dark"].contains(look) { return "can't look \(look): only light or dark" }
            if browses != true, look != nil || screen != nil || point != nil { return "has look, screen or point, which are for a page to browse" }
            if let url, address == nil { return "can't show \(url): only http and https" }
            return about == nil ? "needs about: what the page shows, in words" : nil
        case .meter: return value.map { (0...1).contains($0) } == true ? nil : "needs a value from 0 to 1"
        case .field: return call == nil || into == nil ? "needs a call, and into: the argument that takes what is typed" : nil
        }
    }
    public var address: URL? {
        guard let u = url.flatMap(URL.init(string:)), BlockView.isAddress(u.absoluteString) else { return nil }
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
            lines += (p.notes ?? []).map { n in (n.line.map { "Line \($0)\(n.was == true ? " before" : ""): " } ?? "") + n.text + (n.detail.map { " (\($0))" } ?? "") }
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
        var out: [String] = [], group: String?
        for r in rows {
            if let g = r.group, g != group { out += (out.isEmpty ? [] : [""]) + [g] }
            group = r.group
            let detail = r.detail.flatMap { $0.isEmpty ? nil : String(repeating: " ", count: max(width - r.title.count, 0) + 2) + $0 }
            out.append("  " + r.title + (detail ?? ""))
            out += (r.text ?? "").split(separator: "\n").map { "    " + $0 }
        }
        return out
    }
}
