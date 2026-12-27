import CxSys
import Foundation

/// What an administrator has turned off on this machine, in a file only they
/// can write. One that is there and can't be read, or that someone else could
/// have written, turns everything here off.
public struct Policy: Codable, Sendable {
    public enum Feature: String, CaseIterable, Sendable { case tailscale, files, ports, mcp, pairing, plugins, sharing }
    public var managedBy: String?
    public var off: [String]?
    /// Why what the file says doesn't count.
    private var problem: String?

    enum CodingKeys: String, CodingKey { case managedBy = "managed_by", off }

    public static var path: String {
        #if os(macOS)
        "/Library/Application Support/ContermX/policy.json"
        #else
        "/etc/conterm-x/policy.json"
        #endif
    }
    public static let current = read(path)

    /// `owner` is who may have written it.
    public static func read(_ path: String, owner: uid_t = 0) -> Policy {
        guard access(path, F_OK) == 0 else { return Policy() }
        func useless(_ why: String) -> Policy {
            var p = Policy(off: Feature.allCases.map(\.rawValue))
            p.problem = why
            return p
        }
        // Whoever can write to its folder can put another in its place.
        for p in [path, (path as NSString).deletingLastPathComponent] {
            var s = stat()
            guard stat(p, &s) == 0 else { return useless("\(p) can't be read") }
            guard s.st_uid == owner, s.st_mode & 0o022 == 0 else {
                return useless("\(p) can be written by others than \(owner == 0 ? "root" : "its owner")")
            }
        }
        guard let d = FileManager.default.contents(atPath: path), let p = try? JSONDecoder().decode(Policy.self, from: d) else {
            return useless("\(path) can't be read")
        }
        return p
    }
    public init(managedBy: String? = nil, off: [String]? = nil) { self.managedBy = managedBy; self.off = off }
    public func forbids(_ f: Feature) -> Bool { off?.contains(f.rawValue) ?? false }
    public func refusal(_ f: Feature) -> String? {
        guard forbids(f) else { return nil }
        return "\(f.rawValue): turned off on this machine" + (problem.map { ", because \($0)" } ?? " by \(managedBy ?? "its administrator")")
    }
}
