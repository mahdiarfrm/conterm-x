import AppKit

/// What a terminal says of its program, whichever engine heard it.
extension Ghostty.SurfaceController {
    /// Only a folder of OSC 7 is one. zsh, omz and many themes also set a window title that looks
    /// like a path (`user@host:~/dir`), and that comes as the title most of the time.
    func took(folder s: String) {
        // tmux and many prompts say the same with every redraw, and even a write that changes
        // nothing renders every view bound to it.
        guard pwd != s else { return }
        pwd = s
        // Some shells report a bare `~` after `cd ~`. expandTilde() deals with it further on.
        let isPath = s.hasPrefix("file://") || s.hasPrefix("kitty-shell-cwd://") || s.hasPrefix("/")
            || s == "~" || s.hasPrefix("~/") || Self.looksLikeUserAtHostPath(s)
        clog("conterm: PWD raw=\(s)  isPath=\(isPath)")
        if isPath { onPwdChange?(s) } else { onTitleChange?(s) }
    }

    func took(title s: String) {
        guard title != s else { return }
        title = s
        onTitleChange?(s)
    }

    /// The command stands in for the shell, so the pane goes with it. If it was the server that
    /// went, the pane stays to show the error. (Its exit status is no help: there may be a `login`
    /// in between.)
    func childExited() {
        if host != nil || CxServer.toolPath != nil && CxServer.panes() != nil { requestedClose() }
    }

    func requestedClose() {
        guard !processExited else { return }
        processExited = true
        onClose?()
    }

    /// `user@host:path`, which the title hooks of many zsh prompts send as OSC 7.
    static func looksLikeUserAtHostPath(_ s: String) -> Bool {
        guard let colon = s.firstIndex(of: ":"), s[..<colon].contains("@") else { return false }
        let path = s[s.index(after: colon)...]
        return path.hasPrefix("/") || path.hasPrefix("~")
    }
}
