import AppKit
import CryptoKit

/// How pages looked when they were last seen, for where one is chosen. Only those of
/// this Mac's own servers and its documents: a page of the web can have on it what
/// only shows once somebody has signed in.
@MainActor enum PagePictures {
    static let folder = InstanceState.supportDirectory.appendingPathComponent("pages", isDirectory: true)
    static let size = CGSize(width: 640, height: 400)
    private static var loaded: [String: NSImage] = [:]

    /// The same for all that one server shows, and for one document.
    static func key(_ address: String) -> String? {
        if address.hasPrefix("/") { return address }
        guard let c = URLComponents(string: address), let h = c.host, ["localhost", "127.0.0.1", "[::1]"].contains(h) || h.hasSuffix(".localhost") else { return nil }
        return "\(c.scheme ?? "http")://\(h):\(c.port ?? 80)"
    }
    private static func file(_ key: String) -> URL { folder.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg") }

    static func image(for address: String) -> NSImage? {
        guard let k = key(address) else { return nil }
        if let i = loaded[k] { return i }
        guard let i = NSImage(contentsOf: file(k)), i.isValid else { return nil }
        loaded[k] = i
        return i
    }
    /// The top of it, as wide as it was.
    static func keep(_ image: NSImage, for address: String) {
        guard let k = key(address), image.size.width > 100, image.size.height > 60,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.white.setFill()
        CGRect(origin: .zero, size: size).fill()
        let by = size.width / image.size.width, h = image.size.height * by
        image.draw(in: CGRect(x: 0, y: size.height - h, width: size.width, height: h))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return }
        let small = NSImage(size: size)
        small.addRepresentation(rep)
        loaded[k] = small
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: file(k), options: .atomic)
        sweep()
    }
    static func forget(_ addresses: [String]) {
        for k in addresses.compactMap(key) { loaded[k] = nil; try? FileManager.default.removeItem(at: file(k)) }
    }
    private static var swept = false
    /// What nobody has gone back to in a month.
    private static func sweep() {
        guard !swept else { return }
        swept = true
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where f.pathExtension == "jpg" {
            if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d.timeIntervalSinceNow < -30 * 86_400 { try? FileManager.default.removeItem(at: f) }
        }
    }
}
