import Foundation

/// What a command line sets to work, in a word: what sort of work it is, and what
/// to call it while it goes on.
public struct WorkName: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case build, test, install, download, copy, git, search, serve
        /// Something is changed on other machines, or in a cloud.
        case remote
        case other
    }
    public let kind: Kind
    /// "Building"; for a program that says nothing about its work, its name.
    public let title: String
    init(_ kind: Kind, _ title: String) { self.kind = kind; self.title = title }

    /// Nil for what somebody sits at, such as an editor, a pager or a shell: that
    /// is no work that goes on by itself. Of several commands it is the first
    /// with work of a known sort, as `cd app && make` builds.
    public init?(of line: String) {
        var other: WorkName?
        for words in ShellLine.commands(in: line) {
            switch Self.look(words[...]) {
            case .passes: continue
            case .sits: return nil
            case .works(let name) where name.kind == .other: other = other ?? name
            case .works(let name): self = name; return
            }
        }
        guard let other else { return nil }
        self = other
    }

    private enum Look { case passes, sits, works(WorkName) }

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    private static let passing = words("cd pushd popd export source . set unset alias unalias echo printf true false : mkdir touch clear eval test [ local read trap ulimit umask ls pwd")
    private static let sitting = words("""
    vi vim nvim view nano pico emacs emacsclient hx helix micro kak ed joe less more most man info top htop btop btm gtop nvtop glances iotop \
    tmux screen zellij byobu claude codex gemini opencode aider pi goose amp cursor-agent fzf lazygit lazydocker k9s tig gitui ranger yazi nnn lf mc broot ncdu \
    psql mysql sqlite3 mongosh redis-cli irb ghci iex lldb gdb bc ftp sftp telnet ssh-copy-id passwd visudo crontab watch journalctl fg wait
    """)

    /// What a program does, whatever comes after it.
    private static let programs: [String: WorkName] = {
        var all: [String: WorkName] = [:]
        func add(_ names: String, _ kind: Kind, _ title: String) { for n in words(names) { all[n] = WorkName(kind, title) } }
        add("cmake ninja gcc g++ cc c++ clang clang++ rustc swiftc tsc webpack rollup esbuild bazel buck2 meson ant javac kotlinc zig parcel configure autogen.sh latexmk pdflatex hugo", .build, "Building")
        add("pytest jest vitest mocha rspec phpunit ctest tox nose2 playwright cypress ava karma bats", .test, "Testing")
        add("curl wget aria2c yt-dlp youtube-dl axel", .download, "Downloading")
        add("cp rsync scp ditto dd rclone", .copy, "Copying")
        add("mv", .copy, "Moving")
        add("tar zip gzip xz zstd bzip2 7z", .copy, "Packing")
        add("unzip gunzip unxz unzstd unrar", .copy, "Unpacking")
        add("grep egrep fgrep rg ag ack find fd mdfind locate", .search, "Searching")
        add("uvicorn gunicorn hypercorn nginx redis-server postgres mysqld mongod nodemon ngrok http-server live-server php-fpm", .serve, "Serving")
        add("ansible ansible-playbook", .remote, "Ansible")
        add("rm", .other, "Deleting")
        add("sleep", .other, "Waiting")
        return all
    }()

    /// What the first word after a runner such as npm or cargo asks for.
    private static func task(_ word: String) -> WorkName? {
        // `test:unit` is a test, `lint-fix` a lint.
        switch word.split(whereSeparator: { ":-_".contains($0) }).first.map(String.init) ?? word {
        case "build", "compile", "bundle", "dist", "pack", "package", "archive", "assemble", "release", "check", "all": WorkName(.build, "Building")
        case "test", "tests", "spec", "e2e", "coverage", "bench": WorkName(.test, "Testing")
        case "install", "i", "ci", "add", "update", "upgrade", "sync", "restore", "get", "reinstall", "dist-upgrade", "full": WorkName(.install, "Installing")
        case "dev", "start", "serve", "server", "preview", "s": WorkName(.serve, "Serving")
        case "deploy", "publish": WorkName(.remote, "Deploying")
        case "download", "fetch", "pull": WorkName(.download, "Downloading")
        case "search": WorkName(.search, "Searching")
        case "lint", "format", "fmt": WorkName(.test, "Checking")
        default: nil
        }
    }

    private static let runners = words("npm pnpm yarn bun deno cargo go swift gradle gradlew mvn mvnw dotnet mix rake make gmake just task xcodebuild poetry uv pdm composer bundle rails php flask next vite astro nuxt remix ng vue-cli-service jekyll ollama wrangler flutter sbt lein cabal stack nix turbo nx lerna fly vercel netlify")
    private static let installers = words("brew apt apt-get dnf yum zypper apk pip pip3 pipx gem port snap flatpak conda mamba nala winget mas softwareupdate")
    private static let interpreters = words("python python2 python3 node ruby perl php deno bun bash sh zsh fish lua Rscript julia tsx ts-node osascript pwsh")

    private static func look(_ words: ArraySlice<String>) -> Look {
        guard let first = words.first else { return .passes }
        let name = (first as NSString).lastPathComponent, rest = words.dropFirst(), bare = ShellLine.plain(rest), sub = bare.first ?? ""
        // One that comes after an option may be its value, and that a secret.
        let next = rest.first == bare.first ? sub : ""
        func other() -> Look { .works(.init(.other, title(name, next))) }
        if passing.contains(name) { return .passes }
        if sitting.contains(name) || ShellLine.opensShell(words.joined(separator: " ")) { return .sits }

        switch name {
        // What runs at the other end counts.
        case "ssh", "autossh", "mosh": return SSHDial(Array(words)).map { d in WorkName(of: d.command.joined(separator: " ")).map { .works($0) } ?? .works(.init(.remote, title(name, d.host))) } ?? .passes
        case "npx", "bunx", "pnpx", "uvx": return rest.isEmpty ? .sits : look(rest.drop { $0.hasPrefix("-") })
        case "tail": return .sits
        case "git": return git(sub, rest)
        case "gh", "glab": return .works(.init(.git, title(name, next)))
        case "cx": return ["cp", "update"].contains(sub) ? .works(.init(.copy, "Copying")) : .sits
        case "docker", "podman", "nerdctl", "docker-compose", "container":
            let what = sub == "compose" ? bare.dropFirst().first ?? "" : sub
            switch what {
            case "build", "buildx": return .works(.init(.build, "Building"))
            case "pull": return .works(.init(.download, "Pulling"))
            case "push": return .works(.init(.remote, "Pushing"))
            case "up": return .works(.init(.serve, "Serving"))
            case "logs", "attach", "stats", "top": return .sits
            default: return .works(.init(.remote, title(name, next)))
            }
        case "kubectl", "oc", "helm", "terraform", "tofu", "pulumi", "aws", "gcloud", "az", "doctl", "flyctl", "sam", "cdk", "serverless", "skaffold":
            if ["logs", "edit", "console", "explore"].contains(sub) { return .sits }
            // Often after options, such as the namespace.
            let doing = bare.lazy.compactMap { ["apply": "Applying", "plan": "Planning", "destroy": "Destroying", "deploy": "Deploying", "up": "Applying", "install": "Deploying", "upgrade": "Deploying"][$0] }.first
            return .works(.init(.remote, doing ?? title(name, next)))
        case "tar": return .works(.init(.copy, rest.first.map { $0.contains("x") && !$0.contains("c") } == true ? "Unpacking" : "Packing"))
        case "vite", "next", "astro", "nuxt", "jekyll", "rails", "flask", "ollama":
            if let t = task(sub) { return .works(t) }
            return sub.isEmpty && name == "vite" ? .works(.init(.serve, "Serving")) : other()
        default: break
        }
        if let known = programs[name] { return .works(known) }
        if installers.contains(name) {
            return task(sub).map { .works($0) } ?? (name == "softwareupdate" ? .works(.init(.install, "Installing")) : other())
        }
        if runners.contains(name) {
            // `npm run build`, `uv run pytest`, `bundle exec rspec`.
            if ["run", "exec", "x", "dlx"].contains(sub), let at = rest.firstIndex(of: sub) {
                let then = rest[rest.index(after: at)...].drop { $0.hasPrefix("-") }
                if ["npm", "pnpm", "yarn", "bun", "deno", "just", "task", "turbo", "nx"].contains(name), let t = then.first.flatMap(task) { return .works(t) }
                if ["uv", "poetry", "pdm", "bundle", "pnpm", "yarn", "npm"].contains(name), !then.isEmpty { return look(then) }
                return other()
            }
            if name == "php", rest.contains("-S") { return .works(.init(.serve, "Serving")) }
            if let t = bare.lazy.compactMap(task).first { return .works(t) }
            if ["make", "gmake", "just", "xcodebuild", "gradle", "gradlew", "task"].contains(name) { return .works(.init(.build, "Building")) }
            if ["yarn", "pnpm", "bun"].contains(name), bare.isEmpty { return .works(.init(.install, "Installing")) }
        }
        if interpreters.contains(name) {
            if let m = rest.firstIndex(of: "-m") {
                let module = rest[rest.index(after: m)...]
                if module.first?.hasSuffix("http.server") == true { return .works(.init(.serve, "Serving")) }
                return module.isEmpty ? .sits : look(module)
            }
            if rest.contains(where: { ["-c", "-e"].contains($0) }) { return .works(.init(.other, name)) }
            guard !sub.isEmpty else { return .sits }
            let script = (sub as NSString).lastPathComponent
            return .works(task((script as NSString).deletingPathExtension) ?? .init(.other, title(script, "")))
        }
        // A script is called after what it does as a task is.
        if first.contains("/"), let t = task((name as NSString).deletingPathExtension) { return .works(t) }
        return other()
    }

    private static func git(_ sub: String, _ rest: ArraySlice<String>) -> Look {
        let doing = ["push": "Pushing", "pull": "Pulling", "fetch": "Fetching", "clone": "Cloning", "commit": "Committing", "merge": "Merging", "rebase": "Rebasing",
                     "checkout": "Switching", "switch": "Switching", "gc": "Tidying", "submodule": "Fetching", "lfs": "Fetching", "bisect": "Bisecting"]
        if ["log", "diff", "show", "blame", "reflog", ""].contains(sub) || rest.contains("-p") || rest.contains("-i") { return .sits }
        return .works(.init(.git, doing[sub] ?? title("git", rest.first == sub ? sub : "")))
    }

    /// A program and the word after it, if that is short and says what it does:
    /// anything else could be long, or not for everybody's eyes.
    private static func title(_ name: String, _ word: String) -> String {
        let last = (word as NSString).lastPathComponent, isPlain = !last.isEmpty && last.count <= 20 && last.allSatisfy { $0.isLetter || $0.isNumber || "._-:".contains($0) }
        let whole = isPlain ? "\(name) \(last)" : name
        return whole.count > 28 ? whole.prefix(27) + "…" : whole
    }
}
