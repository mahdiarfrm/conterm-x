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
        /// Only as large as the dots, wherever they are in the view.
        private let picture = CALayer()
        private var link: CADisplayLink?
        private var observer: NSObjectProtocol?
        private var pointer: CGPoint?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(picture)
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
            let scale = window?.backingScaleFactor ?? 2
            var box = CGRect.null
            if frame.opacity > 0 {
                for d in frame.dots { box = box.union(CGRect(x: d.x - d.radius, y: d.y - d.radius, width: 2 * d.radius, height: 2 * d.radius)) }
            }
            box = box.isNull ? box : box.insetBy(dx: -1, dy: -1).integral
            guard !box.isNull, let c = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8,
                                                 bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { picture.contents = nil; return }
            c.scaleBy(x: scale, y: scale)

            // Dots of one brightness share a fill; a fill for each would be slow.
            var silver = [CGMutablePath?](repeating: nil, count: 17), violet = silver
            func add(_ d: Swarm.Dot, to paths: inout [CGMutablePath?], _ light: Double) {
                let i = min(16, Int((light * 16).rounded()))
                guard i > 0 else { return }
                let path = paths[i] ?? CGMutablePath()
                paths[i] = path
                path.addEllipse(in: CGRect(x: d.x - d.radius - box.minX, y: box.maxY - d.y - d.radius, width: 2 * d.radius, height: 2 * d.radius))
            }
            for d in frame.dots {
                // Dim ink on a light ground is harder to see than dim light on a dark one.
                let light = isDark ? d.brightness : pow(d.brightness, 0.68)
                add(d, to: &silver, light * (1 - d.violet))
                add(d, to: &violet, min(1, light * 1.25) * d.violet)
            }
            let ink = CGColor(gray: isDark ? 0.95 : 0.12, alpha: 1), lit = CGColor(red: 0.518, green: 0.278, blue: 1, alpha: 1)
            for (paths, colour) in [(silver, ink), (violet, lit)] {
                for (i, path) in paths.enumerated() {
                    guard let path else { continue }
                    c.addPath(path)
                    c.setFillColor(colour.copy(alpha: Double(i) / 16)!)
                    c.fillPath()
                }
            }
            picture.contents = c.makeImage()
            picture.contentsScale = scale
            picture.opacity = Float(frame.opacity)
            picture.frame = CGRect(x: box.minX, y: bounds.height - box.maxY, width: box.width, height: box.height)
        }
    }
}
