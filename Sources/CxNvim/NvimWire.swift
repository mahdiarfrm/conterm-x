import Foundation

/// What goes over the connection to Neovim: MessagePack-RPC.
public enum NvimWire {
    /// Asks for an answer with that number.
    public static func call(_ number: Int, _ method: String, _ arguments: [NvimValue]) -> Data {
        var d = Data()
        MessagePack.encode(.list([0, .integer(number), .text(method), .list(arguments)]), into: &d)
        return d
    }
    /// Wants no answer, not even about a mistake.
    public static func tell(_ method: String, _ arguments: [NvimValue]) -> Data {
        var d = Data()
        MessagePack.encode(.list([2, .text(method), .list(arguments)]), into: &d)
        return d
    }

    public enum Said: Sendable {
        case answer(Int, Result<NvimValue, NvimFailure>)
        case events([NvimEvent])
        /// A script in Neovim says something to who is connected.
        case notice(String, [NvimValue])
        /// The same, and it waits for an answer.
        case question(Int, String, [NvimValue])
    }

    /// Reads what Neovim says.
    public struct Reader {
        private var parser = MessagePack.Parser()
        public init() {}
        /// Throws when it isn't Neovim that speaks.
        public mutating func push(_ d: Data) throws -> [Said] {
            parser.push(d)
            var out: [Said] = []
            while let v = try parser.next() {
                switch v[0].integer {
                case 0: out.append(.question(v[1].integer ?? 0, v[2].text ?? "", v[3].list))
                case 1:
                    let why = v[2]
                    out.append(.answer(v[1].integer ?? 0, why == .null ? .success(v[3]) : .failure(.init(why[1].text ?? why.text ?? "it failed"))))
                case 2 where v[1].text == "redraw":
                    var events: [NvimEvent] = []
                    for e in v[2].list { NvimEvent.read(e) { events.append($0) } }
                    if case .events(let before)? = out.last { out[out.count - 1] = .events(before + events) } else { out.append(.events(events)) }
                case 2: out.append(.notice(v[1].text ?? "", v[2].list))
                default: throw NvimFailure("that is no Neovim")
                }
            }
            return out
        }
    }
    public static func answer(_ number: Int, _ v: NvimValue) -> Data {
        var d = Data()
        MessagePack.encode(.list([1, .integer(number), .null, v]), into: &d)
        return d
    }
}

public struct NvimFailure: Error, Sendable, CustomStringConvertible {
    public var description: String
    public init(_ s: String) { description = s }
}
