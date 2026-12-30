import Foundation

/// Whether something is typed at a program's prompt that wasn't sent yet, as far
/// as the keys tell. Sent text would become a part of it, so what is in doubt
/// counts as typed.
public struct TypedLine: Sendable {
    private var keys = TerminalInput()
    private var length = 0
    public init() {}
    public var isEmpty: Bool { length == 0 }

    public mutating func typed(_ d: Data) {
        for e in keys.push(d) + (keys.isWaiting ? keys.settle() : []) {
            switch e {
            case .paste(let s): length += s.count
            case .click, .wheel: break
            case .key(let k):
                switch k {
                case "enter", "ctrl-c", "ctrl-u", "ctrl-d": length = 0
                case "backspace": length = max(0, length - 1)
                // What was sent before comes back.
                case "up", "ctrl-p", "ctrl-r", "ctrl-y": length = max(1, length)
                case "space", "shift-enter", "alt-enter", "ctrl-j": length += 1
                default: if k.count == 1 { length += 1 }
                }
            }
        }
    }
    public mutating func forget() { self = .init() }
}
