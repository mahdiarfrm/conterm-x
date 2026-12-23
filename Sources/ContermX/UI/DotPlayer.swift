import AppKit
import SwiftUI

/// Draws dots on a display link of its own. In a `Canvas` each frame would
/// also update the SwiftUI views around it, which costs more than the dots.
struct DotPlayer: NSViewRepresentable {
    struct Moment {
        let time: Double
        let size: CGSize
        /// From the top left, while it is over the view.
        let pointer: CGPoint?
    }
    struct Frame {
        var dots: [Swarm.Dot]
        var opacity = 1.0
        /// Frames a second from here on; 0 is no more until the next update.
        var rate: Float = 60
    }
    let paint: @MainActor (Moment) -> Frame
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> Canvas { Canvas() }

    func updateNSView(_ view: Canvas, context: Context) {
        view.paint = paint
        view.isDark = scheme == .dark
        view.wake()
    }

    static func dismantleNSView(_ view: Canvas, coordinator: ()) { view.stop() }

    final class Canvas: NSView {
        var paint: (@MainActor (Moment) -> Frame)?
        var isDark = true
        /// A layer for each dot. The render server draws them, for a fraction
        /// of what filling their circles here would take.
        private let field = CALayer()
        private var discs: [CALayer] = []
        private var link: CADisplayLink?
        private var observer: NSObjectProtocol?
        private var pointer: CGPoint?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(field)
        }
        required init?(coder: NSCoder) { nil }

        /// A tracking area sees the pointer without taking clicks from what is
        /// underneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self))
        }
        override func mouseMoved(with event: NSEvent) {
            let at = convert(event.locationInWindow, from: nil)
            pointer = CGPoint(x: at.x, y: bounds.height - at.y)
        }
        override func mouseExited(with event: NSEvent) { pointer = nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            // A display link goes on in a window that is covered.
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                                                              queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }
                    self.link?.isPaused = !window.occlusionState.contains(.visible)
                }
            }
            wake()
        }

        func wake() {
            guard window != nil, link == nil else { return }
            let link = displayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
        }

        @objc private func step(_ link: CADisplayLink) {
            guard let frame = paint?(.init(time: link.timestamp, size: bounds.size, pointer: pointer)) else { return }
            draw(frame)
            if frame.rate == 0 {
                link.invalidate()
                self.link = nil
            } else if link.preferredFrameRateRange.preferred != frame.rate {
                link.preferredFrameRateRange = .init(minimum: frame.rate, maximum: frame.rate, preferred: frame.rate)
            }
        }

        private func draw(_ frame: Frame) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            field.opacity = Float(frame.opacity)
            let shown = frame.opacity > 0 ? frame.dots.count : 0
            while discs.count < shown {
                let disc = CALayer()
                disc.minificationFilter = .trilinear
                field.addSublayer(disc)
                discs.append(disc)
            }
            let images = isDark ? Disc.onDark : Disc.onLight
            for (i, disc) in discs.enumerated() {
                guard i < shown else {
                    if !disc.isHidden { disc.isHidden = true }
                    continue
                }
                let d = frame.dots[i]
                // Dim ink on a light ground is harder to see than dim light on a dark one.
                let light = isDark ? d.brightness : pow(d.brightness, 0.68)
                let image = images[Int((min(1, max(0, d.violet)) * Double(images.count - 1)).rounded())]
                if disc.isHidden { disc.isHidden = false }
                if disc.contents as AnyObject !== image { disc.contents = image }
                disc.opacity = Float(min(1, light * (1 + 0.25 * d.violet)))
                disc.frame = CGRect(x: d.x - d.radius, y: bounds.height - d.y - d.radius, width: 2 * d.radius, height: 2 * d.radius)
            }
        }
    }

    /// One disc in each step from ink to violet.
    @MainActor
    private enum Disc {
        static let onDark = make(ink: 0.95), onLight = make(ink: 0.12)

        private static func make(ink: Double) -> [CGImage] {
            let violet = (0.518, 0.278, 1.0), side = 32
            return (0...8).compactMap { step in
                let v = Double(step) / 8
                guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                c.setFillColor(red: ink + (violet.0 - ink) * v, green: ink + (violet.1 - ink) * v, blue: ink + (violet.2 - ink) * v, alpha: 1)
                c.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
                return c.makeImage()
            }
        }
    }
}
