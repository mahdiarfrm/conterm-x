import AppKit
import SwiftUI

/// The welcome's motion, in the chrome's own terms: content rolls up into
/// place on arrival, controls answer the pointer with the kit's hover
/// springs, and the colour behind drifts once per step. Nothing loops.
enum WelcomeMotion {
    /// Things travelling between places: the wordmark, the preview.
    static let glide = Animation.spring(response: 0.45, dampingFraction: 0.82)
    /// The card and the preview settling in, as `rollUp` does.
    static let arrive = Animation.spring(response: 0.5, dampingFraction: 0.78)
    /// The site's ease, for fades and reveals.
    static let ease = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5)
    static let depart = Animation.easeOut(duration: 0.14)
    /// The colour fields moving to a step's arrangement.
    static let drift = Animation.spring(response: 1.3, dampingFraction: 0.86)
    /// The preview window growing into the real one at Finish.
    static let grow = Animation.spring(response: 0.55, dampingFraction: 0.88)
}

/// Brand colours the chrome palette doesn't carry.
enum WelcomeColor {
    /// The wordmark: warm cream (#F2EBDB), never a cold white, or
    /// ink on a light page.
    static func wordmark(_ light: Bool) -> AnyShapeStyle {
        light ? AnyShapeStyle(Color(red: 0.08, green: 0.09, blue: 0.12))
              : AnyShapeStyle(Color(red: 0.95, green: 0.92, blue: 0.86))
    }

    static func tagline(_ light: Bool) -> Color {
        light ? Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.5)
              : Color(red: 0.95, green: 0.91, blue: 0.82).opacity(0.55)
    }
}

/// The page under the splash and the welcome: one sheet of glass over the
/// window, thick enough that the terminal under it is only light.
struct WelcomeGlass: View {
    let light: Bool

    var body: some View {
        Color.clear
            .glassBubble(.tinted(light ? .white : .black), in: Rectangle())
            .background(.regularMaterial)
            .allowsHitTesting(false)
    }
}

/// The main action: a capsule in the ink colour with the bed colour for
/// its label, the same pairing as an on switch.
struct WelcomePrimaryButton: View {
    let title: String
    var symbol: String = "arrow.right"
    /// Bumped by a key press, so Return gets the same dip as a click.
    var pressTick = 0
    let action: () -> Void
    @State private var hovering = false
    @State private var dip = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .id(title)
                    .transition(.opacity.animation(.easeInOut(duration: 0.16)))
                Image(systemName: symbol).font(.system(size: 10.5, weight: .bold))
            }
            .font(Drop.display(13.5, .semibold))
            .foregroundStyle(Theme.panelBed)
            .padding(.horizontal, 22)
            .frame(height: 38)
            .background(Capsule().fill(Theme.textPrimary))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
            .scaleEffect(dip ? 0.95 : (hovering ? 1.03 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(WelcomePressStyle())
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.72), value: hovering)
        .onChange(of: pressTick) { _, _ in
            withAnimation(.easeOut(duration: 0.08)) { dip = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { dip = false }
            }
        }
    }
}

/// A slight sink while held.
struct WelcomePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// One answer among several, as a row in a well: a ring that fills with
/// the sheen when picked, a title, a line on what it does, and a chip.
struct WelcomeOptionRow: View {
    let title: String
    let detail: String
    var badge: String? = nil
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().strokeBorder(selected ? AnyShapeStyle(Drop.sheen)
                                                   : AnyShapeStyle(Theme.strokeStrong),
                                          lineWidth: selected ? 1.2 : 1)
                    Circle().fill(Drop.sheen).padding(4).opacity(selected ? 1 : 0)
                        .scaleEffect(selected ? 1 : 0.4)
                }
                .frame(width: 16, height: 16)
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(Drop.display(13, .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if let badge { DropChip(text: badge, tint: Theme.textPrimary) }
                    }
                    Text(detail)
                        .font(Drop.display(11.5, .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(shape.fill(Theme.selectionFill.opacity(selected ? 1 : (hovering ? 0.7 : 0))))
            .overlay(shape.strokeBorder(Drop.sheen, lineWidth: 0.75).opacity(selected ? 0.55 : 0))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selected)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// A labelled switch row for a well.
struct WelcomeSwitchRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var enabled = true

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Drop.display(13, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(detail)
                        .font(Drop.display(11.5, .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
            }
        }
        .toggleStyle(.drop)
        .disabled(!enabled)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// A key as the site prints it: an 8 pt cap in the mono face. Lit, it
/// presses down and takes the sheen rim.
struct WelcomeKeycap: View {
    let text: String
    var lit = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Text(text)
            .font(Drop.mono(12, .medium))
            .foregroundStyle(lit ? Theme.textPrimary : Theme.textPrimary.opacity(0.85))
            .padding(.horizontal, 8)
            .frame(minWidth: 28, minHeight: 26)
            .background(shape.fill(lit ? Theme.strokeStrong : Theme.selectionFill))
            .overlay(shape.strokeBorder(lit ? AnyShapeStyle(Drop.sheen) : AnyShapeStyle(Theme.stroke),
                                        lineWidth: lit ? 1 : 0.75))
            .shadow(color: .black.opacity(lit ? 0 : 0.25), radius: 0, y: lit ? 0 : 2)
            .offset(y: lit ? 1.5 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.68), value: lit)
    }
}
