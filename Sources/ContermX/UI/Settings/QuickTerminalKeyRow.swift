import SwiftUI

/// The quick terminal's shortcut: a click waits for the next key pressed.
struct QuickTerminalKeyRow: View {
    @EnvironmentObject private var prefs: Preferences
    @ObservedObject private var quick = QuickTerminal.shared

    private var note: String? {
        if quick.recording { return "Hold ⌘, ⌃ or ⌥ and press a key. Esc keeps the old one." }
        return quick.keyState == .taken ? "Another app or macOS has this key. Pick a different one." : nil
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if prefs.quickTerminalKey != .controlGrave, !quick.recording {
                    Button("Reset") { prefs.quickTerminalKey = .controlGrave }
                }
                Button(quick.recording ? "Press a key…" : prefs.quickTerminalKey.label) { quick.recording.toggle() }
                    .accessibilityLabel("Shortcut, \(prefs.quickTerminalKey.label)")
                    .accessibilityHint("Waits for a new one")
            }
        } label: {
            SettingLabel(.quickTerminalKey, note)
        }
        .id(SettingsEntry.ID.quickTerminalKey)
        .disabled(!prefs.quickTerminal)
        .onDisappear { quick.recording = false }
    }
}
