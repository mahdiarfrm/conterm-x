import AppKit
import CxCore
import UniformTypeIdentifiers

/// Files on the pasteboard, of a drag or of a copy, and the machine they are on.
struct Cargo: Codable, Equatable {
    /// Nil for this Mac.
    var host: String?
    var paths: [String]

    /// Beside what other apps read. They know nothing of other machines.
    static let type = NSPasteboard.PasteboardType("com.conterm.files")
    static let types: [NSPasteboard.PasteboardType] = [type, .fileURL, .png, .tiff]

    /// In lots with no name in one twice, as each goes into a folder. `A` and `a`
    /// are the same to most disks of a Mac.
    var lots: [Cargo] {
        var out: [Cargo] = [], names: [Set<String>] = []
        for p in paths {
            let name = (p as NSString).lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
            if let i = names.firstIndex(where: { !$0.contains(name) }) { out[i].paths.append(p); names[i].insert(name) }
            else { out.append(.init(host: host, paths: [p])); names.append([name]) }
        }
        return out
    }

    static func isIn(_ pb: NSPasteboard) -> Bool { pb.availableType(from: types) != nil }

    /// `pictures`: whether one that is no file is made to be one, which nobody
    /// needs before it is dropped.
    @MainActor static func read(_ pb: NSPasteboard, pictures: Bool = true) -> Cargo? {
        let own = (pb.pasteboardItems ?? []).compactMap { $0.data(forType: type).flatMap { try? JSONDecoder().decode(Cargo.self, from: $0) } }
        // One drag is of one machine.
        if let first = own.first {
            let paths = own.filter { $0.host == first.host }.flatMap(\.paths).filter { $0.hasPrefix("/") }
            // Any app can write this, and `cx` gets the name as an argument.
            guard !paths.isEmpty, first.host.map({ !$0.isEmpty && !$0.hasPrefix("-") }) ?? true else { return nil }
            return Cargo(host: first.host, paths: paths)
        }
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty { return Cargo(paths: urls.map(\.path)) }
        return pictures ? ImagePaste.materializePNG(from: pb, prefix: "drop").map { Cargo(paths: [$0]) } : nil
    }

    /// What stands for one file: of this Mac the file itself, of another machine
    /// the promise to fetch it.
    @MainActor static func writer(_ path: String, isFolder: Bool, on host: String?) -> any NSPasteboardWriting {
        let cargo = Cargo(host: host, paths: [path])
        guard host != nil else {
            let item = NSPasteboardItem()
            item.setString(URL(fileURLWithPath: path, isDirectory: isFolder).absoluteString, forType: .fileURL)
            if let d = try? JSONEncoder().encode(cargo) { item.setData(d, forType: type) }
            return item
        }
        let kind = isFolder ? UTType.folder : UTType(filenameExtension: (path as NSString).pathExtension) ?? .data
        let p = FarPromise(fileType: kind.identifier, delegate: FarPromises.shared)
        p.cargo = cargo
        return p
    }

    /// For ⌘C: the files where they are of this Mac, and their paths as text.
    @MainActor static func copy(_ rows: [(path: String, isFolder: Bool)], on host: String?, to pb: NSPasteboard = .general) {
        let items = rows.map { r in
            let item = NSPasteboardItem()
            if host == nil { item.setString(URL(fileURLWithPath: r.path, isDirectory: r.isFolder).absoluteString, forType: .fileURL) }
            if let d = try? JSONEncoder().encode(Cargo(host: host, paths: [r.path])) { item.setData(d, forType: type) }
            item.setString(r.path, forType: .string)
            return item
        }
        pb.clearContents()
        pb.writeObjects(items)
    }
}

/// A file of another machine on its way out of the app: who takes it, the
/// Finder for example, says where it is to go once it is dropped.
private final class FarPromise: NSFilePromiseProvider {
    var cargo: Cargo?
    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [Cargo.type] + super.writableTypes(for: pasteboard)
    }
    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == Cargo.type ? cargo.flatMap { try? JSONEncoder().encode($0) } : super.pasteboardPropertyList(forType: type)
    }
}

/// Lives as long as the app: the list a file was dragged from may be gone
/// before it has arrived.
private final class FarPromises: NSObject, NSFilePromiseProviderDelegate {
    @MainActor static let shared = FarPromises()
    private let queue = OperationQueue()

    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        // It is another machine that says so.
        let name = ((p as? FarPromise)?.cargo?.paths.first as NSString?)?.lastPathComponent ?? ""
        return ["", ".", "..", "/"].contains(name) ? "file" : name.replacingOccurrences(of: ":", with: "-")
    }
    func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { queue }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let cargo = (p as? FarPromise)?.cargo else { return completionHandler(CocoaError(.fileWriteUnknown)) }
        nonisolated(unsafe) let done = completionHandler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                FarFiles.carry(cargo, to: nil) { r in
                    do {
                        guard let path = try r.get().first else { throw CocoaError(.fileNoSuchFile) }
                        // Fails where something is by now, and replaces nothing.
                        try FileManager.default.moveItem(at: URL(fileURLWithPath: path), to: url)
                        try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
                        done(nil)
                    } catch let e as CxSocket.Failure where e.description == FarFiles.stopped { done(CocoaError(.userCancelled)) } catch { done(error) }
                }
            }
        }
    }
}
