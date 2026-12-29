import AppKit

/// The terminal of the windows: what the app knows of it has one name with either engine. The files
/// in `Ghostty` are of libghostty, those in `Blood` of Blood's, and Package.swift takes one of them.
enum Ghostty {}

/// Which engine this build has, for the About page.
struct TerminalEngine {
    let name: String, version: String
    /// How it was built, where that is known.
    let build: String?
    let credits: [String]
}

extension Ghostty {
    /// What a terminal is made for. Each inherits its folder from the one in front if the matching
    /// `window`/`tab`/`split`-`inherit-working-directory` says so.
    enum SurfaceContext { case window, tab, split }

    /// Open a URL libghostty detected under the cursor — a cmd+click on a
    /// linkified URL, or an OSC 8 hyperlink. Requires an absolute URL with a
    /// scheme so a stray non-URL match can't reach the workspace opener.
    @MainActor
    static func openDetectedURL(_ raw: String) {
        guard let url = URL(string: raw), url.scheme != nil else { return }
        NSWorkspace.shared.open(url)
    }
}
