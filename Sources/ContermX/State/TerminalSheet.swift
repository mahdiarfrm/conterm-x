import AppKit

/// How much of the blurred desktop shows through the terminal.
@MainActor
final class TerminalSheet: ObservableObject {
    static let shared = TerminalSheet()

    /// The share of what is behind that the terminal's own background covers.
    /// Any less, and colors of the default palettes drop under 4.5:1 with the
    /// worst window behind (`DefaultColorsTests`).
    nonisolated static func cover(light: Bool) -> Double { light ? 0.82 : 0.70 }
    /// The brightest the dark material gets behind an active window, and the
    /// darkest the light one gets. Measured over plain white and plain black.
    nonisolated static let brightestDark = 0.37, darkestLight = 0.81

    /// The user's config sets an opacity, which goes over the default one.
    @Published private(set) var hasOwnOpacity = false

    func refresh() {
        let own = Self.isSet(inConfig: InstanceState.configPath("config"))
        if own != hasOwnOpacity { hasOwnOpacity = own }
    }

    nonisolated static func isSet(inConfig path: String) -> Bool {
        TerminalColors.sets(["background-opacity"], inConfig: path)
    }

    /// Solid when that is chosen, when macOS reduces transparency, and when
    /// the colors don't suit the window's material: black text over a light
    /// blur is readable only while the terminal is light too.
    nonisolated static func opacity(of colors: TerminalColors, light: Bool, isSolid: Bool) -> Double {
        isSolid || colors.isLight != light ? 1 : cover(light: light)
    }

    /// The same, as things are set now.
    nonisolated static func currentOpacity(of colors: TerminalColors) -> Double {
        let ud = InstanceState.defaults
        let isSolid = ud.bool(forKey: "conterm.opaquePanes") || ud.string(forKey: "conterm.glassMode") == Preferences.GlassMode.solid.rawValue
            || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        return opacity(of: colors, light: ud.bool(forKey: "conterm.lightGlass"), isSolid: isSolid)
    }
}
