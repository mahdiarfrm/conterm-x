import Foundation

/// What can be bound in init.lua, and what `cx config` tells the app of it.
public enum CxActions {
    /// Things the app does itself, for `cx.app(name)` and `cx.bind(keys, name)`.
    public static let builtin: Set<String> = [
        "new-window", "new-tab", "close", "close-window", "split-right", "split-down", "files", "editor", "next-tab", "previous-tab",
        "all-tabs", "palette", "find", "sessions", "history", "clipboard", "hosts", "settings", "agents", "next-agent",
        "notifications", "rename-tab", "rename-session", "clear", "next-prompt", "previous-prompt", "bigger-text",
        "smaller-text", "actual-size", "reload", "pane-left", "pane-right", "pane-up", "pane-down",
        "resize-left", "resize-right", "resize-up", "resize-down", "zoom", "undo-close", "quick-terminal",
    ]
    static let modePrefix = "mode:"
    public static func entering(_ mode: String) -> String { modePrefix + mode }
}

/// init.lua, read but not run.
public struct CxConfig: Codable, Equatable, Sendable {
    public struct Action: Codable, Equatable, Sendable {
        public var name: String
        public var icon: String?
        public var detail: String?
        /// A function given to `cx.bind`: it has a key and no name to show.
        public var hidden: Bool?
        public init(name: String, icon: String? = nil, detail: String? = nil, hidden: Bool? = nil) {
            self.name = name; self.icon = icon; self.detail = detail; self.hidden = hidden
        }
    }
    public struct Key: Codable, Equatable, Sendable {
        public var keys: String
        public var action: String
        public var mode: String?
        public var line: Int?
        public init(keys: String, action: String, mode: String? = nil, line: Int? = nil) {
            self.keys = keys; self.action = action; self.mode = mode; self.line = line
        }
    }
    public struct Problem: Codable, Equatable, Sendable {
        public var line: Int?
        public var text: String
        public init(line: Int?, text: String) { self.line = line; self.text = text }
    }
    public var actions: [Action] = []
    public var keys: [Key] = []
    public var modes: [String] = []
    public var problems: [Problem] = []
    public init() {}

    /// The keys, ready for use; what can't be bound joins the problems.
    public mutating func machine() -> KeyMachine {
        var m = KeyMachine()
        let known = CxActions.builtin.union(actions.map(\.name)).union(modes.map(CxActions.entering))
        modes.forEach { m.define(mode: $0) }
        for k in keys {
            do {
                guard known.contains(k.action) else { throw KeyChord.Problem("there is no action “\(k.action)”") }
                try m.bind(KeyChord.sequence(k.keys), to: k.action, in: k.mode)
            } catch { problems.append(.init(line: k.line, text: "\(error)")) }
        }
        return m
    }

    /// Where it is, unless `CX_INIT` says otherwise.
    public static var path: String {
        let env = ProcessInfo.processInfo.environment
        if let p = env["CX_INIT"], !p.isEmpty { return p }
        let home = env["CONTERM_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return home + "/.config/conterm-x/init.lua"
    }
}

extension CxRemote {
    /// How to run a command line on `host`, over the connection already there.
    public static func commandLine(_ host: String, _ command: String) -> [String] {
        [ssh] + arguments(host, unattended: true) + ["--", host, command]
    }
}
