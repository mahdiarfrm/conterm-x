import CxCore
import CxSys
import Foundation

/// A program that runs, as it was started.
struct Program {
    let pid: pid_t
    let words: [String]
    let folder: String

    init?(_ pid: pid_t) {
        var size = 1 << 17
        var all = [CChar](repeating: 0, count: size), at = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard cx_program(pid, &all, &size, &at, at.count) == 0 else { return nil }
        self.pid = pid
        words = all[..<size].split(separator: 0, omittingEmptySubsequences: false).dropLast().map { String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }
        folder = String(cString: at)
    }

    /// Those that share a terminal's foreground, the oldest first.
    static func all(in group: pid_t) -> [Program] {
        var pids = [pid_t](repeating: 0, count: 64)
        let n = cx_group(group, &pids, Int32(pids.count))
        return pids.prefix(Int(n)).sorted().compactMap(Program.init)
    }

    /// Where it leads, if it is an `ssh` that shows another machine in the
    /// terminal. Unlike the line that was typed, this knows what an alias or a
    /// script is. One with a command counts if it leads the group: others are
    /// what `git` and the like talk through.
    func way(in group: pid_t) -> SSHDial? {
        guard var d = SSHDial(words), d.hasShell, d.command.isEmpty || pid == group else { return nil }
        if let key = d.identity, !key.hasPrefix("/"), !key.hasPrefix("~"), !key.hasPrefix("%") { d.identity = (folder as NSString).appendingPathComponent(key) }
        return d
    }
}
