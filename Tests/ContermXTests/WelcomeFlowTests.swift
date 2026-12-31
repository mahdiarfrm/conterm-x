import AppKit
import SwiftUI
import Testing
@testable import ContermX

/// The welcome: how a run moves, what it starts from and what it leaves alone.
@MainActor
struct WelcomeFlowTests {
    private func flow(_ start: WelcomeFlow.Choices = .init(), light: Bool = false) -> WelcomeFlow {
        WelcomeFlow(start: start, startsLight: light)
    }

    @Test func nextGoesThroughEveryPageAndEndsOnce() {
        let run = flow()
        var ends = 0
        run.onDone = { ends += 1 }
        var seen = [run.page]
        while !run.isLast { run.next(); seen.append(run.page) }
        #expect(seen == WelcomeFlow.Page.allCases)
        #expect(ends == 0)
        run.next(); run.next(); run.end()
        #expect(run.isLeaving)
        #expect(ends == 0)
        run.back()
        #expect(run.isLast)
        run.complete(); run.complete()
        #expect(ends == 1)
        #expect(run.choices == run.start)
    }

    @Test func backStopsAtTheFirstPage() {
        let run = flow()
        run.next(); run.next()
        run.back()
        #expect(run.page == .look)
        #expect(!run.isForward)
        run.back(); run.back()
        #expect(run.page == .welcome)
        #expect(!run.canGoBack)
    }

    @Test func theDefaultsAreDarkBlurredWithAgentsOff() {
        #expect(WelcomeFlow.Choices() == .init(look: .dark, isBlurred: true, fontSize: 13, agents: false, status: []))
    }

    @Test func onlyAgentsOfThisMacAreOffered() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("conterm-welcome-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(AgentIntegration.found(home: home.path) == [])
        for folder in [".gemini", ".codex", ".config/opencode"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        #expect(AgentIntegration.found(home: home.path) == [.codex, .opencode, .gemini])
    }

    /// Turned on or off at the end, and those that nobody touched are left alone.
    @Test func theStatusSwitchesAreWrittenAtTheEnd() {
        let prefs = Preferences()
        defer { prefs.hasLaunched = false; prefs.hasCompletedSetup = false }
        func run(_ change: (inout Set<AgentIntegration>) -> Void) -> [AgentIntegration: Bool] {
            let run = WelcomeFlow(start: .init(status: [.claude, .gemini]), found: [.claude, .codex, .gemini], prefs: prefs)
            var written: [AgentIntegration: Bool] = [:]
            run.setStatus = { written[$0] = $1 }
            change(&run.choices.status)
            #expect(written.isEmpty)
            run.end()
            return written
        }
        #expect(run { _ in } == [:])
        #expect(run { $0.insert(.codex); $0.remove(.claude) } == [.codex: true, .claude: false])
    }

    /// The window opens at 700 points, 140 of which are the bar and the title's.
    @Test func theAgentsFitTheirPage() {
        _ = NSApplication.shared
        let run = WelcomeFlow(start: .init(), found: AgentIntegration.allCases)
        run.choices.status = Set(AgentIntegration.allCases)
        let height = NSHostingView(rootView: StageAgents(flow: run).frame(width: 370)).fittingSize.height
        // The words above them take 170.
        #expect(height > 200 && height < 390, "\(height)")
    }

    @Test func startsFromTheThemeInUse() {
        func look(_ theme: String?, follows: Bool = false, light: String? = nil, dark: String? = nil) -> WelcomeFlow.Look {
            WelcomeFlow.look(theme: theme, follows: follows, light: light, dark: dark)
        }
        #expect(look("Conterm X") == .dark)
        #expect(look("Conterm X Light") == .light)
        #expect(look("Nord") == .keep)
        #expect(look(nil) == .keep)
        #expect(look("Conterm X", follows: true, light: "Conterm X Light", dark: "Conterm X") == .matchMac)
        #expect(look("Nord", follows: true, light: "Nord Light", dark: "Nord") == .keep)
    }

    @Test func theWindowShowsAPickAtOnce() {
        let run = flow()
        var shown: [Bool] = []
        run.onLook = { shown.append($0) }
        run.choices.look = .light
        run.choices.fontSize = 15
        run.choices.look = .dark
        #expect(shown == [true, false])
    }

    /// Someone with light glass around a dark theme keeps it.
    @Test func theLookItStartedFromKeepsItsTint() {
        let run = flow(light: true)
        #expect(run.isLight)
        run.choices.look = .matchMac
        run.choices.look = .dark
        #expect(run.isLight)
    }

    @Test func onlyAFirstLaunchNeedsIt() {
        let prefs = Preferences()
        defer { prefs.hasLaunched = false; prefs.hasCompletedSetup = false }
        prefs.hasLaunched = false; prefs.hasCompletedSetup = false
        #expect(prefs.needsWelcome)
        // Used the app before there was a welcome.
        prefs.hasLaunched = true
        #expect(!prefs.needsWelcome)
        prefs.hasLaunched = false; prefs.hasCompletedSetup = true
        #expect(!prefs.needsWelcome)
    }
}
