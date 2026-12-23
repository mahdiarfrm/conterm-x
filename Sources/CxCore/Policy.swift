import Foundation

/// What an administrator has turned off on this machine, in a file only they
/// can write. One that is there and can't be read turns everything here off.
public struct Policy: Codable, Sendable {
    public enum Feature: String, CaseIterable, Sendable { case tailscale, files, ports, mcp, pairing }
    public var managedBy: String?
    public var off: [String]?

    enum CodingKeys: String, CodingKey { case managedBy = "managed_by", off }

    public static var path: String {
        #if os(macOS)
        "/Library/Application Support/ContermX/policy.json"
        #else
        "/etc/conterm-x/policy.json"
        #endif
    }
    public static let current = read(path)

    public static func read(_ path: String) -> Policy {
        guard access(path, F_OK) == 0 else { return Policy() }
        guard let d = FileManager.default.contents(atPath: path), let p = try? JSONDecoder().decode(Policy.self, from: d) else {
            return Policy(managedBy: nil, off: Feature.allCases.map(\.rawValue))
        }
        return p
    }
    public init(managedBy: String? = nil, off: [String]? = nil) { self.managedBy = managedBy; self.off = off }
    public func forbids(_ f: Feature) -> Bool { off?.contains(f.rawValue) ?? false }
    public func refusal(_ f: Feature) -> String? {
        forbids(f) ? "\(f.rawValue): turned off on this machine by \(managedBy ?? "its administrator")" : nil
    }
}
