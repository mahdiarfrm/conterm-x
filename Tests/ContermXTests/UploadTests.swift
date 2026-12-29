import Testing
@testable import ContermX

struct UploadTests {
    @Test func itGoesWhereTheShellIs() {
        #expect([nil, "~", "~/a b", "/srv"].map(Upload.place) == ["", "", "a b/", "/srv/"])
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
