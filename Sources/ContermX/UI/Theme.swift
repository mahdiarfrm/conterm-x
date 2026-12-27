import AppKit
import SwiftUI

/// Canonical design tokens. Spring presets are listed here once so every
/// animated transition in the app uses the same physical language.
///
/// Visual identity: **neutral liquid glass**. No saturated tints — the
/// accent is a near-white cyan that disappears into the vibrancy rather
/// than tinting it. Surfaces are translucent whites/blacks; the system
/// material does the heavy lifting.
enum Theme {
    /// A color that resolves differently in light vs dark appearance.
    /// The window's appearance follows the Glass tint (see AppView), so
    /// these flip text/accent to stay legible on light-tinted glass.
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? dark : light
        })
    }

    // Palette — neutral, low-saturation.

    /// Opaque backing for a terminal pane. Each pane is a solid tile laid
    /// on the window glass sheet — opaque so the glass shows only in the
    /// top bar + gaps, and so the streaming region never blends against the
    /// desktop. Near-black to frame the terminal cells at the rounded edge.
    static let paneTile      = Color(white: 0.04)

    /// Backdrop tint endpoints, shared by the glass-material tints and
    /// the window backdrops so the light/dark washes agree across the
    /// glass, blur, and solid modes. Alphas are applied per surface.
    static let backdropLightNS = NSColor(calibratedRed: 0.90, green: 0.92, blue: 0.96, alpha: 1)
    static let backdropDarkNS  = NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.10, alpha: 1)
    static let backdropLight   = Color(nsColor: backdropLightNS)

    /// The remote-state hue.
    static let sshAccent     = Color(red: 0.45, green: 0.85, blue: 1.0)
    /// Accent: near-white cool on dark glass, near-black cool on light
    /// glass. Stays neutral (not a saturated blue) so it doesn't tint
    /// the whole UI in light mode.
    static let accent        = dynamic(
        light: NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.16, alpha: 1.0),
        dark:  NSColor(calibratedRed: 0.92, green: 0.96, blue: 1.00, alpha: 1.0))

    static let warning       = Color(red: 1.00, green: 0.80, blue: 0.55)

    /// Black on light and white on dark, so strong; `more` with Increase Contrast.
    private static func ink(light: Double, dark: Double, more: Double) -> (Color, Color) {
        func at(_ l: Double, _ d: Double) -> Color { dynamic(light: NSColor(white: 0, alpha: l), dark: NSColor(white: 1, alpha: d)) }
        return (at(light, dark), at(more, more))
    }
    private static func pick(_ of: (Color, Color)) -> Color { Contrast.shared.isIncreased ? of.1 : of.0 }

    static var textPrimary: Color   { pick(primaryInk) }
    static var textSecondary: Color { pick(secondaryInk) }
    static var stroke: Color        { pick(strokeInk) }
    static var strokeStrong: Color  { pick(strongStrokeInk) }
    private static let primaryInk      = ink(light: 0.88, dark: 0.96, more: 1)
    private static let secondaryInk    = ink(light: 0.55, dark: 0.55, more: 0.85)
    private static let strokeInk       = ink(light: 0.10, dark: 0.08, more: 0.5)
    private static let strongStrokeInk = ink(light: 0.16, dark: 0.18, more: 0.7)

    /// Opaque bed for floating chrome (command palette, overlays) when
    /// Liquid Glass is off — a clean near-white on light (kept bright so a
    /// darkening wash on top doesn't turn it muddy grey), near-black on dark.
    static let panelBed      = dynamic(
        light: NSColor(calibratedRed: 0.975, green: 0.978, blue: 0.985, alpha: 1.0),
        dark:  NSColor(calibratedRed: 0.04, green: 0.04, blue: 0.05, alpha: 1.0))
    /// Opaque bed for a vertical-sidebar tab pill. The sidebar is a wide
    /// expanse where translucent pills over the desktop read as noise, so
    /// the pill goes opaque — near-white on light, the chrome grey on dark.
    static let tabBed        = dynamic(
        light: NSColor(calibratedWhite: 0.97, alpha: 1.0),
        dark:  NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1.0))
    /// Focused/hover row wash. Preserves the dark-mode value (white 0.08)
    /// and gives a matching dark wash in light mode.
    static var selectionFill: Color { pick(selectionInk) }
    private static let selectionInk = ink(light: 0.06, dark: 0.08, more: 0.14)
    /// Translucent recessed wash for a heavier chrome bar (the system-stats
    /// widget, the layout switcher) — a dark veil that sinks the bar a step
    /// below the glass around it. Lighter in light mode so it reads as a
    /// subtle recess instead of a muddy black slab.
    static let recessedWash  = dynamic(
        light: NSColor(white: 0.0, alpha: 0.06),
        dark:  NSColor(white: 0.0, alpha: 0.18))

    // Geometry tokens shared across the chrome. Generously rounded —
    // the chrome's shapes read as soft glass, never boxes. The window
    // corner stays moderate so the curve doesn't crowd whatever sits in
    // the corners (traffic lights, the collapse chevron).
    static let windowCorner:    CGFloat = 20
    /// The pane's corner.
    /// User-tunable (Settings ▸ Appearance ▸ Pane corner radius), clamped to a
    /// sane range.
    /// Backed by UserDefaults so every call site — SwiftUI and the AppKit tile
    /// layers — shares one value without threading a binding through all 9.
    ///
    /// Cached: `PaneBox.layout()` and the chrome's rims read this several times
    /// per relayout, which is too hot for a defaults lookup each time.
    /// `Preferences` calls `reloadPaneCorner()` when the setting changes.
    nonisolated(unsafe) private static var paneCornerCache: CGFloat?
    static var paneCorner: CGFloat {
        if let c = paneCornerCache { return c }
        let c = loadPaneCorner()
        paneCornerCache = c
        return c
    }
    /// Re-read the stored radius after the preference changes.
    static func reloadPaneCorner() { paneCornerCache = loadPaneCorner() }

    // MARK: - Chrome scale

    /// How large the chrome is drawn, as a multiple. The terminal has its own
    /// font size and is deliberately not touched by this — only the surfaces
    /// around it.
    ///
    /// Cached like `paneCorner`: `ui(_:)` is called once per text run per
    /// render, which is far too hot for a defaults lookup each time.
    nonisolated(unsafe) private static var uiScaleCache: CGFloat?
    static var uiScale: CGFloat {
        if let s = uiScaleCache { return s }
        let s = loadUIScale()
        uiScaleCache = s
        return s
    }
    static func reloadUIScale() { uiScaleCache = loadUIScale() }
    private static func loadUIScale() -> CGFloat {
        guard let v = InstanceState.defaults.object(forKey: "conterm.uiScale") as? Double
        else { return 1 }
        // Clamped hard: chrome sizes are tuned against fixed hit targets and
        // fixed bar heights, and a scale far outside this range doesn't shrink
        // the UI so much as break it.
        return CGFloat(min(max(v, 0.85), 1.25))
    }

    /// A chrome dimension at the user's scale. Every size in the chrome — font
    /// sizes, paddings, frame heights, icon sizes — routes through this, which
    /// is what makes the setting possible: there is no single view to scale,
    /// because the chrome is hundreds of hardcoded points across many files.
    ///
    /// Rounded to a half point so text doesn't land on a fractional baseline and
    /// blur, which is the usual way a naive UI scale ends up looking cheap.
    static func ui(_ size: CGFloat) -> CGFloat {
        (size * uiScale * 2).rounded() / 2
    }
    /// Pane corner radius when the user hasn't chosen one.
    static let defaultPaneCorner = Glass.paneCorner

    private static func loadPaneCorner() -> CGFloat {
        guard let v = InstanceState.defaults.object(forKey: "conterm.paneCornerRadius") as? Double
        else { return defaultPaneCorner }
        return CGFloat(min(max(v, 0), 24))
    }
    // Capsule-adjacent on a ~28 pt tab pill. Scales with the chrome: a pill at
    // 0.85 with an unscaled corner reads as a rounded rectangle, not a capsule.
    // Must clear the tallest thing the horizontal bar holds — a two-line pill
    // (title over directory) inside a group tray, which adds ui(3) of padding
    // around it. `AppView` clips the bar to this height, so anything over it is
    // shaved at both edges. Everything in that stack scales, so the headroom
    // here holds at every scale.

    /// The app's animations. With Reduce Motion what they would move is in its
    /// place at once, wherever they are used.
    enum Spring {
        static var snappy: Animation { spring(response: 0.32, damping: 0.85) }
        static var soft: Animation { spring(response: 0.45, damping: 0.78) }
        static var bouncy: Animation { spring(response: 0.50, damping: 0.62) }
        /// For a new split or tab, where all of the tab is built again under it
        /// and a longer one looks slow.
        static var crisp: Animation { spring(response: 0.22, damping: 0.88) }

        private static func spring(response: Double, damping: Double) -> Animation {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                ? .linear(duration: 0) : .spring(response: response, dampingFraction: damping)
        }
    }
}
