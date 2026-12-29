import CxSys
import Foundation

/// What a file manager does with files and folders. Nothing here replaces one
/// that is there: what would take its place gets another name, or is refused.
public enum FileWork {
    /// What went where, which is enough to take it back.
    public struct Step: Codable, Equatable, Sendable {
        /// Nil for a folder that was made.
        public var from: String?
        public var to: String
        public init(from: String?, to: String) { self.from = from; self.to = to }
    }
    /// How far it got. What is done stays done when something goes wrong after it.
    public struct Outcome: Codable, Equatable, Sendable {
        public var steps: [Step]
        public var problem: String?
        public init(steps: [Step], problem: String? = nil) { self.steps = steps; self.problem = problem }
    }

    /// One piece of work, as it is handed to the process that does it.
    public struct Order: Codable, Sendable {
        public enum Kind: String, Codable, Sendable { case copy, move, rename, folder, trash, back }
        public var what: Kind, paths: [String], to: String, steps: [Step]
        public init(_ what: Kind, paths: [String] = [], to: String = "", steps: [Step] = []) {
            self.what = what; self.paths = paths; self.to = to; self.steps = steps
        }
        public func run() -> Outcome {
            switch what {
            case .copy: put(paths, in: to, moving: false)
            case .move: put(paths, in: to, moving: true)
            case .rename: move(paths.first ?? "", to: to)
            case .folder: makeFolder(to)
            case .trash: trash(paths)
            case .back: back(steps)
            }
        }
    }

    /// Puts files and folders into a folder. One that has a name which is taken
    /// there becomes `report 2.pdf`.
    public static func put(_ paths: [String], in folder: String, moving: Bool) -> Outcome {
        each(paths) { from in
            guard try kind(of: folder) == S_IFDIR else { throw BlockFailure("\(name(folder)) is no folder") }
            let isFolder = try kind(of: from, following: false) == S_IFDIR
            if isFolder, let inside = real(from), let place = real(folder), (place + "/").hasPrefix(inside + "/") {
                throw BlockFailure("\(name(from)) can't go into itself")
            }
            // It is there already.
            if moving, real(parent(from)) == real(folder) { return nil }
            let to = try land(from, in: folder, isFolder: isFolder, moving: moving)
            if to.isLeft { throw Left(step: Step(from: from, to: to.path)) }
            return Step(from: from, to: to.path)
        }
    }

    /// Gives it that very path.
    public static func move(_ from: String, to: String) -> Outcome {
        each([from]) { from in
            guard from != to else { return nil }
            _ = try kind(of: from, following: false)
            switch cx_rename_new(from, to) {
            case 0: break
            case EXDEV:
                _ = try copy(from, into: parent(to)) { part in
                    let e = cx_rename_new(part, to)
                    guard e == 0 else { throw problem(e, to) }
                    return to
                }
                guard leave(from) else { throw Left(step: Step(from: from, to: to)) }
            case let e: throw problem(e, e == EEXIST || e == ENOENT || e == ENOTDIR ? to : from)
            }
            return Step(from: from, to: to)
        }
    }

    public static func makeFolder(_ path: String) -> Outcome {
        each([path]) { path in
            guard mkdir(path, 0o777) == 0 else { throw problem(errno, path) }
            return Step(from: nil, to: path)
        }
    }

