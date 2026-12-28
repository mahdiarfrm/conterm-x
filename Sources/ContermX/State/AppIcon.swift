import AppKit
import Combine

/// The icon the app shows while it runs: in the Dock, the app switcher and its
/// own panels. Not in Finder, or in the Dock once it has quit: that one is the
/// bundle's, which can't be changed without breaking its signature.
enum AppIcon: String, CaseIterable, Identifiable {
    case standard, closeUp = "close-up", solid, cutout, reeded, eclipse, window

    var id: Self { self }

    var name: String {
        switch self {
        case .standard: "Standard"
        case .closeUp: "Close-Up"
        case .solid: "Glass"
        case .cutout: "Cutout"
        case .reeded: "Reeded"
        case .eclipse: "Eclipse"
        case .window: "Window"
        }
    }

    @MainActor var image: NSImage? {
        self == .standard ? NSImage(named: "AppIcon") : MarkImage.load("icon-\(rawValue)", template: false)
    }

    /// The one chosen, as of when a panel with it opens.
    @MainActor private(set) static var shown = AppIcon.standard
    @MainActor private static var following: AnyCancellable?
    @MainActor static func follow(_ prefs: Preferences) {
        following = prefs.$appIcon.removeDuplicates().sink { icon in
            shown = icon
            // Nil is the bundle's own.
            NSApp.applicationIconImage = icon == .standard ? nil : icon.image
        }
    }
}
