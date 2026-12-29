import Foundation

extension Sounds {
    /// What each of the app's sounds is, written down as notes. A material stands
    /// for a kind of thing: glass for tabs and news, wood for panes, a drop for what
    /// is carried, air for what opens and closes.
    enum Effect: Int, CaseIterable, Comparable {
        // From the least telling to the most.
        case click, move, folder, toggle, paneSwitch, tabSwitch
        case close, open, confirm, zoom
        case paneRemove, paneAdd, tabRemove, tabAdd
        case paste, copy, send, disconnect, connect
        case arrive, done, attention, error
        static func < (a: Effect, b: Effect) -> Bool { a.rawValue < b.rawValue }

        /// How many places there are, each with a note of its own: of a tab or a pane
        /// in its row, a line in a list. Others are the same wherever they are.
        var places: Int {
            switch self {
            case .move: 5
            case .paneSwitch, .paneAdd, .paneRemove: 6
            case .tabSwitch, .tabAdd, .tabRemove: 9
            default: 1
            }
        }

        /// Up is what comes, down what goes.
        func score(at place: Int = 0) -> Score {
            let p = max(0, min(place, places - 1))
            func glass(_ n: Int, _ ring: Double, _ gain: Double, at: Double = 0) -> Note { Note(.glass, Scale.note(n), ring: ring, gain: gain, at: at) }
            func wood(_ n: Int, _ ring: Double, _ gain: Double, at: Double = 0) -> Note { Note(.wood, Scale.note(n), ring: ring, gain: gain, at: at) }
            func drop(_ n: Int, to: Int, _ ring: Double, _ gain: Double, at: Double = 0) -> Note {
                Note(.drop(to: Scale.note(to)), Scale.note(n), ring: ring, gain: gain, at: at)
            }
            func air(_ from: Double, _ to: Double, _ long: Double, _ gain: Double, at: Double = 0) -> Note { Note(.air(to: to), from, ring: long, gain: gain, at: at) }
            let notes: [Note] = switch self {
            case .click: [wood(10, 0.010, 0.13)]
            // Down a list, down the scale.
            case .move: [wood(10 - p, 0.012, 0.115)]
            case .folder: [wood(5, 0.022, 0.12), wood(7, 0.026, 0.10, at: 0.045)]
            case .toggle: [wood(7, 0.012, 0.16), glass(10, 0.020, 0.10, at: 0.032)]
            case .paneSwitch: [wood(3 + p, 0.034, 0.20)]
            case .tabSwitch: [glass(5 + p, 0.045, 0.13)]
            case .open: [air(700, 2_600, 0.13, 0.16), glass(8, 0.050, 0.10, at: 0.055)]
            case .close: [air(2_400, 600, 0.12, 0.14), wood(5, 0.036, 0.13, at: 0.050)]
            case .confirm: [glass(8, 0.040, 0.11), glass(10, 0.070, 0.11, at: 0.048)]
            case .zoom: [drop(3, to: 8, 0.055, 0.15), air(500, 2_000, 0.14, 0.12)]
            // The new one has its own note, and one from below leads to it.
            case .paneAdd: [wood(1 + p, 0.022, 0.15), wood(3 + p, 0.042, 0.22, at: 0.050)]
            case .paneRemove: [wood(3 + p, 0.022, 0.18), wood(1 + p, 0.034, 0.18, at: 0.052)]
            case .tabAdd: [glass(3 + p, 0.030, 0.09), glass(5 + p, 0.075, 0.14, at: 0.052)]
            case .tabRemove: [glass(5 + p, 0.026, 0.12), wood(3 + p, 0.038, 0.14, at: 0.050)]
            // Lifted off, and set down again.
            case .copy: [drop(8, to: 11, 0.030, 0.22), glass(13, 0.060, 0.12, at: 0.062)]
            case .paste: [drop(11, to: 6, 0.026, 0.15), wood(3, 0.046, 0.18, at: 0.062), wood(-2, 0.040, 0.08, at: 0.062)]
            case .send: [air(600, 3_200, 0.20, 0.17), drop(5, to: 10, 0.070, 0.12, at: 0.030)]
            case .arrive: [drop(12, to: 8, 0.040, 0.12), glass(8, 0.110, 0.12, at: 0.075), glass(10, 0.140, 0.10, at: 0.150)]
            case .connect: [glass(5, 0.070, 0.12), glass(8, 0.080, 0.12, at: 0.085), glass(12, 0.130, 0.10, at: 0.170)]
            case .disconnect: [glass(10, 0.050, 0.11), glass(8, 0.060, 0.12, at: 0.085), wood(5, 0.080, 0.18, at: 0.170)]
            case .done: [glass(8, 0.090, 0.16), glass(12, 0.100, 0.14, at: 0.100), glass(15, 0.150, 0.08, at: 0.200)]
            // Asked twice, and left open: it ends on no home note.
            case .attention: [glass(9, 0.080, 0.20), glass(11, 0.120, 0.20, at: 0.110), glass(9, 0.080, 0.19, at: 0.330), glass(11, 0.160, 0.20, at: 0.440)]
            // Half a tone apart, and nothing rings.
            case .error: [Note(.wood, 370, ring: 0.045, gain: 0.24), Note(.wood, 349, ring: 0.060, gain: 0.26, at: 0.095)]
            }
            return Score(notes: notes)
        }
    }
}
