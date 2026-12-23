import SwiftUI

/// Where a letter of dots stands: its middle, and the side `Swarm` takes.
struct LetterPlace: Equatable {
    var middle: CGPoint
    var side: CGFloat
    /// The wordmark's X is this much narrower than the square letter.
    static let narrow = 0.96

    init(middle: CGPoint, side: CGFloat) { self.middle = middle; self.side = side }

    /// Over the glass X of a wordmark drawn in `canvas`, outline on outline.
    init(in canvas: CGRect) {
        middle = CGPoint(x: canvas.minX + canvas.width * 0.8458, y: canvas.minY + canvas.height * 0.4987)
        side = canvas.height * 0.9868
    }

    /// A dot of the letter when no wave moves it.
    func rest(_ d: DotLetter.Dot) -> CGPoint {
        CGPoint(x: middle.x + d.x * side * 0.48 * Self.narrow, y: middle.y + d.y * side * 0.48)
    }

    func narrowed(_ d: Swarm.Dot) -> Swarm.Dot {
        var d = d
        d.x = middle.x + (d.x - middle.x) * Self.narrow
        return d
    }
}

private func smooth(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }
private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

/// The welcome's X: glass in the wordmark, and on the other pages dots in the
/// window's corner. Every dot flies on a spring of its own, so it can turn
/// round at any moment.
@MainActor
final class CornerLetter: ObservableObject {
    /// All dots are back in the wordmark; the glass takes over.
    @Published private(set) var isHome = true

    private struct Flight { var at = 0.0, speed = 0.0 }
    private var flights: [Flight] = []
    /// For each dot of the large letter, the one it becomes in the small.
    private var partner: [Int] = []
    private let large = Swarm(), small = Swarm()
    private var last: Double?
    private var isAway: Bool?
    private var since = 0.0, opacity = 0.0
    private var page: Int?

    func frame(_ now: DotPlayer.Moment, home: LetterPlace, corner: LetterPlace, isAway: Bool, page: Int, isConnecting: Bool, still: Bool) -> DotPlayer.Frame {
        let from = DotLetter.fitting(home.side).dots, to = DotLetter.fitting(corner.side).dots
        if flights.count != from.count || self.isAway == nil {
            flights = .init(repeating: .init(at: isAway ? 1 : 0), count: from.count)
            partner = from.map { d in to.indices.min { hypot(to[$0].x - d.x, to[$0].y - d.y) < hypot(to[$1].x - d.x, to[$1].y - d.y) }! }
            opacity = isAway ? 1 : 0
        }
        if self.isAway != isAway {
            self.isAway = isAway; since = 0
            if isAway { tell(isHome: false) }
        }
        let step = min(1.0 / 15, max(0, now.time - (last ?? now.time)))
        last = now.time; since += step

        let pointer = now.pointer.map { CGPoint(x: ($0.x - corner.middle.x) / corner.side * 2, y: ($0.y - corner.middle.y) / corner.side * 2) }
        if self.page != page {
            // Entering the connected form anew sends its one strong wave.
            if self.page != nil { small.advance(to: now.time, form: .connecting, side: corner.side, finger: pointer, calm: still) }
            self.page = page
        }
        small.advance(to: now.time, form: isConnecting ? .connecting : .connected, side: corner.side, finger: pointer, calm: still)
        // At this size the dim dots would be lost on the moving ground.
        let there = small.dots(around: corner.middle).map { d in
            var d = corner.narrowed(d)
            d.brightness = min(1, 0.42 + 0.68 * d.brightness)
            d.radius *= 1.2
            return d
        }

        if still { return crossFade(from, there, home, isAway, step) }

        let target = isAway ? 1.0 : 0, h = step / 4
        var isFlying = false
        for i in flights.indices {
            var f = flights[i]
            // The side nearest to where it goes leaves first.
            let lead = (isAway ? 1 : -1) * (from[i].x + from[i].y) / 2
            if since > from[i].delay * 0.12 + (lead + 1) * 0.09 {
                for _ in 0..<4 { f.speed += ((target - f.at) * 95 - f.speed * 16.5) * h; f.at += f.speed * h }
            }
            if abs(f.at - target) < 0.002, abs(f.speed) < 0.02 { f = .init(at: target) } else { isFlying = true }
            flights[i] = f
        }
        if isAway, !isFlying {
            opacity = 1
            let isLively = isConnecting || small.since < 1.4 || pointer.map { hypot($0.x, $0.y) < 3 } == true
            return .init(dots: there, rate: isLively ? 40 : 15)
        }
        if !isAway, !isFlying { tell(isHome: true) }
        opacity = min(1, max(0, opacity + step / (isAway || isFlying ? 0.08 : -0.3)))
        guard opacity > 0 else { return .init(dots: [], rate: 0) }

        large.advance(to: now.time, form: .connecting, side: home.side, finger: nil, calm: false)
        let here = large.dots(around: home.middle).map(home.narrowed)
        guard here.count == from.count, there.count == to.count else { return .init(dots: there) }
        let dots = from.indices.map { i -> Swarm.Dot in
            let t = flights[i].at, u = min(1, max(0, t)), a = here[i], b = there[partner[i]], rest = home.rest(from[i])
            // At home it stands exactly on the glass; the waves come as it leaves.
            let loose = smooth(u * 8), x = mix(rest.x, a.x, loose), y = mix(rest.y, a.y, loose)
            // Up first, then along under the window's top edge.
            let viaX = mix(x, b.x, 0.25 + 0.2 * from[i].delay), viaY = b.y + home.side * (0.08 + 0.4 * from[i].delay)
            var d = a
            d.x = mix(mix(x, viaX, t), mix(viaX, b.x, t), t)
            d.y = mix(mix(y, viaY, t), mix(viaY, b.y, t), t)
            d.radius = mix(a.radius, b.radius, u)
            d.brightness = mix(a.brightness, b.brightness, u)
            d.violet = mix(a.violet, b.violet, u)
            return d
        }
        return .init(dots: dots, opacity: opacity)
    }

