import Foundation

/// A command line as far as it tells what runs. Not a shell: nothing is
/// expanded, and what can't be read is left as it stands.
public enum ShellLine {
    /// Its simple commands, each in its words. What a wrapper such as `sudo` runs
    /// stands for the wrapper, and variables set before a command are left out.
    public static func commands(in line: String) -> [[String]] {
        split(line).compactMap { words in
            let bare = unwrapped(words)
            return bare.isEmpty ? nil : bare
        }
    }

    /// At the operators that join them. Quotes are honoured, so a `"a && b"`
    /// stays one word.
    private static func split(_ line: String) -> [[String]] {
        var all: [[String]] = [[]], word: String?, quote: Character?, isEscaped = false, last: Character = " ", isList = false
        func endWord() { if let w = word { all[all.count - 1].append(w); word = nil } }
        let characters = Array(line)
        for (i, c) in characters.enumerated() {
            defer { last = c }
            if isEscaped { word = (word ?? "") + String(c); isEscaped = false; continue }
            if let q = quote {
                if c == q { quote = nil } else if c == "\\", q == "\"" { isEscaped = true } else { word?.append(c) }
                continue
            }
            // `A=(b c)` is one word: what it lists doesn't run.
            if isList, !"\\\"'".contains(c) { word?.append(c); isList = c != ")"; continue }
            switch c {
            case "(" where last == "=" && word.map(isAssignment) == true: word?.append(c); isList = true
            case "\\": isEscaped = true
            case "\"", "'": quote = c; word = word ?? ""
            // `2>&1` and `&>` send output elsewhere.
            case "&" where last == ">" || i + 1 < characters.count && characters[i + 1] == ">": word = (word ?? "") + "&"
            case ";", "|", "&", "\n", "(", ")", "`": endWord(); all.append([])
            case " ", "\t": endWord()
            default: word = (word ?? "") + String(c)
            }
        }
        endWord()
        return all.filter { !$0.isEmpty }
    }

    /// Those that run another command, with the options of theirs that take a value.
    private static let wrappers: [String: Set<String>] = [
        "sudo": ["-u", "-g", "-h", "-p", "-C", "-T", "-U", "-D", "-r", "-t"], "doas": ["-u", "-C"], "command": [], "exec": ["-a"], "time": ["-o", "-f"],
        "nohup": [], "env": ["-u", "-C", "-S"], "builtin": [], "nice": ["-n"], "ionice": ["-c", "-n"], "caffeinate": ["-t", "-w"],
        "stdbuf": ["-i", "-o", "-e"], "unbuffer": [], "timeout": ["-s", "-k"], "gtimeout": ["-s", "-k"], "arch": [], "noglob": [],
    ]

    private static func isAssignment(_ word: String) -> Bool {
        guard let at = word.firstIndex(of: "="), let first = word.first, first.isLetter || first == "_" else { return false }
        return (word[..<at].last == "+" ? word[..<at].dropLast() : word[..<at]).allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func unwrapped(_ words: [String]) -> [String] {
        var rest = words[...]
        while let first = rest.first, isAssignment(first) { rest.removeFirst() }
        guard let first = rest.first, let valued = wrappers[(first as NSString).lastPathComponent] else { return Array(rest) }
        let whole = Array(rest)
        rest.removeFirst()
        while let w = rest.first, w.hasPrefix("-") || isAssignment(w) {
            rest.removeFirst()
            if valued.contains(w) { rest = rest.dropFirst() }
        }
        if first.hasSuffix("timeout") { rest = rest.dropFirst() }
        // By itself, as `sudo -i` is.
        return rest.isEmpty ? whole : unwrapped(Array(rest))
    }

    /// The words that are neither options nor sent elsewhere.
    static func plain(_ words: some Sequence<String>) -> [String] {
        words.filter { !$0.hasPrefix("-") && !$0.contains(">") && !$0.contains("<") }
    }

    /// Whether what it runs last is a shell somewhere else, or another one here:
    /// what goes on in the pane from then on is typed into that.
    public static func opensShell(_ line: String) -> Bool {
        guard let words = commands(in: line).last, let first = words.first else { return false }
        let name = (first as NSString).lastPathComponent, rest = words.dropFirst(), bare = plain(rest)
        switch name {
        case "ssh", "mosh", "autossh": return SSHDial(words).map { $0.command.isEmpty && $0.hasShell } ?? false
        case "bash", "zsh", "sh", "fish", "dash", "ksh", "nu", "pwsh": return bare.isEmpty && !rest.contains("-c")
        case "su", "login", "nix-shell", "et": return true
        case "sudo", "doas": return rest.contains { $0 == "-i" || $0 == "-s" }
        case "docker", "podman", "nerdctl", "kubectl", "oc", "container":
            guard ["exec", "run"].contains(bare.first ?? ""), rest.contains(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("t") || $0 == "--tty" }) else { return false }
            return ["bash", "zsh", "sh", "fish", "ash"].contains((words.last! as NSString).lastPathComponent)
        case "tailscale", "vagrant", "colima", "lima", "limactl", "multipass", "orb", "distrobox", "toolbox":
            return ["ssh", "shell", "enter"].contains(bare.first ?? "") || name == "lima" && bare.isEmpty
        default: return false
        }
    }
}
