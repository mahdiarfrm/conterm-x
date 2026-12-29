import CBloodPane
import QuartzCore

/// What the library draws a pane into. Its frames go to the screen without passing through here, so
/// a picture of it is drawn anew.
final class PaneLayer: CAMetalLayer {
    /// 0 without a pane, or before its first frame.
    nonisolated(unsafe) var pane: UInt64 = 0

    /// What the pane shows, as BGRA with its colours multiplied by alpha.
    @MainActor
    func picture() -> IOSurfaceRef? {
        guard pane != 0 else { return nil }
        let size = cbp_pixels(pane, nil, 0), width = Int(size >> 32), height = Int(size & 0xffff_ffff)
        guard width > 0, height > 0 else { return nil }
        let line = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        guard let surface = IOSurfaceCreate([
            kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4,
            kIOSurfaceBytesPerRow: line, kIOSurfacePixelFormat: 0x4247_5241 as UInt32,   // BGRA
        ] as CFDictionary) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard cbp_pixels(pane, &pixels, pixels.count) == UInt64(pixels.count) else { return nil }
        IOSurfaceLock(surface, [], nil)
        defer { IOSurfaceUnlock(surface, [], nil) }
        let base = IOSurfaceGetBaseAddress(surface)
        pixels.withUnsafeBytes { from in
            for y in 0..<height { memcpy(base + y * line, from.baseAddress! + y * width * 4, width * 4) }
        }
        return surface
    }
}

@MainActor
enum TerminalPicture {
    /// What a terminal shows.
    static func surface(of layer: CALayer?) -> IOSurfaceRef? { (layer as? PaneLayer)?.picture() }
}
