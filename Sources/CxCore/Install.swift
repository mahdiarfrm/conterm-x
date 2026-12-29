import Foundation

/// `cx -S host install`: puts the tools on a Linux host, over the same ssh as
/// everything else and with nothing needed there but `sh`, `tar` and `gzip`.
public enum CxInstall {
    /// The archive for an architecture that came with this copy of the app.
    static func bundled(_ arch: String) -> String {
        (CxTools.directory as NSString).deletingLastPathComponent + "/Resources/linux/conterm-x-linux-\(arch).tar.gz"
    }

    /// Says what the host is, that it is a Mac with the app on it, or that the
    /// Linux package is what it uses: a copy of one's own goes before that.
    private static let probe = """
    echo "cx-host $(uname -s) $(uname -m)"; \
    for a in /Applications/ContermX.app "$HOME/Applications/ContermX.app"; do [ -d "$a" ] && echo "cx-app $a"; done; \
    [ -x /usr/lib/conterm-x/Helpers/cx ] && [ ! -e "$HOME/.local/share/conterm-x" ] && echo cx-package; true
    """

    /// Everything happens in a new folder, which takes the old one's place only
    /// once a server started from it has run a shell. Programs that are running
    /// keep the files they have open, and the paths their shells were given
    /// lead to the new ones.
    private static let unpack = """
    d="$HOME/.local/share/conterm-x"; mkdir -p "$HOME/.local/share" && n=$(mktemp -d "$d.new.XXXXXX") && t=$(mktemp -d) || exit 1; \
    trap "rm -rf \\"$n\\" \\"$t\\"" EXIT; \
    gzip -dc | tar -xof - -C "$n" || { echo "cx: cannot unpack the archive" >&2; exit 1; }; \
    (export CX_SOCKET="$t/s" CX_IDLE_EXIT=1 SHELL=/bin/sh; cd / && p=$("$n/Helpers/cx" new) && "$n/Helpers/cx" kill "$p") \
    || { echo "cx: the new version does not run there; nothing was changed" >&2; exit 1; }; \
    trap "" HUP INT TERM; \
    if [ -e "$d" ]; then mv "$d" "$n.old" || exit 1; fi; \
    mv "$n" "$d" || { mv "$n.old" "$d"; exit 1; }; rm -rf "$n.old"; \
    echo "cx-panes $("$d/Helpers/cx" ls | wc -l)"
    """

    /// Blocks until done, and returns what to tell the user.
    public static func install(on host: String, archive: String?) throws -> String {
        guard CxRemote.isValid(host) else { throw CxSocket.Failure("not a host: \(host)") }
        let name = CxRemote.display(host)
        let seen = try answers(CxRemote.run(host, probe))
        guard let kind = seen["cx-host"], let system = kind.first, let machine = kind.last else {
            throw CxSocket.Failure("cannot tell what kind of machine \(name) is")
        }
        if system == "Darwin" {
            if let app = seen["cx-app"] { return "\(name) is a Mac and has the app: \(app.joined(separator: " "))" }
            throw CxSocket.Failure("\(name) is a Mac; install the Conterm X app there")
        }
        guard system == "Linux" else { throw CxSocket.Failure("\(name) runs \(system), which Conterm X does not support") }
        let archs = ["x86_64": "x86_64", "amd64": "x86_64", "aarch64": "aarch64", "arm64": "aarch64"]
        guard let arch = archs[machine] else {
            throw CxSocket.Failure("\(name) is \(machine); Conterm X runs on x86_64 and aarch64")
        }
        // A copy beside the package would hide its updates.
        if archive == nil, seen["cx-package"] != nil {
            return """
            \(name) has the conterm-x package, which apt updates: sudo apt install --only-upgrade conterm-x
            For a copy in your home folder that is used instead, name an archive: cx -S \(CxRemote.quoted(host)) install FILE
            """
        }
        let file = archive ?? bundled(arch)
        guard let data = FileHandle(forReadingAtPath: file) else {
            throw CxSocket.Failure(archive != nil ? "cannot read \(file)" :
                "this copy of Conterm X has no build for \(arch) Linux; name an archive: cx -S \(CxRemote.quoted(host)) install FILE")
        }
        let panes = try answers(CxRemote.run(host, unpack, input: data))["cx-panes"]?.first.flatMap(Int.init) ?? 0
        // Last, the way everything else will use it.
        let fd = try CxRemote.connect(host)
        defer { close(fd) }
        guard try CxSocket.call(fd, .init(op: .ping)).ok else { throw CxSocket.Failure("installed, but the server on \(name) refuses") }
        let done = "installed on \(name) (\(arch) Linux)"
        return panes == 0 ? done : done + """
        ; \(panes) \(panes == 1 ? "shell keeps" : "shells keep") running
        on the server already there, which is replaced once they have all ended
        """
    }

    /// The lines of ours among whatever a login prints, by their first word.
    private static func answers(_ text: String) -> [String: [String]] {
        var all: [String: [String]] = [:]
        for l in text.split(separator: "\n") where l.hasPrefix("cx-") {
            let w = l.split(separator: " ").map(String.init)
            all[w[0]] = Array(w.dropFirst())
        }
        return all
    }
}
