import CxCore
import Testing
@testable import ContermX

/// Which machine a pane shows, and what is said when nothing can be opened there.
@MainActor @Suite struct ReachTests {
    @Test func theFirstNameAfterAnSSHIsThatOfItsMachine() {
        let p = Pane()
        p.dials(SSHDial(host: "box"))
        #expect(p.wentOn == nil)
        // It calls itself something else than `ssh` does.
        p.remoteHost = "ip-10-0-0-7"
        p.hear(farName: "ip-10-0-0-7")
        #expect(p.wentOn == nil)
        // From there somewhere else, and back again.
        p.remoteHost = "db"
        p.hear(farName: "db")
        #expect(p.wentOn == "db")
        p.hear(farName: "ip-10-0-0-7")
        #expect(p.wentOn == nil)
        // The next one starts over.
        p.remoteDial = nil
        p.dials(SSHDial(host: "db"))
        p.remoteHost = "db"
        p.hear(farName: "db")
        #expect(p.wentOn == nil)
    }

    @Test func anSSHSeenInAnSSHGoesFurther() {
        let p = Pane()
        p.dials(SSHDial(host: "gate"))
        p.remoteHost = "gate"
        // `gate` never said its name, its shell only showed the next command.
        p.dials(SSHDial(host: "db"))
        p.remoteHost = "db"
        #expect(p.wentOn == "db")
    }

    /// A shell over there tells of its commands too, and then the `ssh` still runs.
    @Test func itComesHomeOnlyOnceTheSSHIsOver() {
        let p = Pane()
        p.cwd = "/here"
        p.dials(SSHDial(host: "box"))
        p.remoteHost = "box"
        p.hear(farPrompt: "box", "~/work")
        #expect(p.cwd == "~/work" && p.cwdIsRemote)
        var runs = Cx.Reply(ok: true)
        runs.text = "box"
        #expect(!p.comesHome(runs) && !p.comesHome(nil) && !p.comesHome(Cx.Reply(ok: false)) && p.remoteHost == "box")
        #expect(p.comesHome(Cx.Reply(ok: true)))
        #expect(p.remoteHost == nil && p.remoteDial == nil && p.cwd == "/here" && !p.cwdIsRemote)
        #expect(!p.comesHome(Cx.Reply(ok: true)))
    }

    /// Whatever is shown in a pane can write its title.
    @Test func aTitleAloneLeadsNowhere() {
        let p = Pane()
        p.dials(SSHDial(user: "bob", host: "box", port: "7"))
        p.remoteHost = "box"
        var said = Cx.Reply(ok: true)
        #expect(AppState.wayOut(of: p, said) == nil)
        said.text = "gate"
        #expect(AppState.wayOut(of: p, said) == "gate")
        // From before the question was known.
        #expect(AppState.wayOut(of: p, Cx.Reply(ok: false)) == "ssh://bob@box:7" && AppState.wayOut(of: p, nil) == "ssh://bob@box:7")
    }

    @Test func aTitleThatIsMoreThanANameIsNoDial() {
        for title in ["ssh -J %r@gate 'x$=IFS-oProxyCommand=x@box'", "ssh -J 'a;x;@gate' box", "ssh -l '$(x)' box", "ssh -i '$(x)' box", "ssh -p '22;x' box", "mosh '$(x)'"] {
            #expect(extractSshDial(from: title) == nil && extractSshTarget(from: title) == nil, "\(title)")
        }
        #expect(AppState.keyLine("$(x)") == nil && AppState.keyLine("ssh://box?key=$(x)") == nil)
    }

    /// Many a server has its shell's place in the title and reports nothing.
    @Test func aTitleSaysWhereAShellIs() {
        #expect(farPrompt("bob@box: ~/work").map { [$0.host, $0.folder] } == ["box", "~/work"])
        #expect(farPrompt("root@db-1.example.com:/srv/a b").map { [$0.host, $0.folder] } == ["db-1.example.com", "/srv/a b"])
        for other in ["bob@\(localHostnames.first ?? "localhost"): ~", "bob@box: make", "bob@box: ~bob", "bob@box: ~/.../x", "vim bob@box: ~", "box: ~"] {
            #expect(farPrompt(other) == nil, "\(other)")
        }
        let p = Pane()
        p.cwd = "/Users/me"
        p.dials(SSHDial(host: "box"))
        p.remoteHost = "box"
        p.hear(farPrompt: "ip-10-0-0-7", "~/work")
        #expect(p.cwd == "~/work" && p.cwdIsRemote && p.remoteHost == "box" && p.wentOn == nil)
        p.hear(farPrompt: "db", "/srv")
        #expect(p.cwd == "/srv" && p.remoteHost == "db" && p.wentOn == "db")
        p.hear(farPrompt: "ip-10-0-0-7", "~/work")
        #expect(p.remoteHost == "box" && p.wentOn == nil)
        // One that reports its folder as well knows it better.
        p.far.reports = true
        p.cwd = "/home/bob/work"
        p.hear(farPrompt: "ip-10-0-0-7", "~/work")
        #expect(p.cwd == "/home/bob/work")
    }

    @Test func aBlockFromElsewhereSaysWhereItIsFrom() {
        #expect(Pane(type: "files").awayHost == nil)
        #expect(Pane(type: "files", host: "ssh://bob@box:2222?key=/k").awayHost == "box:2222")
        #expect(Pane(type: "files", host: "ts://mini").awayHost == "mini")
        #expect(Pane(type: "files", host: "box").awayMachine == .other)
    }

    @Test func whatHappensOnTheWayIsOnThePill() {
        let p = Pane()
        p.reaching = .init(name: "box")
        #expect(PillState.of(p, ended: nil, machine: "here") == .reaching(.init(name: "box")))
        #expect(p.reaching?.words == "Connecting to box…")
        p.reaching?.installs = true
        #expect(p.reaching?.words == "Installing on box…")
        #expect(PillState.of(p, ended: nil, machine: "here").kind == "installs")
    }

    @Test func aKeyIsGivenTheWayTheSSHWent() {
        #expect(AppState.isDenied(CxSocket.Failure("bob@box: Permission denied (publickey,password).")))
        #expect(!AppState.isDenied(CxSocket.Failure("connect to host box port 22: Connection refused")))
        #expect(AppState.isTooOld("there is no type of block “review”; there are files, log"))
        #expect(!AppState.isTooOld("/srv/shop isn't in a git repository") && !AppState.isTooOld(nil))
        #expect(AppState.keyLine("box") == "ssh-copy-id box && exit")
        #expect(AppState.keyLine("ssh://bob@box:2222?key=/my%20keys/k&jump=gate") == "ssh-copy-id -i '/my keys/k' -p 2222 -o 'ProxyJump=gate' 'bob@box' && exit")
    }
}
