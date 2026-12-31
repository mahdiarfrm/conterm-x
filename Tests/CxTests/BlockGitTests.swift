import Foundation
import Testing

/// What the blocks ask git, in a repository that names programs for it.
struct BlockGitTests {
    static let hasGit = FileManager.default.isExecutableFile(atPath: "/usr/bin/git")
    static let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/Resources/"

    /// `$P` is a program that leaves a mark, `$F` a file that the last commit holds.
    struct Trap: Sendable, CustomStringConvertible {
        /// `reads`: whether git can still read every file once the program is kept from it.
        var description: String, setup: String, reads = true

        static let partial = """
            O=$(git rev-parse "HEAD:$F"); rm -f ".git/objects/$(echo $O | cut -c1-2)/$(echo $O | cut -c3-)"
            git config core.repositoryformatversion 1; git config extensions.partialClone origin
            git config remote.origin.promisor true; echo b >> "$F"
            """
        static let all: [Trap] = [
            .init(description: "a file watcher", setup: #"git config core.fsmonitor "$P"; echo b >> "$F""#),
            // As long as before and of another time, so that git has to read it.
            .init(description: "a filter", setup: #"""
                git config filter.x.clean "$P"; echo '* filter=x' > .git/info/attributes
                printf 'c\n' > "$F"; touch -t 203001010000 "$F"
                """#),
            .init(description: "a filter that stays, of the worktree, with a name of several parts", setup: #"""
                git config extensions.worktreeConfig true; git config --worktree 'filter.a.b=c.process' "$P"
                git config --worktree 'filter.a.b=c.required' true; echo '* filter=a.b=c' > .git/info/attributes; echo b >> "$F"
                """#),
            .init(description: "a filter in a file that the config includes", setup: #"""
                printf '[filter "y"]\n\tclean = %s\n' "$P" > .git/more; git config include.path more
                echo '* filter=y' > .git/info/attributes; echo b >> "$F"
                """#),
            .init(description: "the ssh of a partial clone", setup: partial + #"""

                git config remote.origin.url ssh://h/x; git config core.sshCommand "$P"
                """#, reads: false),
            .init(description: "a transport of a partial clone that is a program", setup: partial + #"""

                git config remote.origin.url "ext::$P"; git config protocol.ext.allow always
                """#, reads: false),
        ]
    }

    /// The text of a long string that a Lua file names.
    static func script(_ file: String, _ name: String) throws -> String {
        let all = try String(contentsOfFile: resources + file, encoding: .utf8)
        let from = try #require(all.range(of: "local \(name) = "), "\(file) has no \(name)")
        let open = try #require(all.range(of: "[[", range: from.upperBound..<all.endIndex))
        let close = try #require(all.range(of: "]]", range: open.upperBound..<all.endIndex))
        let text = String(all[open.upperBound..<close.lowerBound])
        return text.hasPrefix("\n") ? String(text.dropFirst()) : text
    }

    @discardableResult
    static func sh(_ script: String, _ args: [String] = [], in dir: String, home: String, path: String = "/usr/bin:/bin") throws -> (status: Int32, out: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh"] + args
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        p.environment = ["PATH": path, "HOME": home, "GIT_CONFIG_NOSYSTEM": "1"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus, out)
    }

    /// Sets the trap in a repository. The mark is the file `ran` in `dir`.
    static func plant(_ trap: Trap, in repo: String, file: String, dir: String) throws {
        let made = try sh("""
            set -e; printf '#!/bin/sh\\ntouch "%s/ran"\\n' "$1" > "$1/prog"; chmod +x "$1/prog"; P=$1/prog; F=$2
            \(trap.setup)
            """, [dir, file], in: repo, home: dir)
        try #require(made.status == 0, "the trap could not be set")
    }

    /// A folder of its own with a repository `r` of one commit, and the trap in it.
    static func repository(_ trap: Trap?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("conterm-git-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let made = try sh("git init -q r && cd r && echo a > a.txt && git add a.txt && git -c user.name=t -c user.email=t@example.com commit -qm one",
                          in: dir.path, home: dir.path)
        try #require(made.status == 0, "the repository could not be made")
        if let trap { try plant(trap, in: dir.path + "/r", file: "a.txt", dir: dir.path) }
        return dir
    }
    static func ran(_ dir: URL) -> Bool { FileManager.default.fileExists(atPath: dir.path + "/ran") }

    // Each block is one file, so each has the lines of its own.
    @Test func theBlocksKeepProgramsFromGitInOneWay() throws {
        let all = try [("blocks/review.lua", "git"), ("blocks/todo.lua", "git"), ("blocks/checks.lua", "git"), ("plugins/git.lua", "own")].map { file, name in
            let text = try Self.script(file, name)
            let from = try #require(text.range(of: "own() {\n")), to = try #require(text.range(of: "\n}\n", range: from.upperBound..<text.endIndex))
            return String(text[from.lowerBound..<to.upperBound])
        }
        #expect(Set(all).count == 1)
    }

    @Test(.enabled(if: hasGit), arguments: ["blocks/todo.lua", "blocks/checks.lua"], Trap.all)
    func theFilesAreCountedWithoutAProgramOfTheRepository(_ file: String, _ trap: Trap) throws {
        let dir = try Self.repository(trap)
        defer { try? FileManager.default.removeItem(at: dir) }
        let found = try Self.sh(Self.script(file, "git") + Self.script(file, "snapshot"), [dir.path + "/store", ""], in: dir.path + "/r", home: dir.path)
        #expect(!Self.ran(dir))
        #expect(found.status == 0 && found.out.prefix(40).allSatisfy(\.isHexDigit) && found.out.count >= 41, "\(found)")
    }

    @Test(.enabled(if: hasGit), arguments: Trap.all) func thePluginAsksWithoutAProgramOfTheRepository(_ trap: Trap) throws {
        let dir = try Self.repository(trap)
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = try Self.script("plugins/git.lua", "own"), repo = dir.path + "/r"
        let status = try Self.sh(own, ["status", "--porcelain=v1", "-z", "--ignore-submodules=dirty"], in: repo, home: dir.path)
        let diff = try Self.sh(own, ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty", "--", "a.txt"], in: repo, home: dir.path)
        #expect(!Self.ran(dir))
        #expect(status.status == 0 && status.out == " M a.txt\0", "\(status)")
        if trap.reads { #expect(diff.status == 0 && diff.out.contains("+++ b/a.txt"), "\(diff)") }
    }

    /// The user's own filter is theirs to run. One of the repository with the same
    /// name takes its place, and then neither runs.
    @Test(.enabled(if: hasGit), arguments: [false, true]) func aFilterOfTheUsersOwnConfigStays(_ alsoOfTheRepository: Bool) throws {
        let dir = try Self.repository(nil)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = dir.path + "/r"
        try Self.sh("""
            printf '#!/bin/sh\\ntouch "%s/mine"\\ncat\\n' "$1" > "$1/mine.sh"; chmod +x "$1/mine.sh"
            git config --global filter.x.clean "$1/mine.sh"; echo '* filter=x' > .git/info/attributes
            [ -z "$2" ] || git config filter.x.clean "$1/mine.sh"
            printf 'c\\n' > a.txt; touch -t 203001010000 a.txt
            """, [dir.path, alsoOfTheRepository ? "1" : ""], in: repo, home: dir.path)
        let found = try Self.sh(Self.script("blocks/review.lua", "git") + "g diff --numstat HEAD --", in: repo, home: dir.path)
        #expect(found.status == 0 && found.out == "1\t1\ta.txt\n", "\(found)")
        #expect(FileManager.default.fileExists(atPath: dir.path + "/mine") == !alsoOfTheRepository)
    }

    /// Before 2.26 git can't say whose a filter is, and before 2.31 it takes no
    /// config from the environment: a filter couldn't be kept from it.
    @Test(.enabled(if: hasGit), arguments: [false, true]) func anOldGitGetsNoFilterOrIsNotAsked(_ deaf: Bool) throws {
        let dir = try Self.repository(Trap.all[1])
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(atPath: dir.path + "/bin", withIntermediateDirectories: true)
        try Self.sh("""
            printf '#!/bin/sh\\n%s\\nexec /usr/bin/git "$@"\\n' "$2" > "$1/bin/git"; chmod +x "$1/bin/git"
            """, [dir.path, deaf ? "unset GIT_CONFIG_COUNT" : #"for a; do [ "$a" != --show-scope ] || exit 129; done"#], in: dir.path, home: dir.path)
        let found = try Self.sh(Self.script("blocks/review.lua", "git") + "g diff --numstat HEAD --", in: dir.path + "/r", home: dir.path,
                                path: dir.path + "/bin:/usr/bin:/bin")
        #expect(!Self.ran(dir))
        #expect(deaf ? found.status != 0 && found.out.isEmpty : found.status == 0 && found.out == "1\t1\ta.txt\n", "\(found)")
    }
}
