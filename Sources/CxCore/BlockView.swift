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
        public var actions: [Action]?
    }

    public var title: String, detail: String?, icon: String?
    /// To where it was opened from.
    public var back: Call?
    public var actions: [Action]?
    public var rows: [Row]?
    /// Instead of rows, something to read.
    public var text: String?
    /// Why there is nothing to see.
    public var note: String?

    /// What the method `view` gives, as every contract says it.
    public static let method = BlockContract.Method("view", "How it looks now, for whoever draws it", .look, gives: [
        .init("title", .text, "What it shows", required: true),
        .init("detail", .text, "More about it, in a few words"),
        .init("icon", .text, "What it is, by one of the names in PLUGINS.md"),
        .init("back", .object, "The call that goes back: method, args"),
        .init("actions", .list, "What can be done: title, icon, call, on, confirm"),
        .init("rows", .list, "A list to choose from: id, title, detail, icon, call, file, actions"),
        .init("text", .text, "Instead of rows, text to read"),
        .init("note", .text, "Why there is nothing to see"),
    ])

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
        let rows = rows ?? []
        var ids: Set<String> = []
        for r in rows where !ids.insert(r.id).inserted { throw BlockFailure("two rows of the view have the id “\(r.id)”") }
        let calls = [back].compactMap { $0 } + (actions ?? []).map(\.call) + rows.compactMap(\.call) + rows.flatMap { ($0.actions ?? []).map(\.call) }
        for call in calls { _ = try c.method(call.method).takes.check(call.args ?? .null, of: call.method) }
    }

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

extension BlockContract {
    /// Whether it can be shown, in a pane or elsewhere.
    public var isVisible: Bool { isAttachable || methods.contains { $0.name == BlockView.method.name } }
}
