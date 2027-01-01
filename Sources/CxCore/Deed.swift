import Foundation

extension Cx.PaneInfo {
    /// What was last done in it; see `Deed`.
    public var deed: String? { Deed.of(self) }
    /// Nothing was done in it that says what it is for, and it is where it was
    /// opened: that says only where somebody was then.
    public var isBlank: Bool { type == nil && agent == nil && deed == nil && from != nil && (cwd == nil || cwd == from) }
}

/// What was last done in a terminal, as far as that says what it is for: a tab
/// without a name is called by it. A quick look at something doesn't take the
/// name from what was worked on before.
public struct Deed: Codable, Equatable, Sendable {
    /// What runs for less was only a look.
    public static let moment = 1.0

    private var name: String?
    /// What runs now, and since when.
    private var next: String?, since: Date?

    public init(_ name: String? = nil) { self.name = name }

    /// Also when the name of what has begun comes later than the word that
    /// something did.
    public mutating func began(_ line: String?, at time: Date) {
        next = line.flatMap(Self.name(of:))
        since = time
    }
    /// `chat`: what the agent that ended was asked for. With 127 a shell says that
    /// there is no such command: it can be a password, typed too early.
    public mutating func ended(_ code: Int? = nil, chat: String? = nil, at time: Date = Date()) {
        name = chat ?? (code == 127 || next.map(Self.isVisit) == true ? name : name(at: time))
        (next, since) = (nil, nil)
    }
    public func name(at time: Date = Date()) -> String? {
        // A server before 0.35 kept the visit.
        let name = name.flatMap { Self.isVisit($0) ? nil : $0 }
        guard let next, let since, name == nil || time.timeIntervalSince(since) >= Self.moment else { return name }
        return next
    }

    /// `swift build`, `npm run dev`, `nvim notes.md`, `train.py`. Nil for what
    /// only looks around or changes the shell itself, and for a line that was
    /// kept out of the history by a space before it. Of all else on the line, only
    /// what is known to be no value is shown: that can be long, or secret.
    public static func name(of line: String) -> String? {
        guard !line.hasPrefix(" ") else { return nil }
        // What comes after is text for a program.
        let line = line.range(of: "<<").map { String(line[..<$0.lowerBound]) } ?? line
        for words in ShellLine.commands(in: line) {
            if let name = name(words.drop { leading.contains($0) }) { return name.count > 40 ? name.prefix(39) + "…" : name }
        }
        return nil
    }

    /// For a pane in a list. An older server only names the last command.
    static func of(_ p: Cx.PaneInfo) -> String? { p.did ?? (p.from == nil ? p.command.flatMap(name(of:)) : nil) }

    /// By the name of it: `ssh box`. Nothing is known of what is done over there, and
    /// once it is over, the terminal would be called by a place it has left.
    public static func isVisit(_ name: String) -> Bool {
        let parts = name.split(separator: " ")
        return parts.count <= 2 && parts.first.map(visiting.contains) == true
    }
    private static let visiting: Set<Substring> = ["ssh", "mosh", "autossh"]

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    private static let leading = words("do then else elif if while until ! {")
    private static let passing = words("""
    cd pushd popd dirs ls ll la l exa eza tree pwd echo printf cat head clear reset exit logout true false : . source export set unset alias unalias eval test [ [[ \
    local read trap ulimit umask mkdir touch which type where whence command history date whoami id env printenv wc sort uniq kill killall pkill jobs fg bg wait \
    for case function select done fi esac } in bash zsh sh fish dash ksh nu pwsh exec stty tput hash rehash disown df du file stat open pbcopy pbpaste
    """)
    /// The next word is what these are to do.
    private static let runners = words("""
    git npm npx pnpm pnpx yarn bun bunx deno cargo go swift docker podman nerdctl kubectl helm make just task brew gh glab pip pip3 uv poetry pipenv conda \
    gradle gradlew mvn mvnw terraform tofu pulumi dotnet rails rake bundle composer mix flutter dart systemctl launchctl tailscale cx apt apt-get dnf yum pacman nix \
    ansible vercel fly wrangler firebase heroku aws gcloud az turbo nx lerna ollama vagrant php artisan rustup nvm
    """)
    /// And after these, one more.
    private static let groups = words("run compose pr issue repo release workflow exec x tool")
    private static let interpreters = words("python python3 node ruby perl bash zsh sh fish deno bun php lua luajit osascript Rscript tsx ts-node")
    /// Named with the file they have open.
    private static let openers = words("vi vim nvim view nano pico hx helix kak emacs micro less more most bat tail man code zed")

    private static func name(_ words: ArraySlice<String>) -> String? {
        guard let first = words.first else { return nil }
        let program = (first as NSString).lastPathComponent, rest = words.dropFirst()
        if interpreters.contains(program), let script = script(rest) { return script }
        guard !passing.contains(program), isPlain(program) else { return nil }
        if visiting.contains(program[...]) { return SSHDial(Array(words)).map { "\(program) \($0.host)" } ?? program }
        if openers.contains(program) {
            let file = ShellLine.plain(rest).last { !$0.hasPrefix("+") && !$0.contains("://") }.map { ($0 as NSString).lastPathComponent }
            return file.flatMap { isPlain($0) ? "\(program) \($0)" : nil } ?? program
        }
        guard runners.contains(program) else { return program }
        var name = program, left = rest
        while let word = left.popFirst(), isTask(word) {
            name += " " + word
            guard groups.contains(word), left.first.map(isTask) == true else { break }
        }
        return name
    }

    /// The file that is run, or the module. Not what is given as code.
    private static func script(_ words: ArraySlice<String>) -> String? {
        for (i, word) in zip(words.indices, words) {
            if ["-c", "-e", "--eval", "-p", "--print"].contains(word) { return nil }
            if word == "-m" { return words[(i + 1)...].first.flatMap { isPlain($0) ? $0 : nil } }
            guard !word.hasPrefix("-"), word.contains(where: { $0 == "." || $0 == "/" }), !word.contains("://") else { continue }
            let name = (word as NSString).lastPathComponent
            return isPlain(name) ? name : nil
        }
        return nil
    }

    private static func isPlain(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) || first == "." || first == "_" else { return false }
        return s.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
            && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._+-@".unicodeScalars.contains($0) }
    }
    private static func isTask(_ s: String) -> Bool {
        s.utf8.count <= 24 && s.first.map { $0.isASCII && $0.isLowercase } == true
            && s.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D || $0 == 0x3A || $0 == 0x5F }
    }
}
