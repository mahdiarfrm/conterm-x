import GhosttyKit
import Testing
@testable import ContermX

/// What the terminal's ground is by the config in place, as 0xRRGGBB.
@MainActor func shownBackground() throws -> UInt32 {
    Ghostty.initializeOnce()
    let cfg = try #require(ghostty_config_new())
    defer { ghostty_config_free(cfg) }
    Ghostty.App.loadContermConfig(cfg, path: UserConfigStore.path)
    ghostty_config_finalize(cfg)
    var color = ghostty_config_color_s()
    #expect("background".withCString { ghostty_config_get(cfg, &color, $0, UInt(strlen($0))) })
    return UInt32(color.r) << 16 | UInt32(color.g) << 8 | UInt32(color.b)
}
