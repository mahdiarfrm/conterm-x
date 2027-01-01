import Foundation

extension Sounds {
    /// What each of the app's sounds is, written down as notes. A material stands
    /// for a kind of thing: felt for tabs, the clipboard, a choice, news and where the
    /// keyboard goes, wood for panes that come and go and for lists, air for what opens
    /// and closes. Sessions are whole rooms: two felt notes, lower than all else. Nothing rings like glass, which is a doorbell's sound, and no tone
    /// slides, which is a cartoon's.
    enum Effect: Int, CaseIterable, Comparable {
        // From the least telling to the most.
        case click, move, folder, sessionMove, toggle, paneSwitch, tabSwitch
        case sessionsClose, sessionsOpen, close, open, confirm, zoom, sessionSwitch
        case paneRemove, paneAdd, tabRemove, tabAdd
        case paste, copy, send, disconnect, connect
        case arrive, done, attention, error
        static func < (a: Effect, b: Effect) -> Bool { a.rawValue < b.rawValue }

        /// How many places there are, each with a note of its own: of a tab or a pane
        /// in its row, a line in a list. Others are the same wherever they are.
        var places: Int {
            switch self {
            case .move: 5
            case .paneAdd, .paneRemove: 6
            case .tabSwitch, .tabAdd, .tabRemove: 9
            default: 1
            }
        }

        /// Up is what comes, down what goes. News has no more than two notes, a fourth
        /// or a fifth apart: a chord that climbs is a fanfare, and it comes all day.
        func score(at place: Int = 0) -> Score {
            let p = max(0, min(place, places - 1))
            func wood(_ n: Int, _ ring: Double, _ gain: Double, at: Double = 0) -> Note { Note(.wood, Scale.note(n), ring: ring, gain: gain, at: at) }
            func felt(_ n: Int, _ ring: Double, _ gain: Double, at: Double = 0) -> Note { Note(.felt, Scale.note(n), ring: ring, gain: gain, at: at) }
            func air(_ from: Double, _ to: Double, _ long: Double, _ gain: Double, at: Double = 0) -> Note { Note(.air(to: to), from, ring: long, gain: gain, at: at) }
            let notes: [Note] = switch self {
            case .click: [wood(10, 0.010, 0.13)]
            // Down a list, down the scale.
            case .move: [wood(10 - p, 0.012, 0.115)]
            // A drawer pushed to. It follows a typed `cd`, so it is the softest of all.
            case .folder: [air(460, 300, 0.085, 0.085), felt(0, 0.026, 0.075, at: 0.022)]
            case .toggle: [wood(5, 0.012, 0.17), wood(3, 0.018, 0.13, at: 0.032)]
            // The lightest touch, and the same for every pane: one goes to and fro between
            // two all day, and with a note for each that is a tune.
            case .paneSwitch: [felt(0, 0.022, 0.13)]
            case .tabSwitch: [felt(p, 0.030, 0.21)]
            // One note for every row: with one for each, a list is a tune.
            case .sessionMove: [felt(-1, 0.020, 0.10), air(420, 340, 0.045, 0.05)]
            case .sessionsOpen: [air(260, 540, 0.15, 0.085), felt(-2, 0.050, 0.11, at: 0.012), felt(0, 0.060, 0.11, at: 0.040)]
            case .sessionsClose: [felt(0, 0.032, 0.11), felt(-2, 0.046, 0.12, at: 0.034), air(480, 260, 0.11, 0.06)]
            // Through a door, and there.
            case .sessionSwitch: [air(300, 620, 0.15, 0.10), felt(-2, 0.044, 0.14, at: 0.015), felt(1, 0.052, 0.14, at: 0.065)]
            case .open: [air(300, 900, 0.14, 0.15), felt(3, 0.045, 0.15, at: 0.045)]
            case .close: [air(850, 280, 0.13, 0.14), felt(1, 0.042, 0.18, at: 0.040)]
            case .confirm: [felt(3, 0.045, 0.21)]
            case .zoom: [air(280, 800, 0.15, 0.15), felt(1, 0.040, 0.14, at: 0.030)]
            // The new one has its own note, and one from below leads to it.
            case .paneAdd: [wood(1 + p, 0.022, 0.15), wood(3 + p, 0.042, 0.22, at: 0.050)]
            case .paneRemove: [wood(3 + p, 0.022, 0.18), wood(1 + p, 0.034, 0.18, at: 0.052)]
            // The note that going to it has.
            case .tabAdd: [air(300, 800, 0.10, 0.10), felt(p, 0.055, 0.17, at: 0.030)]
            case .tabRemove: [felt(p, 0.030, 0.23), air(700, 260, 0.10, 0.09, at: 0.010)]
            // Lifted off, and set down again.
            case .copy: [wood(3, 0.012, 0.18), felt(5, 0.045, 0.20, at: 0.050)]
            case .paste: [felt(5, 0.022, 0.15), wood(1, 0.036, 0.21, at: 0.055)]
            case .send: [air(320, 1_100, 0.20, 0.17), felt(3, 0.060, 0.12, at: 0.060)]
            // It comes down, and lies.
            case .arrive: [air(900, 320, 0.11, 0.12), felt(0, 0.110, 0.185, at: 0.070)]
            case .connect: [felt(1, 0.060, 0.15), felt(3, 0.110, 0.16, at: 0.110)]
            case .disconnect: [felt(3, 0.060, 0.16), felt(1, 0.110, 0.16, at: 0.110)]
            // Both at once, as two strings.
            case .done: [felt(0, 0.130, 0.125), felt(3, 0.120, 0.125, at: 0.014)]
            // Asked twice, and left open: it ends on no home note.
            case .attention: [felt(4, 0.070, 0.22), felt(6, 0.110, 0.22, at: 0.120), felt(4, 0.070, 0.21, at: 0.360), felt(6, 0.130, 0.22, at: 0.480)]
            // Half a tone apart, and nothing rings.
            case .error: [Note(.wood, 370, ring: 0.045, gain: 0.24), Note(.wood, 349, ring: 0.060, gain: 0.26, at: 0.095)]
            }
            return Score(notes: notes)
        }
    }
}
