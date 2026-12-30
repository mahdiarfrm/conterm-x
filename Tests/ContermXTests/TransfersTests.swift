@testable import ContermX
import CxCore
import Foundation
import Testing

@MainActor @Suite struct TransfersTests {
    private func transfer(_ id: String, _ state: Cx.Transfer.State = .running, _ moved: Int64 = 0, of bytes: Int64? = 100) -> Cx.Transfer {
        var t = Cx.Transfer(id: id, name: id + ".jpg")
        t.from = "studio"; t.state = state; t.moved = moved; t.bytes = bytes
        return t
    }

    @Test func oneThatBeginsShowsItself() {
        let all = Transfers()
        #expect(!all.isWorthAButton)
        all.take(.init(transfer: transfer("a", .running, 50)))
        all.take(.init(transfer: transfer("b", .running, 0, of: 300)))
        #expect(all.fresh == ["b", "a"] && all.isWorthAButton && all.fraction == 0.125)
        all.dismiss("a")
        all.take(.init(transfer: transfer("a", .running, 60)))
        #expect(all.fresh == ["b"], "hidden, it stays so")
        var lost = transfer("a", .paused, 60)
        lost.reason = "The connection was lost"
        all.take(.init(transfer: lost))
        #expect(all.fresh == ["a", "b"], "now it needs the user")
        all.take(.init(transfer: transfer("b", .stopped)))
        #expect(all.fresh == ["a"] && all.unfinished.map(\.id) == ["a"])
        all.take(.init(removed: "a"))
        #expect(all.fresh.isEmpty && all.fraction == nil)
    }

    /// The list may be open where nobody looks, or have gone with its window.
    @Test func oneThatBeginsShowsItselfWhereverTheListIs() {
        let all = Transfers(), window = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        all.open(in: window)
        all.take(.init(transfer: transfer("a")))
        #expect(all.fresh == ["a"] && all.isOpen(in: window))
        all.take(.init(transfer: transfer("a", .stopped)))
        all.closed(window)
        #expect(!all.isOpen(in: window))
        all.take(.init(transfer: transfer("b")))
        #expect(all.fresh == ["b"], "in the next window")
        all.open(in: window)
        #expect(all.fresh.isEmpty, "they are in the list")
        all.take(.init(transfer: transfer("c")))
        all.close()
        #expect(all.fresh.isEmpty, "and were seen there")
    }

    @Test func aWindowTakesItsListAlong() {
        let all = Transfers()
        autoreleasepool { all.open(in: AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)) }
        #expect(!all.isWorthAButton)
    }

    /// What was over before the app looked is only in the list.
    @Test func thePastStaysInTheList() {
        let all = Transfers()
        var t = transfer("a", .done)
        t.changed = 0
        all.take(.init(transfer: t))
        #expect(all.fresh.isEmpty && !all.isWorthAButton && all.all.count == 1)
    }

    /// A small file has arrived before the first word of it.
    @Test func aQuickOneIsSeenWhenItIsHere() {
        let all = Transfers()
        all.take(.init(transfer: transfer("a", .done, 100)))
        #expect(all.fresh == ["a"])
        // What was sent from here is no news to who sent it.
        var sent = transfer("b", .done, 100)
        sent.to = "studio"; sent.from = nil
        all.take(.init(transfer: sent))
        // Nor is what the server has kept from before.
        all.take(.init(transfer: transfer("c", .done, 100)), isNews: false)
        #expect(all.fresh == ["a"])
    }

    @Test func itsSizeMayNotBeKnown() {
        #expect(Transfers.fraction([transfer("a", .running, 1, of: nil)]) == nil)
        #expect(Transfers.fraction([transfer("a", .running, 0, of: 0)]) == 0)
    }

    @Test func onlyWhatCannotRunHasOpen() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("folder"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("A.app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["a.txt", "a.command", "a.sh", "plain", "a.terminal", "a.webloc"] { try Data("x".utf8).write(to: dir.appendingPathComponent(n)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path + "/plain")
        func opens(_ n: String) -> Bool {
            var t = transfer("a", .done)
            t.paths = [dir.path + "/" + n]
            return Transfers.toOpen(t) != nil
        }
        #expect(opens("a.txt") && opens("folder"))
        for n in ["a.command", "a.sh", "plain", "a.terminal", "a.webloc", "A.app", "gone"] { #expect(!opens(n), "\(n)") }
        // What was sent from here is no arrival.
        var sent = transfer("a", .done)
        sent.to = "studio"; sent.from = nil; sent.paths = [dir.path + "/a.txt"]
        #expect(Transfers.arrived(sent).isEmpty)
    }

    @Test func itsLineSaysWhatMatters() {
        var t = transfer("a", .running, 6_100_000, of: 14_200_000)
        t.speed = 2_000_000
        #expect(TransferDetail.text(t) == "6.1 of 14.2 MB · 2.0 MB/s · 4 s left")
        t.state = .paused
        t.reason = "The connection was lost"
        #expect(TransferDetail.text(t) == "Paused · The connection was lost · 6.1 of 14.2 MB")
        t.state = .done
        #expect(TransferDetail.text(t) == "14.2 MB · Received")
    }

    @Test @MainActor func theListMakesWayAndIsMadeWayFor() {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false), list = Transfers.shared
        defer { list.close() }
        list.open(in: state)
        state.notificationsOpen = true
        #expect(!list.isOpen(in: state))
        list.open(in: state)
        #expect(list.isOpen(in: state) && !state.notificationsOpen)
    }
}
