import AppKit
import CoreImage

/// The way of a free window back into its tab. What the window showed shrinks
/// into the tab, so that it is seen where it went. The terminals themselves are
/// in their place from the start: only a picture flies, and it takes no clicks.
@MainActor
final class TabFlight {
    /// One at a time: the next begins where this one is cut short.
    private static var current: TabFlight?

    private let window: NSWindow
    private let picture = CALayer()

    /// What is still in the free window, with the terminals, which draw into
    /// surfaces AppKit doesn't copy.
    struct Departure {
        let image: CGImage?
        let frame: NSRect
        /// Light or dark, as the window was.
        let appearance: NSAppearance

        @MainActor init?(_ wc: WindowController, _ tab: Tab) {
            let window = wc.window
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window.isVisible, !window.isMiniaturized,
                  window.isOnActiveSpace, !window.styleMask.contains(.fullScreen), let content = window.contentView else { return nil }
            frame = window.frame
            appearance = window.effectiveAppearance
            let panes = tab.paneTree.root.leaves()
            image = Self.draw(content, panes.compactMap { $0.controller?.view }, panes.compactMap { ($0.content as? EditorHost)?.view })
        }

        @MainActor private static func draw(_ content: NSView, _ terminals: [NSView], _ editors: [EditorView]) -> CGImage? {
            guard content.bounds.width > 1, let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
            content.cacheDisplay(in: content.bounds, to: rep)
            guard let into = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return rep.cgImage }
            func put(_ image: CGImage, over view: NSView) {
                var at = content.convert(view.bounds, from: view)
                if content.isFlipped { at.origin.y = content.bounds.height - at.maxY }
                into.clear(at)
                into.draw(image, in: at)
            }
            let painter = CIContext(options: [.cacheIntermediates: false])
            for view in terminals {
                guard view.window === content.window, let surface = TerminalPicture.surface(of: view.layer) else { continue }
                let image = CIImage(ioSurface: surface)
                if let image = painter.createCGImage(image, from: image.extent.integral) { put(image, over: view) }
            }
            for view in editors where view.window === content.window {
                if let image = view.picture(scale: content.window?.backingScaleFactor ?? 2) { put(image, over: view) }
            }
            return rep.cgImage
        }
    }

    /// `landed` is called as the picture reaches the tab.
    static func start(_ from: Departure, to target: NSRect, landed: @escaping () -> Void) {
        cancel()
        let flight = TabFlight(from, to: target)
        current = flight
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { landed() }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { if current === flight { cancel() } }
    }

    static func cancel() {
        current?.window.orderOut(nil)
        current = nil
    }

    private static let duration = 0.56

    private init(_ from: Departure, to target: NSRect) {
        let area = from.frame.union(target)
        window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.level = .floating
        window.collectionBehavior = [.transient, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: area.size))
        view.wantsLayer = true
        window.contentView = view

        let start = from.frame.offsetBy(dx: -area.minX, dy: -area.minY), end = target.offsetBy(dx: -area.minX, dy: -area.minY)
        picture.contents = from.image
        picture.contentsGravity = .resizeAspectFill
        from.appearance.performAsCurrentDrawingAppearance {
            // In place of the glass, which AppKit doesn't copy.
            picture.backgroundColor = NSColor.windowBackgroundColor.cgColor
            picture.borderColor = NSColor.separatorColor.cgColor
        }
        picture.borderWidth = 1
        picture.masksToBounds = true
        picture.cornerCurve = .continuous
        picture.frame = end
        picture.cornerRadius = end.height / 2
        picture.opacity = 0
        view.layer?.addSublayer(picture)

        func fly(_ key: String, _ a: Any, _ b: Any) {
            let spring = CASpringAnimation(perceptualDuration: 0.46, bounce: 0.06)
            spring.keyPath = key
            spring.fromValue = a
            spring.toValue = b
            spring.duration = Self.duration
            picture.add(spring, forKey: key)
        }
        fly("position", NSValue(point: CGPoint(x: start.midX, y: start.midY)), NSValue(point: CGPoint(x: end.midX, y: end.midY)))
        fly("bounds.size", NSValue(size: start.size), NSValue(size: end.size))
        fly("cornerRadius", 16, end.height / 2)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.55, 1]
        fade.duration = Self.duration
        picture.add(fade, forKey: "opacity")
        window.orderFront(nil)
    }
}

extension AppState {
    /// Where the tab is in this window's bar or sidebar, on the screen. Nil when
    /// it is scrolled away or the list is hidden.
    func placeInList(of tab: Tab) -> NSRect? {
        guard let window = ownWindow, window.isVisible, window.isOnActiveSpace, let content = window.contentView else { return nil }
        // The list that isn't in use is there too, out of sight.
        func isSeen(_ view: NSView) -> Bool {
            let seen = view.visibleRect.intersection(view.bounds)
            return seen.width > view.bounds.width / 2 && seen.height > view.bounds.height / 2
        }
        func find(_ view: NSView) -> NSView? {
            if let c = view as? ClickCatcher.CatcherView, c.dragType == TabDrag.pasteboardType,
               c.dragPayload == TabDrag.payload(for: tab.id), isSeen(c) { return c }
            for sub in view.subviews { if let hit = find(sub) { return hit } }
            return nil
        }
        guard let view = find(content) else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}
