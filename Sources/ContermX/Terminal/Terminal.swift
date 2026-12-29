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

    /// Open what the terminal detected under the cursor — a cmd+click on a
    /// linkified URL, or an OSC 8 hyperlink. libghostty takes paths for links
    /// too, which are the pane's to open, never the workspace's.
    @MainActor
    static func openDetectedURL(_ raw: String, from controller: Ghostty.SurfaceController?) {
        guard let url = PathLink.address(raw) else { controller?.onPath?(raw, nil); return }
        // The workspace would start a program, whatever the link is called.
        if url.isFileURL { controller?.onPath?(url.path, url.host) } else { NSWorkspace.shared.open(url) }
    }
}
