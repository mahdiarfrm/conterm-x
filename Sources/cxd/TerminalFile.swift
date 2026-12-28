import CxCore
import Foundation

/// The user's own `terminal.lua`, which says what shell a new terminal gets.
/// Without one, and as long as theirs can't be used, it is the login shell:
/// a mistake in a file must not leave anybody without a terminal.
final class TerminalFile {
    static let shared = TerminalFile()
    static let type = BlockContract.terminal.type

    private(set) var program = BlockHost.Program(command: nil, folder: nil, env: nil)
    private struct Stamp: Equatable { var path: String, inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int }
    private var known: Stamp?
    private var waiting: [() -> Void] = []

    private static func stamp() -> Stamp? {
        let path = BlockFiles.own(type)
        var s = stat()
        guard stat(path, &s) == 0 else { return nil }
        #if os(Linux)
        let t = s.st_mtim
        #else
        let t = s.st_mtimespec
        #endif
        return .init(path: path, inode: UInt64(s.st_ino), size: Int64(s.st_size), seconds: Int(t.tv_sec), nanoseconds: Int(t.tv_nsec))
    }

    /// Whether the file is as it was when it was last read. There is hardly ever
    /// one, and then this is all that it costs.
    var isCurrent: Bool { waiting.isEmpty && Self.stamp() == known }

    /// Reads it, and goes on once that is done.
    func read(then go: @escaping () -> Void) {
        waiting.append(go)
        guard waiting.count == 1 else { return }
        guard let now = Self.stamp() else { return finish(nil, nil) }
        FileBlock.inspect(path: now.path, patience: 3) { [self] r in
            switch r {
            case .failure(let e): finish(now, nil, "\(e)")
            case .success(let said): finish(now, said.declares)
            }
        }
    }

    private func finish(_ stamp: Stamp?, _ p: BlockHost.Program?, _ why: String? = nil) {
        known = stamp
        program = p ?? .init(command: nil, folder: nil, env: nil)
        if let why { log("\(BlockFiles.own(Self.type)): \(why)") }
        let all = waiting
        waiting = []
        all.forEach { $0() }
    }
}