    private func crossFade(_ from: [DotLetter.Dot], _ there: [Swarm.Dot], _ home: LetterPlace, _ isAway: Bool, _ step: Double) -> DotPlayer.Frame {
        flights = .init(repeating: .init(at: isAway ? 1 : 0), count: from.count)
        if !isAway { tell(isHome: true) }
        opacity = min(1, max(0, opacity + (isAway ? step : -step) / 0.25))
        return .init(dots: opacity > 0 ? there : [], opacity: opacity, rate: isAway || opacity > 0 ? 20 : 0)
    }

    private func tell(isHome: Bool) {
        guard self.isHome != isHome else { return }
        // A frame may be drawn while SwiftUI updates its views.
        DispatchQueue.main.async { self.isHome = isHome }
    }
}

/// The splash's X: dots gather into the letter, one wave runs through them and
/// they melt into the glass. As the splash leaves they drift off with it.
@MainActor
final class GatheringLetter {
    enum Act { case gather, leave }
    /// From the first dot: when the glass takes over.
    static let melt = 0.72
    private let swarm = Swarm()
    private var act: Act?
    private var began = 0.0

    func frame(_ now: DotPlayer.Moment, at place: LetterPlace, act new: Act) -> DotPlayer.Frame {
        if act != new { act = new; began = now.time }
        let t = now.time - began, letter = DotLetter.fitting(place.side).dots
        let form: Swarm.Form = act == .gather && t < 0.36 ? .connecting : .connected
        swarm.advance(to: now.time, form: form, side: place.side, finger: nil, calm: false)
        let waving = swarm.dots(around: place.middle).map(place.narrowed)
        let opacity = act == .gather ? 1 - smooth((t - Self.melt) / 0.26) : smooth(t / 0.08) * (1 - smooth((t - 0.1) / 0.42))
        guard opacity > 0 || act == .leave && t < 0.1, waving.count == letter.count else { return .init(dots: [], rate: 0) }
        let dots = letter.indices.map { i -> Swarm.Dot in
            let l = letter[i], rest = place.rest(l), angle = Double(i) * 2.399963
            var d = waving[i]
            if act == .gather {
                // Still by the time the glass comes, so that nothing jumps.
                let settled = smooth((t - 0.55) / 0.2), p = smooth((t - l.delay * 0.16) / 0.4), far = (1 - p) * place.side * (0.35 + 0.75 * l.delay)
                d.x = mix(d.x, rest.x, settled) + cos(angle + p * 1.4) * far
                d.y = mix(d.y, rest.y, settled) + sin(angle + p * 1.4) * far
                d.brightness *= p
            } else {
                let p = max(0, t - l.delay * 0.1), far = p * p * place.side * (1.1 + 1.6 * l.delay)
                d.x = rest.x + cos(angle) * far
                d.y = rest.y + sin(angle) * far * 0.7 - far * 0.8
                d.radius *= max(0.3, 1 - p)
                // As the glass was when it left.
                d.violet = l.isThin ? 1 : 0
            }
            return d
        }
        return .init(dots: dots, opacity: max(opacity, 0.001))
    }
}
