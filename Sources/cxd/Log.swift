import CxCore
import Foundation

func log(_ s: String) {
    CxSocket.complain(Data("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".utf8))
}

/// Keeps the file that the server and the programs of its blocks write to from
/// growing without an end.
enum LogFile {
    private static let most = ProcessInfo.processInfo.environment["CX_LOG_SIZE"].flatMap(Int.init) ?? 4 << 20

    /// Cuts it down to its last quarter once it is too large. Nil descriptors
    /// and what is no file, such as the journal of systemd, are left alone.
    static func trim(_ fd: Int32 = STDERR_FILENO, most: Int = most) {
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, Int(s.st_size) > most else { return }
        // It is open for writing only, so what is kept has to be read by name.
        guard let path = path(fd), let h = FileHandle(forReadingAtPath: path) else { return }
        defer { try? h.close() }
        // Others hold it open too, and go on after its new end only if they append.
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, flags & O_APPEND != 0 || fcntl(fd, F_SETFL, flags | O_APPEND) == 0 else { return }
        guard (try? h.seek(toOffset: UInt64(s.st_size) - UInt64(most / 4))) != nil, let kept = try? h.readToEnd() else { return }
        let whole = kept.firstIndex(of: 0x0A).map { kept[kept.index(after: $0)...] } ?? kept[...]
        guard ftruncate(fd, 0) == 0 else { return }
        _ = CxSocket.writeAll(fd, Data(whole))
    }

    private static func path(_ fd: Int32) -> String? {
        #if os(macOS)
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(fd, F_GETPATH, &buf) == 0 ? String(cString: buf) : nil
        #else
        return try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\(fd)")
        #endif
    }
}
