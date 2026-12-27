/// A window's own terminal theme, by the IDs of `ThemeCatalog`: one, or a pair
/// that goes with macOS. With neither it has the theme all windows share.
struct WindowTheme: Equatable {
    private(set) var fixed: String?
    private(set) var light: String?
    private(set) var dark: String?
    /// Whether it takes the pair and not `fixed`.
    private(set) var followsSystem = false

    init(fixed: String? = nil, light: String? = nil, dark: String? = nil, followsSystem: Bool = false) {
        (self.fixed, self.light, self.dark) = (fixed, light, dark)
        self.followsSystem = followsSystem
    }

    /// Without the themes whose files are gone, so that the picker shows none
    /// that isn't there. Nothing is left to follow macOS with when both are.
    func withoutMissing(_ known: (String?) -> String?) -> WindowTheme {
        let light = known(light), dark = known(dark)
        return WindowTheme(fixed: known(fixed), light: light, dark: dark, followsSystem: followsSystem && (light != nil || dark != nil))
    }

    @MainActor var shown: String? {
        ThemeCatalog.effectiveThemeID(fixed: fixed, light: light, dark: dark, followsSystem: followsSystem, isDark: ThemeCatalog.systemIsDark)
    }
    var isOwn: Bool { fixed != nil || light != nil || dark != nil }

    /// Nil goes back to the shared one.
    mutating func pick(_ id: String?) { self = WindowTheme(fixed: id, light: id == nil ? nil : light, dark: id == nil ? nil : dark) }

    mutating func pick(_ id: String?, dark isDark: Bool) {
        if isDark { dark = id } else { light = id }
    }

    /// What is on screen stays there either way.
    @MainActor mutating func follow(system: Bool) {
        if system {
            if light == nil, dark == nil { pick(fixed, dark: ThemeCatalog.systemIsDark) }
        } else {
            fixed = shown
        }
        followsSystem = system
    }
}
