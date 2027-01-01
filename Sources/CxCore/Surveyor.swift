import Foundation

/// Finds out where somebody who types into a pane is: from the `ssh` that has the
/// terminal, and from what the shells at both ends say of themselves. That is
/// read as it is now, so nothing is left over of a machine once its `ssh` is gone.
public struct Surveyor: Sendable {
    public init() {}

    /// What the terminal was last told. What was there before the `ssh` is no word
    /// from its other end.
    private var seen: (pwd: String?, title: String?) = (nil, nil)
    /// The folder before the `ssh`.
    private var home: String?
    private var dial: SSHDial?
    /// What the machine that the `ssh` leads to calls itself, which is often not
    /// how it was dialled.
    private var first: String?
    private var said: Said?
    private struct Said: Sendable {
        var host: String, folder: String?
        /// Its shell reports each folder, which says more than its title does.
        var reports = false
    }

    /// A command begins, which may be an `ssh`. Its other end can have spoken by
    /// the next look.
    public mutating func begins(pwd: String?, title: String?) { if dial == nil { seen = (pwd, title) } }

    /// `own`: the folder in `pwd` if that is one of this machine. `folder`: the
    /// one that the pane's own shell is in, whatever it says.
    public mutating func look(_ way: SSHDial?, pwd: String?, title: String?, own: String?, folder: () -> String?) -> Cx.Site {
        guard let way else {
            (dial, first, said, seen) = (nil, nil, nil, (pwd, title))
            home = own ?? folder() ?? home
            return .init(folder: home)
        }
        if way != dial { (dial, first, said) = (way, nil, nil) }
        if title != seen.title, let title { hear(title: title, from: way) }
        if pwd != seen.pwd, let p = pwd.flatMap(Self.parts), !p.host.isEmpty { hear(.init(host: p.host, folder: p.folder, reports: true)) }
        seen = (pwd, title)
        home = home ?? folder()
        let beyond = said.flatMap { s in first.map { Self.isSame($0, s.host) } == false ? s.host : nil }
        return .init(folder: home, away: way.address, beyond: beyond, farFolder: said?.folder)
    }

    private mutating func hear(title: String, from way: SSHDial) {
        if let p = PromptTitle(title) {
            if let said, said.reports, Self.isSame(said.host, p.host) { return }
            return hear(.init(host: p.host, folder: p.folder))
        }
        // A shell over there that has its command lines for titles.
        guard let on = ShellLine.commands(in: title.trimmingCharacters(in: .whitespacesAndNewlines)).first.flatMap({ SSHDial($0) }), on.host != way.host else { return }
        first = first ?? way.host
        said = .init(host: on.host, folder: nil)
    }
    private mutating func hear(_ new: Said) {
        first = first ?? new.host
        said = new
    }

    /// The machine and the folder of `file://box/srv/shop`.
    public static func parts(_ reported: String) -> (host: String, folder: String)? {
        guard let r = reported.range(of: "://") else { return nil }
        let rest = reported[r.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let path = String(rest[slash...])
        // kitty's scheme carries the path as it is.
        return (rest[..<slash].lowercased(), reported.hasPrefix("file:") ? path.removingPercentEncoding ?? path : path)
    }

    /// `box` and `box.local` are one. An address has dots of its own.
    public static func isSame(_ a: String, _ b: String) -> Bool {
        func short(_ s: String) -> Substring { s.allSatisfy { $0.isNumber || $0 == "." } ? s[...] : s.prefix { $0 != "." } }
        return short(a.lowercased()) == short(b.lowercased())
    }
}
