import AppKit

/// Bitmap-to-path plumbing shared by the drop handler and the paste
/// clipboard callback: both resolve "image data without a backing
/// file" to a shell-quoted PNG path an agent (Claude Code, opencode)
/// can read verbatim.
@MainActor
enum ImagePaste {
    /// Single-quote-wrap a path for POSIX shells; safe for spaces,
    /// `$`, backticks, glob chars. Embedded `'` becomes `'\''`.
    static func shellQuote(_ s: String) -> String {
        if s.range(of: #"[^A-Za-z0-9_/.\-]"#, options: .regularExpression) == nil {
            return s
        }
        return "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Bitmap data on `pb` (png preferred, tiff converted) written into
    /// the Conterm X cache as a PNG; returns the absolute path. Filenames
    /// are timestamped so a quick succession doesn't collide.
    static func materializePNG(from pb: NSPasteboard, prefix: String) -> String? {
        let png: Data?
        if let data = pb.data(forType: .png) {
            png = data
        } else if let tiff = pb.data(forType: .tiff),
                  let rep = NSBitmapImageRep(data: tiff) {
            png = rep.representation(using: .png, properties: [:])
        } else {
            png = nil
        }
        guard let png else { return nil }
        let base = FileManager.default.urls(for: .cachesDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("conterm/dnd",
                                              isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let url = dir.appendingPathComponent("\(prefix)-\(stamp).png")
        do {
            try png.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }
}