    public static func trash(_ paths: [String]) -> Outcome {
        each(paths) { path in
            _ = try kind(of: path, following: false)
            #if os(macOS)
            guard let own = ownTrash else {
                var there: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &there)
                guard let to = there?.path else { throw BlockFailure("the Trash doesn't say where \(name(path)) is") }
                return Step(from: path, to: to)
            }
            #else
            let own = ownTrash ?? homeTrash
            #endif
            return Step(from: path, to: try discard(path, own))
        }
    }

    /// Takes steps back, the last one first.
    public static func back(_ steps: [Step]) -> Outcome {
        var out = Outcome(steps: [])
        for s in steps.reversed() {
            guard let from = s.from else { continue }
            let r = move(s.to, to: from)
            out.steps += r.steps
            guard r.problem == nil else { out.problem = r.problem; break }
            forget(s.to)
        }
        return out
    }

    // MARK: One of them

    /// It is where it should be, but also still, whole or in part, where it was.
    private struct Left: Error { let step: Step }

    private static func each(_ paths: [String], _ one: (String) throws -> Step?) -> Outcome {
        var out = Outcome(steps: [])
        for p in paths {
            do {
                guard p.hasPrefix("/") else { throw BlockFailure("\(p) is no full path") }
                if let s = try one(p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p) { out.steps.append(s) }
            } catch let e as Left {
                out.steps.append(e.step)
                out.problem = "\(name(p)) was copied, but can't be taken away from where it was"
                break
            } catch { out.problem = "\((error as? BlockFailure)?.description ?? error.localizedDescription)"; break }
        }
        return out
    }

    private static func name(_ p: String) -> String { (p as NSString).lastPathComponent }
    private static func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    private static func under(_ folder: String, _ name: String) -> String { (folder == "/" ? "" : folder) + "/" + name }
    private static func real(_ p: String) -> String? {
        guard let r = realpath(p, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }
    private static func problem(_ e: Int32, _ path: String) -> BlockFailure {
        switch e {
        case EEXIST, ENOTEMPTY: BlockFailure("there is a “\(name(path))” already")
        case ENAMETOOLONG: BlockFailure("the name is too long")
        default: BlockFailure("\(name(path)): \(String(cString: strerror(e)))")
        }
    }
    private static func kind(of path: String, following: Bool = true) throws -> mode_t {
        var s = stat()
        guard (following ? stat(path, &s) : lstat(path, &s)) == 0 else { throw problem(errno, path) }
        return s.st_mode & S_IFMT
    }

    /// The names it could have, the best first.
    private static func names(for name: String, isFolder: Bool) -> some Sequence<String> {
        let ext = isFolder ? "" : (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        return (1..<1000).lazy.map { $0 == 1 ? name : "\(stem) \($0)" + (ext.isEmpty ? "" : "." + ext) }
    }

    /// `isLeft`: the one it was made from couldn't be taken away.
    private static func land(_ from: String, in folder: String, isFolder: Bool, moving: Bool) throws -> (path: String, isLeft: Bool) {
        if moving, let to = try settle(from, as: name(from), in: folder, isFolder: isFolder) { return (to, false) }
        let to = try copy(from, into: folder) { part in
            guard let to = try settle(part, as: name(from), in: folder, isFolder: isFolder) else { throw problem(EXDEV, folder) }
            return to
        }
        return (to, moving && !leave(from))
    }
    /// Gives it the first name that is free in the folder. Nil if that is on
    /// another disk, where no renaming leads.
    private static func settle(_ path: String, as called: String, in folder: String, isFolder: Bool) throws -> String? {
        for n in names(for: called, isFolder: isFolder) {
            let to = under(folder, n)
            switch cx_rename_new(path, to) {
            case 0: return to
            case EEXIST, ENOTEMPTY: continue
            case EXDEV: return nil
            case let e: throw problem(e, [EACCES, EPERM, EROFS].contains(e) ? folder : path)
            }
        }
        throw BlockFailure("no name is free for “\(called)” in \(name(folder))")
    }
    /// Copies it into the folder, under a name of its own until all of it is
    /// there; `settle` gives it the one it keeps.
    private static func copy(_ from: String, into folder: String, _ settle: (String) throws -> String) throws -> String {
        let part = under(folder, Cx.Transfer.partName(UUID().uuidString))
        do {
            try FileManager.default.copyItem(atPath: from, toPath: part)
            return try settle(part)
        } catch { try? FileManager.default.removeItem(atPath: part); throw error }
    }
    private static func leave(_ from: String) -> Bool { (try? FileManager.default.removeItem(atPath: from)) != nil }

    // MARK: The Trash of other systems

    /// For tests, which must not fill the user's.
    private static var ownTrash: String? { ProcessInfo.processInfo.environment["CX_TRASH"].flatMap { $0.isEmpty ? nil : $0 } }
    private static var homeTrash: String {
        let e = ProcessInfo.processInfo.environment
        return (e["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? (e["HOME"] ?? NSHomeDirectory()) + "/.local/share") + "/Trash"
    }

    /// As freedesktop.org has it, for the file managers there to know: the file
    /// in `files`, and in `info` where it came from.
    private static func discard(_ path: String, _ trash: String) throws -> String {
        if let to = try discard(path, trash, called: path) { return to }
        // On its own disk, in the folder that is for this user there.
        var top = path, s = stat()
        guard lstat(path, &s) == 0 else { throw problem(errno, path) }
        let disk = s.st_dev
        while top != "/" {
            let up = parent(top)
            guard stat(up, &s) == 0, s.st_dev == disk else { break }
            top = up
        }
        let there = under(top, ".Trash-\(getuid())")
        guard let to = try discard(path, there, called: String(path.dropFirst(top == "/" ? 1 : top.count + 1))) else {
            throw BlockFailure("there is no Trash on the disk of \(name(path))")
        }
        return to
    }
    /// Nil if that is on another disk.
    private static func discard(_ path: String, _ trash: String, called: String) throws -> String? {
        for d in ["files", "info"] {
            try FileManager.default.createDirectory(atPath: trash + "/" + d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let isFolder = try kind(of: path, following: false) == S_IFDIR
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
        let text = "[Trash Info]\nPath=\(called.addingPercentEncoding(withAllowedCharacters: allowed) ?? called)\nDeletionDate=\(f.string(from: Date()))\n"
        for n in names(for: name(path), isFolder: isFolder) {
            // Who has made this one has the name.
            let info = "\(trash)/info/\(n).trashinfo", fd = open(info, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            if fd < 0 { if errno == EEXIST { continue }; throw problem(errno, trash) }
            _ = CxSocket.writeAll(fd, Data(text.utf8))
            close(fd)
            let to = "\(trash)/files/\(n)"
            switch cx_rename_new(path, to) {
            case 0: return to
            case EEXIST, ENOTEMPTY: unlink(info)
            case EXDEV: unlink(info); return nil
            case let e: unlink(info); throw problem(e, path)
            }
        }
        throw BlockFailure("no name is free for \(name(path)) in the Trash")
    }
    /// The note of one that was taken out again.
    private static func forget(_ path: String) {
        let files = parent(path), trash = parent(files)
        guard name(files) == "files", trash == ownTrash || ["Trash", ".Trash-\(getuid())"].contains(name(trash)) else { return }
        unlink("\(trash)/info/\(name(path)).trashinfo")
    }
}
