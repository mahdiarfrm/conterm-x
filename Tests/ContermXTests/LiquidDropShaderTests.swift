import Metal
import Testing
@testable import ContermX

/// The drop's shader is compiled from source at runtime, so nothing at build
/// time checks it. A source that stops compiling leaves every panel
/// on its flat fallback without any error surfacing.
struct LiquidDropShaderTests {

    @Test func sourceCompilesWithEveryEntryPoint() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let library = try device.makeLibrary(source: LiquidDropShader.source, options: nil)
        for name in ["paneVS", "paneFS", "dropVS", "dropFS"] {
            #expect(library.makeFunction(name: name) != nil, "missing \(name)")
        }
    }

    /// The shader rounds the bend to `bevel + 4` when that is wider than the
    /// corner, which shows as a second, rounder outline inside the panel's.
    @MainActor @Test(arguments: [16, 20, 26, 40] as [CGFloat])
    func theBendTurnsOnThePanelsOwnCorner(corner: CGFloat) {
        #expect(GlassPanel.bevel(corner: corner) + 4 <= corner)
        #expect(GlassPanel.bevel(corner: corner) >= 6)
    }
}
