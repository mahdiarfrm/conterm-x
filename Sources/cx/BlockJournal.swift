import CxCore
import Foundation

/// What the blocks of a type keep together: a file with an entry in each line,
/// which is only ever added to. Several can be open at once, on the screens of
/// several devices and in panes of agents, and none of them has the file: who
/// wants to add reads what the others have added first.
final class BlockJournal {
    let folder: String
    private var path: String { folder + "/journal.jsonl" }
    /// Where each entry begins, as far as the file is known.
    private var starts: [Int] = []
    private var end = 0
    private static let most = 256 << 10

    init(type: String, name: String) throws { folder = try Self.folder(in: Self.all(of: type), for: name) }

    private static func all(of type: String) -> String { (CxSocket.path as NSString).deletingPathExtension + "-kept/" + type }
    /// Those with something in them.
    static func names(of type: String) -> [String] {
        let all = all(of: type), files = FileManager.default
        return ((try? files.contentsOfDirectory(atPath: all)) ?? []).sorted().compactMap { f in
            guard ((try? files.attributesOfItem(atPath: all + "/" + f + "/journal.jsonl"))?[.size] as? NSNumber)?.intValue ?? 0 > 0 else { return nil }
            return try? String(contentsOfFile: all + "/" + f + "/name", encoding: .utf8)
        }
    }

    /// A name can be anything, a path most often. The folder is called after its
    /// end, for who looks for it, and by a number made from all of it.
    private static func folder(in all: String, for name: String) throws -> String {
        let word = String((name as NSString).lastPathComponent.unicodeScalars.map { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil) ? Character($0) : "-" }.prefix(40))
        let number = name.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let folder = all + "/" + word + "-" + String(number, radix: 36)
        let said = folder + "/name"
        if let was = try? String(contentsOfFile: said, encoding: .utf8) {
            guard was == name else { throw LuaFailure(text: "\(folder) is of “\(was)”") }
            return folder
        }
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(name.utf8).write(to: URL(fileURLWithPath: said), options: .atomic)
        } catch { throw LuaFailure(text: "nothing can be kept in \(folder): \(error.localizedDescription)") }
        return folder
    }

    private func opened<T>(_ body: (Int32) throws -> T) throws -> T {
        let fd = open(path, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LuaFailure(text: "cannot open \(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        return try body(fd)
    }

    private static func read(_ fd: Int32, from: Int) throws -> Data {
        var out = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = pread(fd, &buf, buf.count, off_t(from + out.count))
            if n < 0, errno == EINTR { continue }
            guard n >= 0 else { throw LuaFailure(text: "cannot read what is kept: \(String(cString: strerror(errno)))") }
            if n == 0 { return out }
            out.append(contentsOf: buf[0..<n])
        }
    }

    /// Learns where the entries begin that came since. What has no end yet is
    /// still being written, or was cut off.
    private func learn(_ fd: Int32) throws -> Data {
        var s = stat()
        // Somebody has put another file there.
        if fstat(fd, &s) == 0, Int(s.st_size) < end { starts = []; end = 0 }
        let new = try Self.read(fd, from: end)
        var at = new.startIndex
        while let e = new[at...].firstIndex(of: 0x0A) {
            starts.append(end + at - new.startIndex)
            at = e + 1
        }
        end += at - new.startIndex
        return new[at...]
    }

    func read(after: Int) throws -> (entries: [JSON], last: Int) {
        // It is asked for all the time, and most often there is nothing new.
        var s = stat()
        if after == starts.count, stat(path, &s) == 0, Int(s.st_size) == end { return ([], after) }
        return try opened { fd in
            _ = try learn(fd)
            guard after >= 0, after < starts.count else { return ([], starts.count) }
            let all = try Self.read(fd, from: starts[after]).prefix(end - starts[after])
            // One that can't be read is there all the same: the others keep
            // their numbers.
            return (all.split(separator: 0x0A, omittingEmptySubsequences: false).prefix(starts.count - after).map {
                (try? JSONDecoder().decode(JSON.self, from: $0)) ?? .object([:])
            }, starts.count)
        }
    }

    /// The number of the entry, or nil if there is one that wasn't seen.
    func add(_ entry: JSON, seen: Int?) throws -> Int? {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try e.encode(entry)
        guard line.count <= Self.most else { throw LuaFailure(text: "that is too much to keep in one entry") }
        line.append(0x0A)
        return try opened { fd in
            while flock(fd, LOCK_EX) != 0 { guard errno == EINTR else { throw LuaFailure(text: "cannot lock \(path)") } }
            // Closing it lets go of it.
            let cut = try learn(fd)
            if let seen, seen != starts.count { return nil }
            // Whoever began that is gone: it must not become a part of this one.
            if !cut.isEmpty { line.insert(0x0A, at: 0) }
            guard CxSocket.writeAll(fd, line) else { throw LuaFailure(text: "cannot write \(path): \(String(cString: strerror(errno)))") }
            fsync(fd)
            _ = try learn(fd)
            return starts.count
        }
    }
}
