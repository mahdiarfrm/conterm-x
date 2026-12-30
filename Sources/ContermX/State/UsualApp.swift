import AppKit
import UniformTypeIdentifiers

/// The app that a file of this Mac is opened with. macOS goes by how the name
/// ends, and to it the `.ts` of TypeScript is a film: a player would get it, or
/// a messenger that also plays films.
@MainActor enum UsualApp {
    static func of(_ file: URL) -> URL? {
        guard let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .audiovisualContent),
              PathLink.kind(of: file.path) == .text else { return NSWorkspace.shared.urlForApplication(toOpen: file) }
        return NSWorkspace.shared.urlForApplication(toOpen: .plainText)
    }

    static func name(for file: URL) -> String? { of(file).map { FileManager.default.displayName(atPath: $0.path) } }

    @discardableResult static func open(_ file: URL) -> Bool {
        guard let app = of(file) else { return NSWorkspace.shared.open(file) }
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}
