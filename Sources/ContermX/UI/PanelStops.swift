import AppKit
import SwiftUI

/// The controls of a panel beside its search field and the list the arrows go
/// through, for Tab. The field never gives the keyboard up, so whatever is
/// typed goes on in it, and none of it can end up in the terminal under the
/// panel; the control Tab is on is marked instead, and Space or Return press it.
/// That also works with the system's keyboard navigation off.
@MainActor
@Observable
final class PanelStops {
    /// In the order Tab goes, the field before the first and after the last.
    var order: [String] = [] {
        didSet { if let at, !order.contains(at) { self.at = nil } }
    }
    /// Nil while it is the field's turn.
    private(set) var at: String?
    /// Counts up with each press of the one at `at`.
    private(set) var presses = 0

    func move(back: Bool) {
        guard let last = order.indices.last else { return at = nil }
        guard let i = at.flatMap(order.firstIndex) else { return at = back ? order[last] : order[0] }
        let next = back ? i - 1 : i + 1
        at = order.indices.contains(next) ? order[next] : nil
    }

    func press() { if at != nil { presses += 1 } }

    func reset() { if at != nil { at = nil } }

    /// Whether the key was for a control. Any other goes back to the field.
    func key(_ event: NSEvent) -> Bool {
        // An input method picks its words with these keys.
        if (NSApp?.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 48 where held.isEmpty || held == .shift: move(back: held == .shift)
        case 36 where at != nil && held.isEmpty, 76 where at != nil && held.isEmpty, 49 where at != nil && held.isEmpty:
            if !event.isARepeat { press() }
        default: reset(); return false
        }
        return true
    }
}

private struct PanelStopNames: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) { value += nextValue() }
}

extension View {
    /// Lets Tab reach a button in a panel with `PanelStops`. `spoken` is what
    /// VoiceOver says of it.
    func panelStop<S: InsettableShape>(_ name: String, _ spoken: String, in shape: S, press: @escaping () -> Void) -> some View {
        modifier(PanelStop(name: name, spoken: spoken, shape: shape, press: press))
    }

    /// Takes the stops within, in the order they stand. `last` comes after the
    /// rest, for one that stands before the field.
    func panelStops(_ stops: PanelStops, last: String? = nil) -> some View {
        environment(stops)
            .onPreferenceChange(PanelStopNames.self) { names in
                MainActor.assumeIsolated { stops.order = names.filter { $0 != last } + names.filter { $0 == last } }
            }
    }
}

private struct PanelStop<S: InsettableShape>: ViewModifier {
    let name: String, spoken: String
    let shape: S
    let press: () -> Void
    @Environment(PanelStops.self) private var stops: PanelStops?

    func body(content: Content) -> some View {
        content
            .keyboardRing(stops?.at == name, in: shape)
            .preference(key: PanelStopNames.self, value: [name])
            .onChange(of: stops?.presses) { if stops?.at == name { press() } }
            .onChange(of: stops?.at) { _, at in
                // The keyboard stays in the field, so VoiceOver isn't told of it.
                if at == name { AccessibilityNotification.Announcement("\(spoken), button").post() }
            }
    }
}
