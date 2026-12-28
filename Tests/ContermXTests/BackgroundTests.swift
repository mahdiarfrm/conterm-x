import AppKit
import Testing
@testable import ContermX

/// ⌘Q that leaves the app running, and what comes back after it.
struct BackgroundTests {
    private func answer(_ asker: Quitting.Asker = .person, hasWindows: Bool = true, server: Bool = true,
                        stays: Bool = true, completely: Bool = false, relaunches: Bool = false) -> Quitting {
        Quitting.answer(to: asker, hasWindows: hasWindows, serverKeepsShells: server,
                        staysInBackground: stays, completely: completely, relaunches: relaunches)
    }

    @Test func aPersonsQuitLeavesTheAppRunning() {
        #expect(answer() == .stay)
        #expect(answer(stays: false) == .sayAndQuit)
        #expect(answer(completely: true) == .sayAndQuit)
    }

    /// Else nobody could end it from the Dock.
    @Test func theSecondQuitEndsIt() {
        for asker in [Quitting.Asker.person, .program] { #expect(answer(asker, hasWindows: false) == .quit) }
    }

    /// A restart of the Mac ends the shells of the background too.
    @Test func aRestartAsksWithoutWindowsAsWell() { #expect(answer(.system, hasWindows: false) == .askWhatEnds) }

    @Test func nothingHoldsUpAnUpdateOrAnInstaller() {
        #expect(answer(relaunches: true) == .quit)
        #expect(answer(server: false, relaunches: true) == .quit)
        #expect(answer(.program) == .quit)
    }

    @Test func whatWouldEndIsStillAskedAbout() {
        #expect(answer(.system) == .askWhatEnds)
        for completely in [true, false] { #expect(answer(server: false, completely: completely) == .askWhatEnds) }
        #expect(answer(.program, server: false) == .askWhatEnds)
    }

    private func event(_ id: AEEventID, reason: Bool = false) -> NSAppleEventDescriptor {
        let e = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: id, targetDescriptor: nil,
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if reason { e.setAttribute(.init(enumCode: OSType(kAEReallyLogOut)), forKeyword: AEKeyword(kAEQuitReason)) }
        return e
    }

    @Test func whoAsksIsReadFromTheEvent() {
        #expect(Quitting.asker(of: nil) == .person)
        #expect(Quitting.asker(of: event(AEEventID(kAEQuitApplication), reason: true)) == .system)
        // A link that is being opened, say, says nothing about a quit.
        #expect(Quitting.asker(of: event(AEEventID(kAEOpenDocuments), reason: true)) == .person)
    }

    @Test func theDockAsksForAPersonAndOthersForThemselves() {
        let names: (pid_t) -> String? = { $0 == 7 ? "com.apple.dock" : $0 == 8 ? "com.example.installer" : nil }
        #expect(Quitting.asker(sender: nil, bundleID: names) == .person)
        #expect(Quitting.asker(sender: getpid(), bundleID: names) == .person)
        #expect(Quitting.asker(sender: 7, bundleID: names) == .person)
        #expect(Quitting.asker(sender: 8, bundleID: names) == .program)
        // A script has no bundle.
        #expect(Quitting.asker(sender: 9, bundleID: names) == .program)
    }

    private func window(_ id: String, host: String? = nil, frame: String = "{{10, 20}, {900, 600}}", tabs: Int = 1) -> SessionStore.Window {
        .init(frame: frame, tabs: (0..<tabs).map { .init(title: "\($0)", customTitle: false, cwd: nil, indexLabel: "\($0)") },
              selectedIndex: 0, sessionID: id, host: host)
    }

    @Test func aWindowComesBackAsTheServerHasItWhereItWas() throws {
        let away = Away.Window(record: window("a"))
        let back = try #require(away.restored(known: ["a"]) { window($0, frame: "", tabs: 3) })
        #expect(back.tabs.count == 3)
        #expect(back.frame == "{{10, 20}, {900, 600}}")
    }

    @Test func aSessionThatEndedMeanwhileStaysGone() {
        #expect(Away.Window(record: window("a")).restored(known: ["b"]) { window($0) } == nil)
    }

    @Test func withoutAnAnswerTheWindowIsAsItWasLeft() {
        #expect(Away.Window(record: window("a", tabs: 2)).restored(known: nil) { _ in nil }?.tabs.count == 2)
        #expect(Away.Window(record: window("a", tabs: 2)).restored(known: ["a"]) { _ in nil }?.tabs.count == 2)
        // The server here knows nothing of another machine's.
        #expect(Away.Window(record: window("a", host: "box")).restored(known: []) { _ in nil }?.host == "box")
    }

    @Test func machinesOfAllWindowsAreListenedTo() {
        let away = Away(windows: [.init(record: window("a"), machines: ["box"]), .init(record: window("b"), machines: ["box", "nas"])])
        #expect(away.machines == ["box", "nas"])
    }

    @Test func commandQClosesTheWindowInFront() {
        #expect(Quitting.closesOnly(.session, sessions: 2))
        #expect(!Quitting.closesOnly(.session, sessions: 1))
        #expect(Quitting.closesOnly(.tab, sessions: 1) && Quitting.closesOnly(.panel, sessions: 1))
        #expect(!Quitting.closesOnly(.none, sessions: 3))
    }
}
