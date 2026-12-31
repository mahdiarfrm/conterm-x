import CxCore
import Foundation

typealias BlockAnswer = (Result<JSON, BlockFailure>) -> Void

/// Something the server keeps running and lets others use. The server itself
/// knows no more of it than this; what it can do is in its contract.
/// Everything runs on the main queue.
protocol Block: AnyObject {
    var id: String { get }
    var created: Date { get }
    var contract: BlockContract { get }
    /// As the contract has it.
    var state: JSON { get }
    /// Why it can't be used just now.
    var problem: String? { get }
    var agent: Cx.Agent? { get }
    /// The screen of its program, for one whose contract says that it can be
    /// attached to. Nil until the program has started.
    var terminal: Pane? { get }
    /// Whether someone looks at it.
    var isShown: Bool { get }
    /// Whether its program is still getting ready.
    var isStarting: Bool { get }
    /// Whether the server can be replaced now without anything being lost.
    var isQuiet: Bool { get }
    /// `args` have been checked. The answer may come later, or never if the
    /// client is gone by then.
    func call(_ method: String, _ args: JSON, for client: Client, _ answer: @escaping BlockAnswer)
    /// Ends it for good. The server is told once it has.
    func close()
    /// Writes down what has changed.
    func save(to server: Server)
    /// Whether that is little enough to be done after each change of its state,
    /// and not only now and then.
    var savesChanges: Bool { get }
    /// What a session begun with it is called when it has no title.
    var untitled: String { get }
    /// What a list of screens says that this one is, when it is more than one.
    var listedType: String? { get }

    // Set by the server, which tells the world.
    var onState: (() -> Void)? { get set }
    var onEvent: ((String, JSON) -> Void)? { get set }
    /// Once, with how it ended where that can be said.
    var onClosed: ((Int32?) -> Void)? { get set }
}

extension Block {
    var problem: String? { nil }
    var isStarting: Bool { false }
    var agent: Cx.Agent? { terminal?.activity.agent }
    var isShown: Bool { terminal?.isShown == true }
    /// What a layout calls it. What can be attached to needs no name there: any
    /// terminal can show it.
    var placedType: String? { contract.isAttachable ? nil : contract.type }
    /// Without those that aren't there now: an empty list is news too.
    var placedStreams: [String]? {
        let all = contract.streams.filter { $0.at != nil }
        return all.isEmpty ? nil : all.filter { !isWithout($0) }.map(\.name)
    }
    /// The block says so with an empty text where the program's socket would be.
    func isWithout(_ s: BlockContract.Stream) -> Bool { s.at.flatMap { state[$0]?.text } == "" }
    var savesChanges: Bool { true }
    var untitled: String { contract.type }
    var listedType: String? { contract.type }
}

/// A type that is compiled in. All others are Lua files.
protocol BuiltInBlock: Block {
    static var contract: BlockContract { get }
    /// `args` have been checked.
    static func open(_ args: JSON, folder: String?, in spot: Server.Spot?, on server: Server) throws -> any Block
}
let builtInBlocks: [any BuiltInBlock.Type] = [Pane.self]
func builtInBlock(_ type: String?) -> (any BuiltInBlock.Type)? { builtInBlocks.first { $0.contract.type == type } }

/// What an event is about. One that can be attached to has events both as a pane
/// and as a block.
enum Topic: String, Codable { case pane, terminal, other }

/// What has happened, by number, so that one who was away can be told of it.
/// Only as much is kept as is told at once without filling a connection.
struct Journal {
    private(set) var name = UUID().uuidString
    private(set) var last: UInt64 = 0
    private var kept: [(number: UInt64, event: Data, topic: Topic)] = []
    private var size = 0
    private static let most = 512 << 10

    /// What asks an app to do something now would be wrong later.
    static func keeps(_ e: Cx.Event) -> Bool {
        switch e.event {
        case .act: e.change != nil
        case .show, .focus, .browse, .connection, .output, .work, .asked: false
        default: true
        }
    }

    mutating func next() -> UInt64 { last += 1; return last }
    mutating func add(_ d: Data, _ number: UInt64, _ topic: Topic) {
        kept.append((number, d, topic))
        size += d.count
        var gone = 0
        while size > Self.most, gone < kept.count { size -= kept[gone].event.count; gone += 1 }
        if gone > 0 { kept.removeFirst(gone) }
    }

    // MARK: From one server to the next

    /// What the next one goes on with. After a restart of the machine every
    /// program is another one, and so is the journal.
    private struct Left: Codable {
        struct Event: Codable { var number: UInt64, event: Data, topic: Topic }
        var boot: String, name: String, last: UInt64, events: [Event], blocks: [String]
    }
    private static let path = (CxSocket.path as NSString).deletingPathExtension + "-journal.json"
    private static let startPath = (CxSocket.path as NSString).deletingPathExtension + "-boot.json"
    /// Whether the machine has started anew since the last server did. Not when
    /// that can't be told: what ended meanwhile may have been ended on purpose.
    static func machineRestarted() -> Bool {
        let was = Disk.shared.contents(startPath).flatMap { try? JSONDecoder().decode([String].self, from: $0) }?.first
        guard !boot.isEmpty, was != boot else { return false }
        Disk.shared.write(startPath, json: [boot])
        return was != nil
    }
    /// Changes with each start of the machine.
    private static let boot: String = {
        // Tests can't restart it.
        if let b = ProcessInfo.processInfo.environment["CX_BOOT"] { return b }
        #if canImport(Darwin)
        var n = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &n, nil, 0) == 0, n > 1 else { return "" }
        var b = [UInt8](repeating: 0, count: n)
        guard sysctlbyname("kern.bootsessionuuid", &b, &n, nil, 0) == 0 else { return "" }
        return String(decoding: b.prefix { $0 != 0 }, as: UTF8.self)
        #else
        return ((try? String(contentsOfFile: "/proc/sys/kernel/random/boot_id", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #endif
    }()
    func leave(blocks: [String]) {
        guard !Self.boot.isEmpty else { return }
        Disk.shared.write(Self.path, json: Left(boot: Self.boot, name: name, last: last,
                                                events: kept.map { .init(number: $0.number, event: $0.event, topic: $0.topic) }, blocks: blocks))
    }
    /// Gives the blocks there were. What was left is read once: a server that
    /// ends without a word has more to tell than is in there.
    mutating func takeOver() -> [String] {
        guard let d = Disk.shared.contents(Self.path) else { return [] }
        Disk.shared.remove(Self.path)
        Disk.shared.flush()
        guard let l = try? JSONDecoder().decode(Left.self, from: d), l.boot == Self.boot else { return [] }
        name = l.name
        last = l.last
        for e in l.events { add(e.event, e.number, e.topic) }
        return l.blocks
    }

    /// Nil when some of it is forgotten, or was another server's.
    func since(_ number: UInt64, in journal: String?, of topics: Set<Topic>) -> [Data]? {
        guard journal == name, number <= last, number == last || kept.first.map({ $0.number <= number + 1 }) == true else { return nil }
        return kept.filter { $0.number > number && topics.contains($0.topic) }.map(\.event)
    }
}
