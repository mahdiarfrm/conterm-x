import Observation

/// Where one is in the palette's list, and the keys it was sent. The palette's
/// text field has the keyboard, so `KeyRouter` takes these on their way there.
///
/// Apart from `AppState`, or each step of an arrow key would draw the whole
/// window again.
@MainActor
@Observable
final class PaletteList {
    @ObservationIgnored var isOpen = false
    var focused = 0 {
        // Under the pointer it would sound with every row passed over.
        didSet { if isOpen, !hoverArmed, focused != oldValue { Sounds.play(.move, at: focused % 5) } }
    }
    /// Whether the pointer picks rows. Not until it moves: one that lies still
    /// over a row would take the selection back from the arrow keys.
    var hoverArmed = true
    /// Each counts up with its key.
    var returns = 0 { didSet { Sounds.play(.confirm) } }
    /// ⌥ was held with the last Return or click, for the row's other way.
    @ObservationIgnored var withOption = false
    /// Goes back one level before it closes.
    var escapes = 0
    /// ⌘⌫. What it deletes is up to the list that shows.
    var deletes = 0
    let stops = PanelStops()

    /// The suggestions over the list: ← and → go along them, ↓ into the list,
    /// and ↑ from its first row back. None are shown while one searches.
    var suggested = 0
    var inSuggestions = false {
        didSet { if isOpen, !hoverArmed, inSuggestions != oldValue { Sounds.play(.move) } }
    }
    var suggestion = 0 {
        didSet { if isOpen, !hoverArmed, suggestion != oldValue { Sounds.play(.move, at: suggestion % 5) } }
    }

    func step(_ by: Int) {
        if inSuggestions {
            inSuggestions = false
            // -1 is the last row.
            focused = by > 0 ? 0 : -1
        } else if suggested > 0, by < 0, focused == 0 {
            inSuggestions = true
        } else {
            focused += by
        }
    }

    /// False leaves the arrow to the text field.
    func stepAcross(_ by: Int) -> Bool {
        guard inSuggestions, suggested > 0 else { return false }
        suggestion = (suggestion + by + suggested) % suggested
        return true
    }
}
