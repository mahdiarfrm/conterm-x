import CxCore
import Foundation

/// What was dropped or pasted into a session from another device lies here, in
/// a folder for each drop. Nobody asks for it again once the program it was
/// for has read it, so it goes after a month in which nothing in it changed.
enum Uploads {
    private static let life = Double(ProcessInfo.processInfo.environment["CX_KEEP_UPLOADS"] ?? "") ?? 30 * 86400

    /// Off the main queue: a folder can hold any number of files.
    static func clean(home: String = CxTools.basicEnvironment()["HOME"] ?? NSHomeDirectory()) {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default, all = home + "/.cache/conterm-x/uploads"
            let before = Date(timeIntervalSinceNow: -life)
            for name in (try? fm.contentsOfDirectory(atPath: all)) ?? [] where isDrop(name) {
                let folder = all + "/" + name
                guard isOld(folder, before) else { continue }
                do { try fm.removeItem(atPath: folder); log("removed the upload \(name), unchanged for a month") }
                catch { log("cannot remove the upload \(name): \(error)") }
            }
        }
    }

    /// The Mac names a folder with eight hex digits, the iPhone with a UUID.
    /// What someone put here by another name is theirs.
    private static func isDrop(_ name: String) -> Bool {
        UUID(uuidString: name) != nil || name.utf8.count == 8 && name.allSatisfy(\.isHexDigit)
    }

    /// Copying keeps a file's date, so what counts is when its entry changed.
    /// One that can't be looked at stays.
    private static func isOld(_ folder: String, _ before: Date) -> Bool {
        var top = stat()
        guard lstat(folder, &top) == 0, top.st_mode & S_IFMT == S_IFDIR, let inside = FileManager.default.enumerator(atPath: folder) else { return false }
        if newer(top, before) { return false }
        for case let path as String in inside {
            var s = stat()
            guard lstat(folder + "/" + path, &s) == 0, !newer(s, before) else { return false }
        }
        return true
    }
    private static func newer(_ s: stat, _ date: Date) -> Bool {
        #if os(macOS)
        let changed = max(s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec)
        #else
        let changed = max(s.st_mtim.tv_sec, s.st_ctim.tv_sec)
        #endif
        return Double(changed) > date.timeIntervalSince1970
    }
}
