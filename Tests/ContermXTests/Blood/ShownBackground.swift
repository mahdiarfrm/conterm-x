@testable import ContermX

/// What the terminal's ground is by the config in place, as 0xRRGGBB.
@MainActor func shownBackground() throws -> UInt32 { Ghostty.App.config(path: UserConfigStore.path).colors.ground }
