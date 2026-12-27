import AppKit
import SwiftUI

/// The system's Increase Contrast. The theme's colours and the glass read it
/// where they are drawn, which is also what draws them again when it changes, so
/// no view has to ask for it.
@Observable
final class Contrast: @unchecked Sendable {
    /// Read and written on the main thread alone.
    static let shared = Contrast()

    private(set) var isIncreased: Bool
    /// For looking at it in a test copy, without the setting of the whole Mac.
    @ObservationIgnored private var forced: Bool?

    private init() {
        isIncreased = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.read() }
    }

    func force(_ on: Bool?) { forced = on; read() }

    private func read() {
        let now = forced ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if now != isIncreased { isIncreased = now }
    }
}

extension Theme {
    /// The text's colour as a fill or a line: `strong` with Increase Contrast.
    static func ink(_ opacity: Double, strong: Double) -> Color {
        Color.primary.opacity(Contrast.shared.isIncreased ? strong : opacity)
    }
}

extension View {
    /// What stands on glass, with Increase Contrast: an even ground in place of
    /// what shows through, and a line around it. Nothing otherwise. SwiftUI makes
    /// its own secondary and tertiary text stronger.
    func contrasting<S: Shape>(in shape: S) -> some View { modifier(Contrasting(shape: shape)) }
}

private struct Contrasting<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        // The same views either way, or their state would be lost on a change.
        let on = Contrast.shared.isIncreased
        content
            .background(shape.fill(Theme.panelBed.opacity(on ? 0.88 : 0)))
            .overlay(shape.stroke(Color.primary.opacity(on ? 0.6 : 0), lineWidth: 1).allowsHitTesting(false))
    }
}
