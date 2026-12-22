import Foundation

/// The wire format between `cxd` and everything that talks to it.
///
/// Every message is one frame: a kind byte, a little-endian UInt32 length,
/// then the payload. Control is JSON; terminal data is raw bytes, so output
/// is never re-encoded on its way to the screen.
public enum Cx {
    /// Bumped only for changes an older peer would misread. New optional
    /// JSON fields do not count: the server outlives app updates, so an old
    /// server and a new client is the normal case, not an edge case.
    public static let protocolVersion = 1
    public static let maxFrame = 64 << 20

    public enum Kind: UInt8 {
        case json = 0x4A    // J: request, reply
        case output = 0x4F  // O: server -> client, terminal output
        case input = 0x49   // I: client -> server, keyboard
        case resize = 0x52  // R: client -> server, four UInt16s
        case exit = 0x58    // X: server -> client, Int32 status
        case detach = 0x44  // D: server -> client, another client took over
    }

    public struct Size: Codable, Equatable, Sendable {
        public var cols, rows, xpix, ypix: UInt16
        public init(cols: UInt16, rows: UInt16, xpix: UInt16 = 0, ypix: UInt16 = 0) {
            // A zero-sized grid is what a view reports before layout.
            self.cols = max(cols, 1); self.rows = max(rows, 1)
            self.xpix = xpix; self.ypix = ypix
        }
        public var data: Data {
            var d = Data(capacity: 8)
            for v in [cols, rows, xpix, ypix] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            return d
        }
        public init?(data: Data) {
            guard data.count == 8 else { return nil }
            let b = [UInt8](data)
            func at(_ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
            self.init(cols: at(0), rows: at(2), xpix: at(4), ypix: at(6))
        }
    }

    public struct Request: Codable, Sendable {
        public enum Op: String, Codable, Sendable { case attach, list, kill, send, read, ping, sessions, session, put, end }
        public var v = Cx.protocolVersion
        public var op: Op
        public var id: String?
        public var size: Size?
        /// Used only when attaching starts a new shell.
        public var cwd: String?
        public var env: [String: String]?
        /// Attach only if the pane is already running.
        public var existingOnly: Bool?
        public var text: String?
        /// The record `put` stores.
        public var session: SessionInfo?
        /// `end`: shells to end besides those on record.
        public var panes: [String]?
        /// `end`: forget the session only if none of its shells is running.
        public var onlyIfDead: Bool?
        public init(op: Op, id: String? = nil) { self.op = op; self.id = id }
    }

    public struct PaneInfo: Codable, Sendable {
        public var id: String
        public var pid: Int32
        public var size: Size
        public var attached: Bool
        public var cwd: String?
        public var title: String?
        public var created: Date
        public init(id: String, pid: Int32, size: Size, attached: Bool,
                    cwd: String?, title: String?, created: Date) {
            self.id = id; self.pid = pid; self.size = size; self.attached = attached
            self.cwd = cwd; self.title = title; self.created = created
        }
    }

    /// Tabs and panes that belong together: one window's worth.
    public struct SessionInfo: Codable, Sendable, Identifiable, Equatable {
        public var id: String
        /// The name the user gave it, if any.
        public var label: String?
        /// What to call it otherwise.
        public var title: String
        public var cwd: String?
        public var tabs: Int
        public var panes: [String]
        /// Shown in a window, or was when the app last went away; such a
        /// session reopens with the app. False once detached.
        public var open: Bool
        public var updated: Date
        /// The app's own description of tabs, splits and history.
        public var layout: Data?
        /// Filled in by the server when it answers.
        public var live: Int?
        public var attached: Int?
        public init(id: String, label: String?, title: String, cwd: String?, tabs: Int,
                    panes: [String], open: Bool, updated: Date = Date(), layout: Data? = nil) {
            self.id = id; self.label = label; self.title = title; self.cwd = cwd
            self.tabs = tabs; self.panes = panes; self.open = open
            self.updated = updated; self.layout = layout
        }
        public var name: String { label ?? title }
    }

    public struct Reply: Codable, Sendable {
        public var v = Cx.protocolVersion
        public var ok: Bool
        public var error: String?
        public var created: Bool?
        public var panes: [PaneInfo]?
        public var sessions: [SessionInfo]?
        public var text: String?
        public var serverPID: Int32?
        public init(ok: Bool, error: String? = nil) { self.ok = ok; self.error = error }
    }

    public static func frame(_ kind: Kind, _ payload: Data) -> Data {
        var d = Data(capacity: payload.count + 5)
        d.append(kind.rawValue)
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { d.append(contentsOf: $0) }
        d.append(payload)
        return d
    }

    public static func frame<T: Encodable>(json value: T) throws -> Data {
        frame(.json, try JSONEncoder().encode(value))
    }

    /// Reassembles frames from arbitrarily split reads.
    public struct Parser {
        public struct Malformed: Error {}
        private var buffer = Data()
        public init() {}
        public mutating func push(_ data: Data) { buffer.append(data) }
        public mutating func next() throws -> (Kind, Data)? {
            guard buffer.count >= 5 else { return nil }
            let s = buffer.startIndex
            let n = (0..<4).reduce(0) { $0 | Int(buffer[s + 1 + $1]) << (8 * $1) }
            guard let kind = Kind(rawValue: buffer[s]), n <= Cx.maxFrame else { throw Malformed() }
            guard buffer.count >= 5 + n else { return nil }
            let payload = Data(buffer[(s + 5)..<(s + 5 + n)])
            buffer = buffer.count == 5 + n ? Data() : Data(buffer[(s + 5 + n)...])
            return (kind, payload)
        }
    }
}
