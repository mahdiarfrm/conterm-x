import AppKit
import SwiftUI

/// Real liquid-glass backdrop.
///
/// Design intent vs. the legacy backdrop:
/// - Blur is **always on** at a constant material strength — the
///   `glassiness` slider no longer cross-fades a dark panel's opacity
///   (which read as "brighter ⟷ darker", not a glass change).
/// - The slider drives the **actual CGS background-blur radius** at the
///   window level (see `WindowController`), a tangible clear⟷frosted
///   change. This view supplies the material + glass refraction on top.
/// - **Reduce Transparency** (Accessibility, or Low Power Mode) makes
///   macOS render every vibrancy material flat-opaque with zero blur —
///   no app can blur in that mode. We detect it and degrade to a
///   deliberately solid, tastefully tinted surface so it looks
///   intentional instead of "the slider just changes opacity".
struct LiquidGlassBackdrop: View {
    /// 0 ≈ clear glass, 1 ≈ heavy frost. Used here for the subtle
    /// frost tint + (in the reduced-transparency fallback) the solid
    /// surface opacity.
    var glassiness: Double
    /// Dark vs light "mode" — expressed purely as the glass TINT
    /// (dark near-black vs light near-white). The glass stays clear/
    /// refractive either way; the slider still controls frost.
    var light: Bool = false

    @StateObject private var a11y = ReduceTransparencyObserver()

    var body: some View {
        Group {
            if a11y.reduced {
                reducedFallback
            } else if #available(macOS 26, *) {
                // True Apple Liquid Glass (the real system material with
                // dynamic lensing + specular highlights). macOS 26+ only.
                RealLiquidGlass(glassiness: glassiness, light: light)
            } else {
                // macOS 14–15: classic vibrancy approximation.
                legacyVibrancyGlass
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.25), value: a11y.reduced)
    }

    // MARK: - Vibrancy approximation (macOS 14–15 fallback)

    private var legacyVibrancyGlass: some View {
        ZStack {
            // Always-on genuine vibrancy. The actual blur RADIUS is
            // controlled at the window level (CGS) by the slider; this
            // is the material/tint that rides on top of it.
            GlassBackground(material: .hudWindow,
                            blending: .behindWindow,
                            state: .followsWindowActiveState)

            // Faint extra frost as the slider moves toward "frosted",
            // layered on the always-present blur (never replaces it).
            Color.white
                .opacity(0.05 + glassiness * 0.10)
                .blendMode(.plusLighter)

            glassRefraction
        }
    }

    /// The bits that make a blurred surface read as *glass* rather than
    /// flat frost: a crisp specular top edge, a soft diagonal sheen,
    /// and a subtle bottom inner-shadow for depth.
    private var glassRefraction: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.40),
                        Color.white.opacity(0.10),
                        Color.clear,
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 28)
                .blendMode(.plusLighter)
                Spacer(minLength: 0)
            }
            LinearGradient(
                colors: [Color.white.opacity(0.10), Color.clear],
                startPoint: .topLeading, endPoint: .center
            )
            .blendMode(.plusLighter)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.12)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 54)
                .blendMode(.multiply)
            }
        }
    }

    // MARK: - Reduced-transparency fallback (no blur possible)

    /// macOS gives us no blur here, so we don't pretend. A clean,
    /// slightly-tinted solid whose density tracks the slider, plus the
    /// same edge highlight so it still looks like a designed surface.
    private var reducedFallback: some View {
        ZStack {
            Color(red: 0.09, green: 0.10, blue: 0.13)
                .opacity(0.72 + glassiness * 0.22)
            LinearGradient(
                colors: [Color.white.opacity(0.10), Color.clear],
                startPoint: .top, endPoint: .center
            )
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - True Apple Liquid Glass (macOS 26+)

/// Real macOS 26 Liquid Glass for the window backdrop.
///
/// `NSGlassEffectView` exposes only two clarity styles — `.clear` (most
/// see-through) and `.regular` (standard frosted) — and no blur-radius
/// knob in between. To turn the Chrome glass slider into a real
/// clarity control instead of just a tint, this view layers BOTH
/// styles as siblings (each samples the same parent backdrop) and
/// crossfades them by opacity:
///   • slider 0  → only `.clear` visible (desktop reads through)
///   • slider 1  → only `.regular` visible (frosted; tinted dark or light)
///   • mid       → smooth blend of the two
/// Dark vs Light flips the tint colour on both layers so the toggle
/// is visible regardless of slider position.
private struct RealLiquidGlass: View {
    var glassiness: Double
    var light: Bool = false

    var body: some View {
        if #available(macOS 26, *) {
            // Only mount the layer(s) actually needed. Each NSGlassEffectView
            // is a live material that composites continuously, so a fully
            // transparent second layer still burns GPU. At the default clear
            // setting only `.clear` mounts — half the glass cost.
            ZStack {
                if glassiness < 0.999 {
                    NativeClear(tintColor: clearTint)
                        .opacity(1.0 - glassiness)
                }
                if glassiness > 0.001 {
                    NativeRegular(tintColor: regularTint)
                        .opacity(glassiness)
                }
            }
        } else {
            Color.clear
        }
    }

    /// Light tint on the `.clear` (transparent-end) glass — small
    /// floor so the Dark/Light toggle stays visible even when the
    /// Chrome slider sits at Clear. Modest so see-through-ness wins.
    @available(macOS 26, *)
    private var clearTint: NSColor {
        light
            ? Theme.backdropLightNS.withAlphaComponent(0.12)
            : Theme.backdropDarkNS.withAlphaComponent(0.06)
    }

    /// Heavier tint on the `.regular` (frosted-end) glass.
    @available(macOS 26, *)
    private var regularTint: NSColor {
        light
            ? Theme.backdropLightNS.withAlphaComponent(0.28)
            : Theme.backdropDarkNS.withAlphaComponent(0.14)
    }

    @available(macOS 26, *)
    private struct NativeClear: NSViewRepresentable {
        var tintColor: NSColor

        func makeNSView(context: Context) -> NSGlassEffectView {
            let g = NSGlassEffectView()
            g.style = .clear
            // Fill the window square; the system rounds + clips the
            // whole window (and its blur) at the system corner radius.
            g.cornerRadius = 0
            g.tintColor = tintColor
            return g
        }
        func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
            nsView.tintColor = tintColor
        }
    }

    @available(macOS 26, *)
    private struct NativeRegular: NSViewRepresentable {
        var tintColor: NSColor

        func makeNSView(context: Context) -> NSGlassEffectView {
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = 0
            g.tintColor = tintColor
            return g
        }
        func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
            nsView.tintColor = tintColor
        }
    }
}

/// Shown under the window-material picker while Glass is chosen: Glass
/// samples and refracts the live desktop, which asks more of the GPU and
/// the battery than Blur's frosted material. One colour, glyph included —
/// a caution to read, not an alarm.
struct GlassCostNote: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 10, weight: .semibold))
            Text("Glass uses more GPU and battery than Blur.")
                .font(.system(size: 10.5, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.textSecondary)
        .transition(.opacity)
    }
}

/// Tracks `accessibilityDisplayShouldReduceTransparency` and republishes
/// when the user toggles it (or Low Power Mode flips it) so the
/// backdrop swaps live without a relaunch.
@MainActor
final class ReduceTransparencyObserver: ObservableObject {
    @Published var reduced: Bool

    private var token: NSObjectProtocol?

    init() {
        reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduced = NSWorkspace.shared
                    .accessibilityDisplayShouldReduceTransparency
            }
        }
    }

    isolated deinit {
        if let token {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }
}
