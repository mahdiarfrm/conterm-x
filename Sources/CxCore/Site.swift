import Foundation

extension Cx {
    /// Where somebody who types into a pane is. Its server can look at what has
    /// the terminal. Whoever shows the pane could only guess it from titles and
    /// prompts, each window for itself.
    public struct Site: Codable, Equatable, Sendable {
        /// The folder of the pane's own shell, on its server's machine.
        public var folder: String?
        /// Where the `ssh` leads that has the terminal; see `SSHDial.address`. Nil
        /// is the server's machine.
        public var away: String?
        /// The machine that somebody went on to from there, as it calls itself.
        public var beyond: String?
        /// The folder over there, if its shell says so. It may begin with a `~`.
        public var farFolder: String?

        public init(folder: String? = nil, away: String? = nil, beyond: String? = nil, farFolder: String? = nil) {
            self.folder = folder; self.away = away; self.beyond = beyond; self.farFolder = farFolder
        }

        public var dial: SSHDial? { away.flatMap(SSHDial.init(address:)) }
        /// The other machine, as it was typed.
        public var machine: String? { beyond ?? dial?.host }
    }
}

/// `bob@box: ~/work`, which the shell of many a server has for a title where it
/// reports nothing else.
public struct PromptTitle: Equatable, Sendable {
    public let host: String, folder: String

    /// An agent or an editor may put something else after the colon, and a shell
    /// may leave out the middle of a long path.
    public init?(_ title: String) {
        guard let m = title.wholeMatch(of: #/[A-Za-z0-9._\-]+@([A-Za-z0-9.\-]+): ?((?:~|/)[^\p{Cc}]*)/#),
              !m.2.contains("..."), !m.2.contains("…") else { return nil }
        host = m.1.lowercased()
        folder = String(m.2)
        // `~bob` is somebody's, not a folder to be followed.
        guard folder.hasPrefix("/") || folder == "~" || folder.hasPrefix("~/") else { return nil }
    }
}
