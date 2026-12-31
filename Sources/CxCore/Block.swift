import Foundation

/// Any JSON value: what a block is given, gives back and keeps as its state.
public enum JSON: Codable, Sendable, Equatable {
    case null, flag(Bool), integer(Int), number(Double), text(String), list([JSON]), object([String: JSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .flag(v) }
        else if let v = try? c.decode(Int.self) { self = .integer(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .text(v) }
        else if let v = try? c.decode([JSON].self) { self = .list(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .flag(let v): try c.encode(v)
        case .integer(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .text(let v): try c.encode(v)
        case .list(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public init<T: Encodable>(encoding v: T) throws {
        self = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(v))
    }
    public subscript(_ k: String) -> JSON? { if case .object(let o) = self { o[k] } else { nil } }
    public var fields: [String: JSON] { if case .object(let o) = self { o } else { [:] } }
    public var items: [JSON] { if case .list(let l) = self { l } else { [] } }
    public var text: String? { if case .text(let s) = self { s } else { nil } }
    public var flag: Bool? { if case .flag(let b) = self { b } else { nil } }
    public var number: Double? { switch self { case .number(let d): d; case .integer(let i): Double(i); default: nil } }
    public var integer: Int? { if case .integer(let i) = self { i } else { nil } }

    /// Leaves out what is nil.
    public static func object(some o: [String: JSON?]) -> JSON { .object(o.compactMapValues { $0 }) }
}

public struct BlockFailure: Error, Sendable, CustomStringConvertible {
    public var description: String
    public init(_ s: String) { description = s }
}

/// What a type of block promises: what it can be asked, what it tells and what
/// it is made of. The checks of every call, the help of `cx block`, and what
/// scripts and AI apps are told of a block are all made from this.
public struct BlockContract: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case text, integer, number, flag, list, object, any }

    public struct Field: Codable, Sendable, Equatable {
        public var name: String, kind: Kind, about: String
        public var required: Bool?
        /// The only values a text may have.
        public var options: [String]?
        /// A text, or a list of them, that names files: whoever types one in a
        /// folder means what it is from there.
        public var path: Bool?
        /// A text that names a pane: whoever types the command in one means that,
        /// unless they name another.
        public var pane: Bool?
        /// A text that names a page: an address, or a file. A file that is there from
        /// the folder it is typed in is meant before an address.
        public var page: Bool?
        public init(_ name: String, _ kind: Kind, _ about: String, required: Bool? = nil, options: [String]? = nil, path: Bool? = nil, pane: Bool? = nil, page: Bool? = nil) {
            self.name = name; self.kind = kind; self.about = about; self.required = required; self.options = options; self.path = path; self.pane = pane; self.page = page
        }
    }
    /// What calling a method does to the world, for who has to allow it.
    public enum Effect: String, Codable, Sendable { case look, act, end }

    public struct Method: Codable, Sendable, Equatable {
        public var name: String, about: String, effect: Effect, takes: [Field], gives: [Field]
        /// It answers when its work is done, however long that takes.
        public var long: Bool?
        /// It is done by the page that the block shows, which is only there while an
        /// app has it.
        public var page: Bool?
        public init(_ name: String, _ about: String, _ effect: Effect, takes: [Field] = [], gives: [Field] = [], long: Bool? = nil, page: Bool? = nil) {
            self.name = name; self.about = about; self.effect = effect; self.takes = takes; self.gives = gives; self.long = long; self.page = page
        }
    }
    public struct Event: Codable, Sendable, Equatable {
        public var name: String, about: String, gives: [Field]
        public init(_ name: String, _ about: String, gives: [Field] = []) { self.name = name; self.about = about; self.gives = gives }
    }
    /// Bytes without an end, over a connection of their own.
    public struct Stream: Codable, Sendable, Equatable {
        public var name: String, about: String
        /// The field of the state that says where the program's own socket is.
        /// Nil for the terminal, which is the server's.
        public var at: String?
        public init(_ name: String, _ about: String, at: String? = nil) { self.name = name; self.about = about; self.at = at }
    }
    /// Those that the block's program has by itself, by name.
    public var programStreams: [String] { streams.filter { $0.at != nil }.map(\.name) }

    /// The version of what a block and those who use it can count on: the fields
    /// here, the parts of a view, and what a file can say and call. What a
    /// version has stays as it is; each addition makes the next one.
    public static let version = 8

    public var type: String, about: String
    /// The version it was made for. Nil from a server of before there were any.
    public var api: Int?
    /// What opening one takes.
    public var takes: [Field]
    /// The method that one which is there already is given that with, instead of
    /// opening another.
    public var again: String?
    /// What would be lost if it ended now.
    public struct Unsaved: Codable, Sendable, Equatable {
        /// The field of the state that has the names of it.
        public var at: String
        /// Saves all of it.
        public var save: BlockView.Call
        public init(at: String, save: BlockView.Call) { self.at = at; self.save = save }
    }
    public var unsaved: Unsaved?
    /// What it has is in a store of its folder, so its methods need none that is
    /// open: a command is for the folder that it is typed in.
    public var kept: Bool?
    public var state: [Field]
    public var methods: [Method]
    public var events: [Event]
    public var streams: [Stream]
    public init(type: String, about: String, takes: [Field] = [], state: [Field] = [], methods: [Method] = [],
                events: [Event] = [], streams: [Stream] = [], api: Int? = version) {
        self.type = type; self.about = about; self.api = api; self.takes = takes; self.state = state
        self.methods = methods; self.events = events; self.streams = streams
    }

    /// What the server tells of a block of any type.
    public static let common = [
        Event("opened", "The block is there", gives: [Field("type", .text, "Its type", required: true)]),
        Event("changed", "Its state is another", gives: [Field("state", .object, "What is new in it; null for what is gone", required: true)]),
        Event("notice", "It has something to tell the user", gives: [
            Field("title", .text, "What", required: true), Field("text", .text, "More about it"), Field("asks", .flag, "Whether they have to do something about it"),
            Field("pane", .text, "The pane it is about, when that isn't the block's own"),
        ]),
        Event("closed", "The block is gone", gives: [Field("status", .integer, "How it ended, where that can be said")]),
    ]

    public func method(_ name: String) throws -> Method {
        guard let m = methods.first(where: { $0.name == name }) else {
            throw BlockFailure("a \(type) has no method “\(name)”" + (methods.isEmpty ? "" : "; it has \(methods.map(\.name).joined(separator: ", "))"))
        }
        return m
    }

    /// Whether a name can be a type, method, event or field: it becomes a file
    /// name, an argument and a key.
    public static func isName(_ s: String) -> Bool {
        s.utf8.count <= 64 && s.utf8.first.map { (0x61...0x7A).contains($0) } == true
            && s.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D || $0 == 0x5F }
    }

    /// What is wrong with the contract as a file gives it.
    public var problem: String? { flaw ?? clash }

    /// What is wrong with it by itself, also when the terminal's part has been
    /// added: a name that both have is then there twice.
    public var flaw: String? {
        if let api, api < 1 { return "api is the version of the contract the file was written for, from 1" }
        if let api, api > Self.version {
            return "it needs version \(api) of the block contract, and this Conterm X has \(Self.version); update Conterm X"
        }
        func fields(_ f: [Field], _ of: String) -> String? {
            for x in f where !Self.isName(x.name) { return "“\(x.name)” in \(of) can't be a name; use a-z, 0-9, - and _" }
            return Set(f.map(\.name)).count < f.count ? "\(of) names something twice" : nil
        }
        if let p = fields(takes, "takes") ?? fields(state, "state") { return p }
        for m in methods {
            guard Self.isName(m.name) else { return "“\(m.name)” can't be the name of a method; use a-z, 0-9, - and _" }
            if let p = fields(m.takes, "what \(m.name) takes") ?? fields(m.gives, "what \(m.name) gives") { return p }
        }
        if let unsaved {
            guard state.contains(where: { $0.name == unsaved.at && $0.kind == .list }) else { return "unsaved is at “\(unsaved.at)”, which is no list in the state" }
            do { _ = try method(unsaved.save.method).takes.check(unsaved.save.args ?? .null, of: unsaved.save.method) } catch { return "unsaved: \(error)" }
        }
        if let again {
            guard let m = methods.first(where: { $0.name == again }) else { return "again names the method “\(again)”, which there is not" }
            for f in takes where !m.takes.contains(where: { $0.name == f.name && $0.kind == f.kind }) {
                return "\(again) has to take “\(f.name)” too, as opening one does"
            }
        }
        for e in events {
            guard Self.isName(e.name) else { return "“\(e.name)” can't be the name of an event; use a-z, 0-9, - and _" }
            // One that has it since before all had it goes on with its own.
            if Self.common.contains(where: { $0.name == e.name }), e.name != "notice" || api ?? Self.version > 5 { return "every block has the event “\(e.name)” already" }
            if let p = fields(e.gives, "what \(e.name) gives") { return p }
        }
        if Set(streams.map(\.name)).count < streams.count { return "streams names something twice, or the terminal, which is there by itself" }
        for s in streams where s.at != nil {
            guard Self.isName(s.name) else { return "“\(s.name)” can't be the name of a stream; use a-z, 0-9, - and _" }
            guard isAttachable else { return "streams are of the program in a terminal, and there is none: add terminal = …" }
            guard state.contains(where: { $0.name == s.at && $0.kind == .text }) else { return "\(s.name) is said to be at \(s.at ?? ""), which is no text in the state" }
        }
        return nil
    }
}

extension BlockContract.Field {
    /// The value as the kind has it, or nil if it is of another.
    public func fit(_ v: JSON) -> JSON? {
        switch (kind, v) {
        case (.any, _), (.flag, .flag), (.integer, .integer), (.number, .number), (.number, .integer), (.list, .list), (.object, .object): v
        case (.text, .text(let s)): options.map { $0.contains(s) } ?? true ? v : nil
        // 3.0 is a whole number to who can't tell the two apart.
        case (.integer, .number(let d)): Int(exactly: d).map { .integer($0) }
        // Lua has one empty table for both.
        case (.list, .object(let o)) where o.isEmpty: .list([])
        case (.object, .list(let l)) where l.isEmpty: .object([:])
        default: nil
        }
    }
    /// What it wants to be given.
    public var wants: String {
        if let options { return "one of \(options.joined(separator: ", "))" }
        return switch kind {
        case .text: "text"
        case .integer: "a whole number"
        case .number: "a number"
        case .flag: "true or false"
        case .list: "a list"
        case .object: "an object"
        case .any: "any value"
        }
    }
    /// A value typed as a word.
    public func read(_ s: String) -> JSON? {
        switch kind {
        case .text: fit(.text(s))
        case .flag: ["true", "on", "yes"].contains(s) ? .flag(true) : ["false", "off", "no"].contains(s) ? .flag(false) : nil
        case .any: (try? JSONDecoder().decode(JSON.self, from: Data(s.utf8))) ?? .text(s)
        default: (try? JSONDecoder().decode(JSON.self, from: Data(s.utf8))).flatMap(fit)
        }
    }
}

extension [BlockContract.Field] {
    /// The values as the fields have them, or what is wrong. `partly`: some may
    /// be missing, as in a change to a state.
    public func check(_ v: JSON, of what: String, partly: Bool = false) throws -> JSON {
        let given: [String: JSON]
        switch v {
        case .object(let o): given = o
        case .null, .list([]): given = [:]
        default: throw BlockFailure("\(what) takes named values, as an object")
        }
        var out: [String: JSON] = [:]
        for (k, v) in given.sorted(by: { $0.key < $1.key }) {
            guard let f = first(where: { $0.name == k }) else {
                throw BlockFailure("\(what) has no “\(k)”" + (isEmpty ? "" : "; it has \(map(\.name).joined(separator: ", "))"))
            }
            if v == .null, f.required != true || partly { if partly { out[k] = .null }; continue }
            guard let fit = f.fit(v) else { throw BlockFailure("\(k) of \(what) must be \(f.wants)") }
            out[k] = fit
        }
        if !partly, let f = first(where: { $0.required == true && out[$0.name] == nil }) {
            throw BlockFailure("\(what) needs \(f.name): \(f.about)")
        }
        return .object(out)
    }

    /// As JSON Schema, which AI apps read.
    public var schema: JSON {
        var properties: [String: JSON] = [:]
        for f in self {
            var p: [String: JSON] = ["description": .text(f.about)]
            let type: String? = switch f.kind {
            case .text: "string"
            case .flag: "boolean"
            case .list: "array"
            case .any: nil
            default: f.kind.rawValue
            }
            p["type"] = type.map { .text($0) }
            p["enum"] = f.options.map { .list($0.map { .text($0) }) }
            properties[f.name] = .object(p)
        }
        return .object(["type": .text("object"), "properties": .object(properties), "additionalProperties": .flag(false),
                        "required": .list(filter { $0.required == true }.map { .text($0.name) })])
    }
}

extension BlockContract {
    /// The contract to read, as `cx block inspect` prints it.
    public var described: String {
        var out = ["\(type): \(about)"] + (api.map { ["Version \($0) of the contract"] } ?? [])
        func fields(_ f: [Field], _ indent: String) {
            let width = f.map(\.name.count).max() ?? 0
            for x in f {
                let kind = x.options?.joined(separator: "|") ?? x.kind.rawValue
                out.append("\(indent)\(x.name.padding(toLength: width, withPad: " ", startingAt: 0))  \(kind)\(x.required == true ? ", required" : "").  \(x.about)")
            }
        }
        func part(_ title: String, _ f: [Field]) { if !f.isEmpty { out += ["", title]; fields(f, "  ") } }
        part("To open one", takes)
        part("State", state)
        if !methods.isEmpty { out += ["", "Methods"] }
        for m in methods {
            out.append("  \(m.name)\(m.effect == .look ? "" : m.effect == .act ? "  (acts)" : "  (ends something)")  \(m.about)")
            fields(m.takes, "      ")
            if !m.gives.isEmpty { out.append("    gives"); fields(m.gives, "      ") }
        }
        out += ["", "Events"]
        for e in Self.common + events { out.append("  \(e.name)  \(e.about)"); fields(e.gives, "      ") }
        if !streams.isEmpty { out += ["", "Streams"] }
        for s in streams { out.append("  \(s.name)  \(s.about)") }
        return out.joined(separator: "\n")
    }
}

/// A type that can be opened, before anyone has asked what it is: that would
/// mean to run it.
public struct BlockTypeInfo: Codable, Sendable, Equatable {
    public var type: String
    /// Its file; nil for one that is built in.
    public var path: String?
    public init(type: String, path: String? = nil) { self.type = type; self.path = path }
}

public struct BlockInfo: Codable, Sendable {
    public var id: String, type: String, created: Date
    public var session: String?
    public var state: JSON
    /// Why it can't be used just now.
    public var problem: String?
    /// Whether it has a screen to attach to.
    public var terminal: Bool?
    /// Its program is not there yet; what is told of it is from before.
    public var starting: Bool?
    public init(id: String, type: String, created: Date, session: String?, state: JSON, problem: String?, terminal: Bool? = nil, starting: Bool? = nil) {
        self.starting = starting
        self.id = id; self.type = type; self.created = created; self.session = session; self.state = state; self.problem = problem
        self.terminal = terminal
    }
}

/// The request `block`.
public struct BlockRequest: Codable, Sendable {
    public enum Verb: String, Codable, Sendable { case types, list, inspect, open, call, close,
                                                       // What a block asks of the page it shows, by the app that has it.
                                                       take, answer }
    public var verb: Verb
    /// `inspect`, `open`: a type by name, or the full path of its file. `call`
    /// without an `id`: one that is `kept`, for the folder.
    public var type: String?
    /// `inspect`, `call`, `close`: a block.
    public var id: String?
    public var method: String?
    /// `answer`: what the page gave.
    public var args: JSON?
    /// `take`, `answer`: what is asked, by the `text` of the event. `error`: why
    /// the page gave nothing.
    public var ask: String?, error: String?
    /// `open`, and `call` by type: the folder it starts in.
    public var folder: String?
    /// `open`: where it is shown. Beside a pane, on the right unless `axis`
    /// says otherwise, or in a new tab of a session.
    public var beside: String?, axis: Cx.Axis?, session: String?
    /// `open`: its place is in a session on another machine, so it gets none
    /// here. The asker sees to that place.
    public var elsewhere: Bool?
    public init(_ verb: Verb, type: String? = nil, id: String? = nil, method: String? = nil, args: JSON? = nil, folder: String? = nil,
                beside: String? = nil, axis: Cx.Axis? = nil, session: String? = nil) {
        self.verb = verb; self.type = type; self.id = id; self.method = method; self.args = args; self.folder = folder
        self.beside = beside; self.axis = axis; self.session = session
    }
}

/// Between the server and the process of a block from a file. Private to one
/// version: the server and `cx` are updated together.
public enum BlockHost {
    public struct Ask: Codable, Sendable {
        public struct Open: Codable, Sendable {
            public var id: String, args: JSON, state: JSON?
            /// The program it had goes on, so there is none to start.
            public var running: Bool?
            /// Of a program that is gone: the line that would take it up again.
            public var resume: String?
            public init(id: String, args: JSON, state: JSON?) { self.id = id; self.args = args; self.state = state }
        }
        /// Something that happened in its terminal.
        public var heard: String?, data: JSON?
        public var open: Open?
        public var call: Int?, method: String?, args: JSON?
        /// What the page gave, in `data`, or why it gave nothing.
        public var page: Int?, error: String?
        public var close: Bool?
        public init() {}
    }
    /// A program to run in the block's terminal. Without a command it is the shell.
    public struct Program: Codable, Sendable {
        public var command: String?, folder: String?, env: [String: String]?
        public init(command: String?, folder: String?, env: [String: String]?) { self.command = command; self.folder = folder; self.env = env }
    }
    public struct Say: Codable, Sendable {
        /// The first thing said, or `error` when the file is no block.
        public var contract: BlockContract?
        /// With the contract, when there is nothing to the block but a program:
        /// the server runs that itself and lets go of the block's own process.
        public var declares: Program?
        /// With the contract: what it wants to hear of its terminal.
        public var hears: [String]?
        public var opened: Bool?
        /// In place of the program that is there, if one is.
        public var start: Program?
        public var type: String?
        /// Ends the program, or the block with it.
        public var stop: Bool?, close: Bool?
        public var answer: Int?, result: JSON?, error: String?
        /// What is new in the state.
        public var state: JSON?
        public var event: String?, data: JSON?
        /// Asks the page for `what`, with `data`, and waits no longer than `within`.
        public var page: Int?, what: String?, within: Double?
        public init() {}
    }
}

/// The keys a terminal can be sent by name.
public enum TerminalKeys {
    private static let named: [String: String] = [
        "enter": "\r", "tab": "\t", "esc": "\u{1b}", "space": " ", "backspace": "\u{7f}",
        "up": "\u{1b}[A", "down": "\u{1b}[B", "right": "\u{1b}[C", "left": "\u{1b}[D",
        "home": "\u{1b}[H", "end": "\u{1b}[F", "pageup": "\u{1b}[5~", "pagedown": "\u{1b}[6~",
        "delete": "\u{1b}[3~", "shift-tab": "\u{1b}[Z",
    ]
    public static func bytes(_ name: String) -> String? {
        let k = name.lowercased()
        if let s = named[k] { return s }
        guard k.hasPrefix("ctrl-"), k.utf8.count == 6, let c = k.utf8.last, (0x61...0x7A).contains(c) else { return nil }
        return String(UnicodeScalar(c - 0x60))
    }
}
