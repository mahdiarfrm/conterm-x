import AppKit
import SwiftUI

/// A sphere of dots, turning. With agents on, its dots fall into one line that
/// a wave runs along. The loops are keyframes played by the render server;
/// drawn by the app, they would cost it several percent of a core.
struct StageSphere: NSViewRepresentable {
    let isLined, light, still: Bool

    func makeNSView(context: Context) -> DotsView { DotsView() }
    func updateNSView(_ view: DotsView, context: Context) { view.show(isLined: isLined, light: light, still: still) }

    final class DotsView: NSView {
        private static let count = 240, turn = 18.0, wave = 2.8
        /// Evenly spread over a unit sphere, along a golden spiral.
        private static let places: [SIMD3<Double>] = (0..<count).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(count), ring = (1 - y * y).squareRoot()
            let angle = Double(i) * .pi * (3 - 5.0.squareRoot())
            return SIMD3(cos(angle) * ring, y, sin(angle) * ring)
        }

        private struct Pose { let at: CGPoint; let depth, size: Double }
        private struct Shown: Equatable { let isLined, light, still: Bool; let size: CGSize }

        private let dots = (0..<count).map { _ in CALayer() }
        private var wanted = (isLined: false, light: false, still: false)
        private var shown: Shown?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for dot in dots {
                dot.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
                dot.cornerRadius = 4
                layer?.addSublayer(dot)
            }
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); apply() }

        func show(isLined: Bool, light: Bool, still: Bool) {
            wanted = (isLined, light, still)
            apply()
        }

        private func apply() {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let new = Shown(isLined: wanted.isLined, light: wanted.light, still: wanted.still, size: bounds.size)
            guard new != shown else { return }
            let gathers = shown.map { $0.isLined != new.isLined && !new.still } ?? false
            shown = new
            let period = new.isLined ? Self.wave : Self.turn, frames = new.isLined ? 24 : 36, now = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, dot) in dots.enumerated() {
                dot.backgroundColor = new.light ? .black : .white
                // Each leaves for its place in its own time.
                let delay = gathers ? Double(i * 37 % Self.count) / Double(Self.count) * 0.45 : 0, travel = gathers ? 0.75 : 0
                let begin = now + delay + travel
                let poses = (0...frames).map { pose(i, at: begin + period * Double($0) / Double(frames), lined: new.isLined) }
                let first = poses[0]
                if gathers, let live = dot.presentation() {
                    move(dot, from: live, to: first, begin: now + delay, duration: travel)
                } else {
                    dot.removeAnimation(forKey: "gather")
                }
                set(dot, first)
                dot.removeAnimation(forKey: "loop")
                if !new.still { loop(dot, poses, begin: begin, period: period) }
            }
            CATransaction.commit()
        }

        private func set(_ dot: CALayer, _ pose: Pose) {
            dot.position = pose.at
            dot.opacity = Float(pose.depth)
            dot.transform = CATransform3DMakeScale(pose.size / 8, pose.size / 8, 1)
        }

        private func move(_ dot: CALayer, from live: CALayer, to pose: Pose, begin: Double, duration: Double) {
            func basic(_ key: String, _ from: Any?, _ to: Any) -> CABasicAnimation {
                let a = CABasicAnimation(keyPath: key)
                a.fromValue = from
                a.toValue = to
                return a
            }
            let all = CAAnimationGroup()
            all.animations = [basic("position", live.position, pose.at), basic("opacity", live.opacity, Float(pose.depth)),
                              basic("transform.scale", live.value(forKeyPath: "transform.scale"), pose.size / 8)]
            all.beginTime = begin
            all.duration = duration
            all.fillMode = .backwards
            all.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.15, 1)
            dot.add(all, forKey: "gather")
        }

        private func loop(_ dot: CALayer, _ poses: [Pose], begin: Double, period: Double) {
            func frames(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
                let a = CAKeyframeAnimation(keyPath: key)
                a.values = values
                a.calculationMode = .linear
                a.duration = period
                return a
            }
            let all = CAAnimationGroup()
            all.animations = [frames("position", poses.map(\.at)), frames("opacity", poses.map(\.depth)),
                              frames("transform.scale", poses.map { $0.size / 8 })]
            all.beginTime = begin
            all.duration = period
            all.repeatCount = .infinity
            all.isRemovedOnCompletion = false
            dot.add(all, forKey: "loop")
        }

        private func pose(_ i: Int, at time: Double, lined: Bool) -> Pose {
            let radius = min(bounds.width, bounds.height) / 2 - 6, mid = CGPoint(x: bounds.midX, y: bounds.midY)
            if lined {
                // Four dots to a place in the line.
                let along = Double(i / 4) / Double(Self.count / 4 - 1) * 2 - 1
                let phase = along * 7 - time / Self.wave * 2 * .pi, depth = 0.6 + 0.4 * cos(phase)
                return Pose(at: CGPoint(x: mid.x + along * (mid.x - 8), y: mid.y + sin(phase) * 0.30 * cos(along * .pi / 2) * radius),
                            // The other three would only thicken its faint parts.
                            depth: i % 4 == 0 ? 0.12 + 0.88 * depth * depth : 0, size: radius * (0.018 + 0.054 * depth))
            }
            let p = Self.places[i], angle = time / Self.turn * 2 * .pi, lean = 0.42
            let x = p.x * cos(angle) + p.z * sin(angle), back = p.z * cos(angle) - p.x * sin(angle)
            let y = p.y * cos(lean) - back * sin(lean), depth = (back * cos(lean) + p.y * sin(lean) + 1) / 2
            return Pose(at: CGPoint(x: mid.x + x * radius, y: mid.y + y * radius), depth: 0.12 + 0.88 * depth * depth,
                        size: radius * (0.018 + 0.034 * depth))
        }
    }
}
