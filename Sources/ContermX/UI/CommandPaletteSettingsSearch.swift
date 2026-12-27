import SwiftUI

/// Settings in the palette's search, from the same table Settings itself is
/// built on (`SettingsEntry`).
extension CommandPalette {
    typealias SettingsItem = SettingsEntry

    /// An on/off setting flips in place, and its subtitle says what ↩ does;
    /// everything else opens Settings at its row.
    @MainActor
    func settingsResults(matching ql: String) -> [Command] {
        if cachedSettingsItems.isEmpty { cachedSettingsItems = SettingsEntry.available }
        return SettingsEntry.search(ql, in: cachedSettingsItems).map(command)
    }

    @MainActor
    private func command(_ entry: SettingsEntry) -> Command {
        let prefs = self.prefs
        let place = "Settings · \(entry.page.label)"
        func row(_ subtitle: String, _ run: @escaping () -> Void) -> Command {
            Command(id: "set.\(entry.id.rawValue)", icon: entry.symbol, title: entry.title,
                    subtitle: subtitle, shortcut: "", run: run)
        }

        if entry.id == .lightGlass {
            if prefs.followSystemAppearance { return row("\(place) · Matches macOS") { SettingsModel.shared.show(at: entry) } }
            let isLight = prefs.lightGlass
            return row("\(place) · \(isLight ? "Light" : "Dark") — ↩ switches to \(isLight ? "Dark" : "Light")") {
                prefs.lightGlass = !isLight
                Sounds.play(.toggle)
            }
        }
        // Three materials, so ↩ moves to the next one.
        if entry.id == .glassMode {
            let all = Preferences.GlassMode.allCases
            let next = all[(all.firstIndex(of: prefs.glassMode)! + 1) % all.count]
            return row("\(place) · \(prefs.glassMode.rawValue.capitalized) — ↩ switches to \(next.rawValue.capitalized)") {
                prefs.glassMode = next
            }
        }
        if let toggle = entry.toggle {
            let on = prefs[keyPath: toggle]
            return row("\(place) · \(on ? "On" : "Off") — ↩ turns \(on ? "off" : "on")") {
                entry.set(!on, in: prefs)
            }
        }
        return row(place) { SettingsModel.shared.show(at: entry) }
    }
}
