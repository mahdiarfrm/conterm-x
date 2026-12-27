import SwiftUI

/// What a window stands on: the desktop, blurred or through glass, or a plain
/// ground. The terminal covers most of it (`TerminalSheet`); the bars and the
/// gaps between panes show it as it is.
struct WindowBackdrop: View {
    @EnvironmentObject private var prefs: Preferences
    @ObservedObject private var sheet = TerminalSheet.shared

    var body: some View {
        switch prefs.glassMode {
        case .solid: (prefs.lightGlass ? Theme.backdropLight : Color(white: 0.09))
        case .blur: blur
        case .glass: LiquidGlassBackdrop(glassiness: prefs.glassiness, light: prefs.lightGlass)
        }
    }

    /// The slider that hides the desktop is a wash over the material.
    private var blur: some View {
        // An opacity of the user's own may cover little, and was chosen over
        // the thinner plate. That one is a mid grey in light mode.
        let isThin = sheet.hasOwnOpacity && !prefs.opaquePanes && !prefs.lightGlass
        return GlassBackground(material: isThin ? .hudWindow : .underWindowBackground,
                               // Following the window, it would turn flat grey with every click elsewhere.
                               state: .active,
                               forcedAppearance: prefs.lightGlass ? .aqua : .darkAqua)
            .overlay(prefs.lightGlass ? Theme.backdropLight.opacity(0.30 + 0.35 * prefs.glassiness)
                                      : Color.black.opacity(0.06 + 0.40 * prefs.glassiness))
    }
}
