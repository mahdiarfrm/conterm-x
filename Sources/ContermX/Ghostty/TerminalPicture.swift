import AppKit
import IOSurface

enum TerminalPicture {
    /// What a terminal last drew.
    static func surface(of layer: CALayer?) -> IOSurfaceRef? {
        guard let layer else { return nil }
        if let c = layer.contents {
            let cf = c as CFTypeRef
            if CFGetTypeID(cf) == IOSurfaceGetTypeID() {
                return unsafeDowncast(cf, to: IOSurfaceRef.self)
            }
        }
        for sub in layer.sublayers ?? [] {
            if let s = surface(of: sub) { return s }
        }
        return nil
    }
}
