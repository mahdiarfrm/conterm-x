import SwiftUI

/// Tailscale's own rows, as in Settings.
struct WelcomeDevices: View {
    var body: some View {
        TailscaleSetup().welcomeForm()
    }

    /// Whether other machines can be reached, by either Tailscale.
    @MainActor static func isSet(_ net: TailnetModel) -> Bool { net.signIn == .signedIn || net.isReachable }
}
