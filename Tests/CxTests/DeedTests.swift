import CxCore
import Foundation
import Testing

/// What a terminal is called by.
@Suite struct DeedTests {
    @Test(arguments: [
        ("swift build -c release", "swift build"), ("npm run dev -- --port 80", "npm run dev"), ("git push origin main", "git push"), ("git -C /srv status", "git"),
        ("cd app && make -j8", "make"), ("make test", "make test"), ("sudo apt upgrade", "apt upgrade"), ("docker compose up -d", "docker compose up"),
        ("gh pr list", "gh pr list"), ("nvim +12 src/notes.md", "nvim notes.md"), ("nvim", "nvim"), ("tail -n 100 -f a.log", "tail a.log"), ("man git", "man git"),
        ("python3 -u train.py --lr 0.1", "train.py"), ("python3 -m http.server 80", "http.server"), ("node", "node"), ("bash scripts/build.sh", "build.sh"), ("./run.sh", "run.sh"),
        ("ssh -p 22 bob@box", "ssh box"), ("claude --resume x", "claude"), ("cat big.log | grep error", "grep"), ("for f in *; do convert $f; done", "convert"),
        ("caffeinate -i cargo run", "cargo run"), ("psql", "psql"),
    ]) func aTerminalIsCalledByWhatIsDoneInIt(_ line: String, _ name: String) { #expect(Deed.name(of: line) == name, "\(line)") }

    @Test(arguments: ["ls -la", "cd ~/shop", "clear", "pwd; ls", "echo hi", "export A=1", "source ~/.zshrc", "zsh", "exec zsh", "bash -c 'a.sh b'", "", "  ", " make secret", "$EDITOR", "A=1", "'my tool'"])
    func whatOnlyLooksAroundSaysNothing(_ line: String) { #expect(Deed.name(of: line) == nil, "\(line)") }

    /// What stands on a command line can be long or secret.
    @Test func aNameHoldsNoValues() {
        for line in ["TOKEN=hunter2 deploy hunter2", "TOKEN='a hunter2' deploy", "deploy --token hunter2", "mysql -phunter2", "git clone https://me:hunter2@x.y/z", "cat <<END | deploy\nhunter2\nEND",
                     "nvim scp://me:hunter2@box/a", "node -e 'login(\"a.hunter2\")'", "TOKEN=$(echo hunter2) deploy", "npm login Hunter2", "docker login -p hunter2", "ssh me:hunter2@box",
                     "KEYS=(hunter2 b)", "KEYS=(a \"b)\" hunter2); hunter2=1 deploy", "KEYS+=(hunter2)", "KEYS+=hunter2 deploy"] {
            #expect(Deed.name(of: line)?.lowercased().contains("hunter2") != true, "\(line)")
        }
        #expect((Deed.name(of: String(repeating: "long", count: 30))?.count ?? 99) <= 40)
    }

    @Test func aQuickLookLeavesTheName() {
        let start = Date()
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        var d = Deed()
        #expect(d.name(at: start) == nil)
        // The first says more than nothing, however short it is.
        d.began("git status", at: start)
        #expect(d.name(at: start) == "git status")
        d.ended(at: at(0.1))
        d.began("swift build", at: at(1))
        #expect(d.name(at: at(1.5)) == "git status" && d.name(at: at(2)) == "swift build")
        d.ended(at: at(9))
        d.began("git diff", at: at(10))
        d.ended(at: at(10.2))
        d.began("ls", at: at(11))
        #expect(d.name(at: at(60)) == "swift build")
        d.ended(at: at(60))
        #expect(d.name(at: at(60)) == "swift build")
        d.began("claude", at: at(61))
        d.ended(chat: "Fix the login", at: at(90))
        #expect(d.name(at: at(90)) == "Fix the login")
        // There is no such command: that was typed where a password was wanted.
        d.began("hunter2", at: at(100))
        d.ended(127, at: at(105))
        #expect(d.name(at: at(106)) == "Fix the login")
        var new = Deed()
        new.began("hunter2", at: start)
        new.ended(127, at: at(0.1))
        #expect(new.name(at: at(1)) == nil)
    }

    /// Another machine names the terminal only for as long as it is there.
    @Test func aVisitLeavesNoName() {
        let start = Date()
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        for line in ["ssh box", "ssh -p 22 bob@10.0.0.7", "mosh box", "cd /tmp && ssh box", "ssh box make deploy"] {
            var d = Deed()
            d.began(line, at: start)
            #expect(d.name(at: at(60))?.hasPrefix(line.hasPrefix("mosh") ? "mosh " : "ssh ") == true, "\(line)")
            d.ended(at: at(600))
            #expect(d.name(at: at(600)) == nil, "\(line)")
            d.began("swift build", at: at(601))
            d.ended(at: at(610))
            d.began(line, at: at(611))
            d.ended(255, at: at(900))
            #expect(d.name(at: at(900)) == "swift build", "\(line)")
        }
        #expect(Deed("ssh box").name() == nil && Deed("Fix the ssh login").name() == "Fix the ssh login")
    }

    /// The server keeps it, also over a restart.
    @Test(arguments: [false, true]) func aPaneIsListedWithWhatWasDoneInIt(_ dies: Bool) throws {
        let h = try ServerTests.Harness(), p = try h.start()
        func pane() throws -> Cx.PaneInfo { try #require(try h.call(.init(op: .list)).panes?.first) }
        #expect(try pane().did == nil)
        #expect(try h.cx(["run", p.pane, "ls >/dev/null"]).code == 0)
        #expect(try pane().did == nil && pane().from != nil)
        #expect(try h.cx(["run", p.pane, "hunter2"]).code == 127)
        #expect(try pane().did == nil)
        #expect(try h.cx(["run", p.pane, "make --version >/dev/null 2>&1; mkdir -p work; cd work"]).code >= 0)
        #expect(try pane().did == "make")
        #expect(try h.cx(["run", p.pane, "git --version"]).code >= 0)
        #expect(try pane().did == "make")
        let from = try #require(try pane().from)
        #expect(try !pane().isBlank && pane().cwd != from)
        guard dies else { return }
        usleep(900_000)
        try h.restart(SIGTERM)
        let a = try RestoreTests().reattach(h, p.pane)
        try h.wait("the pane is back") { try h.call(.init(op: .list)).panes?.first != nil }
        #expect(try pane().did == "make" && pane().from == from)
        _ = a
    }

    /// It could have been at work all day.
    @Test func ofAShellThatReportsNothingNoFolderIsTold() throws {
        let h = try ServerTests.Harness()
        var r = Cx.Request(op: .new)
        (r.env, r.cwd, r.text) = (h.zsh.merging(["SHELL": "/bin/sh"]) { $1 }, h.dir.path, "sleep 5.4; echo LATE-$((40+2)); sleep 30")
        let p = try #require(try h.call(r).pane)
        func pane() throws -> Cx.PaneInfo { try #require(try h.call(.init(op: .list)).panes?.first) }
        #expect(try pane().from != nil)
        try h.waitText(p, "LATE-42")
        #expect(try pane().from == nil && !pane().isBlank)
    }

    /// Once the agent has gone, its chat is what was done there.
    @Test func aChatStaysTheNameOfItsPane() throws {
        let h = try ServerTests.Harness(), p = try h.start().pane
        // The mark in bytes: in a shell without a language it can't be named.
        try h.send(p, "printf '\\e]9;conterm-agent:claude:working\\a\\e]2;\\xe2\\x9c\\xb3 Fix the login\\a'; cat; printf '\\e]2;~/shop\\a'\r")
        try h.wait("the agent") { try h.call(.init(op: .list)).panes?.first.map { $0.agent != nil && $0.title?.hasSuffix("Fix the login") == true } == true }
        try h.send(p, "\u{04}")
        try h.wait("the agent is gone") { try h.call(.init(op: .list)).panes?.first.map { $0.agent == nil } == true }
        #expect(try h.call(.init(op: .list)).panes?.first?.did == "Fix the login")
    }
}
