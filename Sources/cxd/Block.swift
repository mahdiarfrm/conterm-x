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
    var isShown: Bool { terminal?.client != nil }
    /// What a layout calls it. What can be attached to needs no name there: any
    /// terminal can show it.
    var placedType: String? { contract.isAttachable ? nil : contract.type }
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
enum Topic { case pane, terminal, other }

/// What has happened, by number, so that one who was away can be told of it.
/// Only as much is kept as is told at once without filling a connection.
struct Journal {
    let name = UUID().uuidString
    private(set) var last: UInt64 = 0
    private var kept: [(number: UInt64, event: Data, topic: Topic)] = []
    private var size = 0
    private static let most = 512 << 10

    /// What asks an app to do something now would be wrong later.
    static func keeps(_ e: Cx.Event) -> Bool {
        switch e.event {
        case .act: e.change != nil
        case .show, .focus, .browse, .connection, .output: false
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

    /// Nil when some of it is forgotten, or was another server's.
    func since(_ number: UInt64, in journal: String?, of topics: Set<Topic>) -> [Data]? {
        guard journal == name, number <= last, number == last || kept.first.map({ $0.number <= number + 1 }) == true else { return nil }
        return kept.filter { $0.number > number && topics.contains($0.topic) }.map(\.event)
    }
}
