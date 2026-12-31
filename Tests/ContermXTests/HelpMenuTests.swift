import AppKit
import Testing
@testable import ContermX

@MainActor @Suite struct HelpMenuTests {
    /// Also while no window is open, when something may well have gone wrong.
    @Test func itLeadsToTheGuideAndToANewIssue() throws {
        _ = NSApplication.shared
        let before = NSApp.helpMenu, delegate = AppDelegate()
        defer { NSApp.helpMenu = before }
        let menu = try #require(MainMenu.makeHelpMenu(delegate: delegate).submenu)
        for title in ["Conterm X Guide", "Report an Issue…"] {
            let item = try #require(menu.item(withTitle: title))
            #expect(delegate.responds(to: item.action) && item.target === delegate && delegate.validateMenuItem(item), "\(title)")
        }
    }

    @Test func aNewIssueHasTheVersionsAndNothingElseOfThisMac() throws {
        let url = AppInfo.newIssue, parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(url.absoluteString.hasPrefix("https://github.com/mahdiarfrm/conterm-x/issues/new?body="))
        #expect(parts.queryItems?.map(\.name) == ["body"])
        let body = try #require(parts.queryItems?.first?.value)
        #expect(body.contains("Conterm X \(AppInfo.version), libghostty ") && body.contains("macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)."))
        // Whatever Mac it is made on, only the line with the versions is another.
        let line = try #require(body.split(separator: "\n").first { $0.hasPrefix("Conterm X ") })
        #expect(line.wholeMatch(of: /Conterm X [\d.]+, libghostty [\w.\-]+, macOS [\d.]+ \(\w+\)/) != nil, "\(line)")
        #expect(AppInfo.newIssue(versions: String(line)) == url)
        #expect(AppInfo.newIssue(versions: "1.4.0+83fb956 & more").absoluteString.contains("1.4.0%2B83fb956%20%26%20more"))
    }
}
