import AppKit
import Testing
@testable import ContermX

@MainActor @Suite struct TrafficLightTests {
    /// The buttons keep an even margin through every relayout of the title bar.
    @Test func lightsStayInPlace() throws {
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 800, height: 500),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        WindowChrome.apply(to: w)
        let close = try #require(w.standardWindowButton(.closeButton))
        func check(_ what: String) {
            let top = (close.superview?.bounds.height ?? 0) - close.frame.midY
            #expect(close.frame.minX == WindowChrome.trafficLightLeftX && abs(top - WindowChrome.trafficLightCenterY) < 1, "\(what): \(close.frame)")
        }
        check("at first")
        w.appearance = NSAppearance(named: .aqua); w.layoutIfNeeded(); check("light")
        w.appearance = NSAppearance(named: .darkAqua); w.title = "Renamed"; w.layoutIfNeeded(); check("dark and renamed")
        close.setFrameOrigin(.init(x: 9, y: 9)); check("moved by AppKit")
        let zoom = try #require(w.standardWindowButton(.zoomButton))
        zoom.postsFrameChangedNotifications = false
        zoom.setFrameOrigin(.init(x: 50, y: 20))
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: w)
        #expect(zoom.frame.minY == close.frame.minY && zoom.frame.minX > close.frame.maxX)
        w.setContentSize(.init(width: 900, height: 600)); w.layoutIfNeeded(); check("resized")
        #expect(abs(WindowChrome.trafficLightCenterY - close.frame.height / 2 - WindowChrome.trafficLightLeftX) <= 1)
    }
}
