import SwiftUI

/// Tailscale's own rows, as in Settings.
struct WelcomeDevices: View {
    var body: some View {
        TailscaleSetup()
            .contentMargins(.vertical, 0, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
    }

    /// Whether other machines can be reached, by either Tailscale.
    @MainActor static func isSet(_ net: TailnetModel) -> Bool { net.signIn == .signedIn || net.isReachable }
}
