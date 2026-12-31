import CxCore
import Testing
@testable import ContermX

struct UploadTests {
    @Test func itGoesWhereTheShellIs() {
        #expect([nil, "~", "~/a b", "/srv"].map(Upload.place) == ["", "", "a b/", "/srv/"])
    }

    /// A title names a machine, and any program can write one, also on the far
    /// end. The files go where the pane's own `ssh` leads, or nowhere.
    @Test func theyGoOnlyWhereThePanesOwnSSHLeads() throws {
        let web = try #require(SSHDial(address: "me@web")), bank = try #require(SSHDial(address: "bank"))
        // No `ssh` runs there: the title was made up, or is of one that ended.
        #expect(Upload.course(.own, said: bank) == .stay)
        #expect(Upload.course(.reached("me@web", folder: nil), said: nil) == .scp(web))
        #expect(Upload.course(.reached("me@web", folder: "/srv"), said: SSHDial(address: "WEB")) == .scp(web))
        // The far end says that the shell went on. From here that can't be told
        // from a lie, and a machine that the Mac knows may have that name.
        #expect(Upload.course(.reached("me@web", folder: nil), said: bank) == .refused("bank is reached from web, not from this Mac. Nothing was sent."))
        #expect(Upload.course(.outOfReach("db is reached from web, not from this Mac"), said: web) == .refused("db is reached from web, not from this Mac. Nothing was sent."))
        #expect(Upload.course(.reached("-oProxyCommand=x", folder: nil), said: nil) == .refused("“-oProxyCommand=x” can’t be the name of a machine."))
    }

    @Test func pathsAreSafeInAShell() {
        #expect(Upload.quoted("/srv/app/a-1.txt") == "/srv/app/a-1.txt")
        #expect(Upload.quoted("/srv/a b$(id).txt") == "'/srv/a b$(id).txt'")
        #expect(Upload.quoted("it's") == #"'it'\''s'"#)
    }

    @Test func aRefusalSaysWhatToDo() {
        #expect(Upload.reason("root@web: Permission denied (publickey).\n", status: 255, target: "web").contains("ssh-add"))
        #expect(Upload.reason("ssh: Could not resolve hostname web: nodename\n", status: 255, target: "web").contains("~/.ssh/config"))
        #expect(Upload.reason("\n  \nscp: disk full\nmore", status: 1, target: "web") == "scp: disk full")
        #expect(Upload.reason("", status: 7, target: "web") == "scp exited 7")
    }
}

@MainActor
struct WindowThemeValueTests {
    @Test func aThemeWhoseFileIsGoneIsDropped() {
        let known = { (id: String?) in id == "A" ? id : nil }
        let both = WindowTheme(fixed: "gone", light: "gone", dark: "gone", followsSystem: true).withoutMissing(known)
        #expect(both == WindowTheme())
        let one = WindowTheme(light: "A", dark: "gone", followsSystem: true).withoutMissing(known)
        #expect(one == WindowTheme(light: "A", followsSystem: true))
    }

    @Test func goingBackToTheSharedThemeForgetsThePair() {
        var theme = WindowTheme(light: "A", dark: "B", followsSystem: true)
        theme.pick(nil)
        #expect(!theme.isOwn && !theme.followsSystem)
    }
}
