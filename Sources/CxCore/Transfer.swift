import Foundation

extension Cx {
    /// Files on their way between two machines, or that were, as one of the two
    /// knows it. `cx cp` does the copying and tells the servers at both ends;
    /// they keep the list, pass on what is asked of it and take care of one
    /// whose `cx` is gone.
    public struct Transfer: Codable, Sendable, Equatable, Identifiable {
        public enum State: String, Codable, Sendable { case running, paused, done, stopped, failed }
        public var id: String
        /// The file's, the folder's, or how many there are.
        public var name: String
        public var isFolder: Bool?
        /// The machines as they are called. Nil for the one that is asked.
        public var from: String?
        public var to: String?
        public var bytes: Int64?
        public var moved: Int64 = 0
        /// Bytes in a second, evened out. Only while it runs.
        public var speed: Double?
        public var state: State = .running
        /// Why it is paused or failed, when not by the user.
        public var reason: String?
        /// Once done, the files that are on this machine.
        public var paths: [String]?
        /// In seconds since 1970: when it began, and when `state` last changed.
        public var began: Double
        public var changed: Double
        /// `resume` starts it again although it has failed or was stopped.
        public var canRestart: Bool?
        /// The unfinished files here, for the server to remove when nobody else
        /// is left to do so.
        public var part: String?
        /// What to go on with, only between `cx` and the server it runs beside.
        public var job: Job?

        public init(id: String = UUID().uuidString, name: String, began: Double = Date().timeIntervalSince1970) {
            self.id = id; self.name = name; self.began = began; changed = began
        }

        public var isActive: Bool { state == .running || state == .paused }
        public var isIncoming: Bool { to == nil }
        public var fraction: Double? {
            if state == .done { return 1 }
            guard let bytes else { return nil }
            return bytes > 0 ? min(1, Double(moved) / Double(bytes)) : 0
        }
        public var secondsLeft: Double? {
            guard state == .running, let speed, speed > 1, let bytes, bytes > moved else { return nil }
            return Double(bytes - moved) / speed
        }
        /// The name of what is still being written, beside where it goes.
        public static func partName(_ id: String) -> String { ".part-" + id.prefix(8).lowercased() }

        /// More than any disk holds, and little enough to be added up.
        public static let most: Int64 = 1 << 50
        /// With numbers that can be counted with: they come from another machine.
        public var counted: Transfer {
            var t = self
            t.bytes = bytes.map { min(max(0, $0), Self.most) }
            t.moved = min(max(0, moved), Self.most)
            t.speed = speed.flatMap { $0.isFinite ? min(max(0, $0), Double(Self.most)) : nil }
            return t
        }
        /// Whether a path that another machine lists in a folder is in that
        /// folder: `.`, or `./` and names, none of which leads out again.
        public static func isInside(_ path: String) -> Bool {
            if path == "." { return true }
            let names = path.split(separator: "/", omittingEmptySubsequences: false)
            return names.count > 1 && names[0] == "." && names.dropFirst().allSatisfy { !["", ".", ".."].contains($0) } && !path.contains("\0")
        }

        /// A copy as it was asked for, with full paths and places as `cx cp`
        /// takes them.
        public struct Job: Codable, Sendable, Equatable {
            public var from: [String]
            /// What each is to be called.
            public var names: [String]
            public var to: String
            public var recursive: Bool
            /// Where those that are through went, the first of `from` first.
            public var landed: [String] = []
            /// Which file the unfinished part is of, and in what state it was.
            public var stamp: String?
            /// The folder that part is in, as the shell there has it.
            public var folder: String?
            /// Takes another name rather than the place of a file that is there.
            public var keeps: Bool?
            public init(from: [String], names: [String], to: String, recursive: Bool) {
                self.from = from; self.names = names; self.to = to; self.recursive = recursive
            }
        }
    }

    /// Who tells a server of a transfer: `end` is which end the server is at, and
    /// `teller` the `cx` that copies. One server can be both ends, and hears of
    /// it once.
    public struct TransferTeller: Codable, Sendable, Equatable {
        public enum End: String, Codable, Sendable { case home, from, to }
        public var end: End
        public var teller: String
        public init(end: End, teller: String) { self.end = end; self.teller = teller }
    }

    /// `transfers` with the text `follow` answers with all there are, and then
    /// tells of these as they change.
    public struct TransferNews: Codable, Sendable {
        public var transfer: Transfer?
        public var removed: String?
        public init(transfer: Transfer? = nil, removed: String? = nil) { self.transfer = transfer; self.removed = removed }
    }

    /// What the user wants done with a transfer.
    public enum TransferOrder: String, Codable, Sendable {
        case pause, resume, stop
        /// Takes one that is over off the list, or all of them.
        case remove
    }
}

/// How far a copy is, for a line of text.
public enum TransferWords {
    public static func size(_ n: Int64) -> String {
        var v = Double(n), i = 0
        while v >= 1000, i < 4 { v /= 1000; i += 1 }
        return i == 0 ? "\(n) B" : String(format: "%.1f %@", v, ["", "KB", "MB", "GB", "TB"][i])
    }
    /// `6.1 of 14.2 MB`, the unit once when it is the same.
    public static func sizes(_ n: Int64, of all: Int64?) -> String {
        guard let all else { return size(n) }
        let a = size(min(n, all)), b = size(all), unit = b.split(separator: " ").last.map(String.init) ?? ""
        return (a.hasSuffix(" " + unit) ? String(a.dropLast(unit.count + 1)) : a) + " of " + b
    }
    public static func left(_ seconds: Double) -> String {
        let s = Int(max(1, min(seconds, 360_000)).rounded())
        return s < 60 ? "\(s) s" : s < 3600 ? "\((s + 30) / 60) min" : "\(s / 3600) h \(s % 3600 / 60) min"
    }
    public static func place(_ t: Cx.Transfer) -> String {
        switch (t.from, t.to) {
        case (let a?, let b?): "\(a) to \(b)"
        case (let a?, nil): "from \(a)"
        case (nil, let b?): "to \(b)"
        case (nil, nil): ""
        }
    }
}

/// Bytes in a second over the last moments.
public struct TransferSpeed {
    private var at: ContinuousClock.Instant?, was: Int64 = 0
    public private(set) var value: Double?
    public init() {}
    public mutating func measure(_ moved: Int64, now: ContinuousClock.Instant = .now) {
        guard let at else { self.at = now; was = moved; return }
        let c = at.duration(to: now).components, took = Double(c.seconds) + Double(c.attoseconds) / 1e18
        guard took >= 0.5 else { return }
        let new = Double(max(0, moved - was)) / took
        value = value.map { $0 * 0.7 + new * 0.3 } ?? new
        self.at = now; was = moved
    }
    public mutating func rest() { at = nil; value = nil }
}
