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

    /// The canvas of the wordmark whose glass X stands here.
    var canvas: CGRect {
        let height = side / 0.9868, width = height * WelcomeWordmark.aspect
        return CGRect(x: middle.x - width * 0.8458, y: middle.y - height * 0.4987, width: width, height: height)
    }

    func narrowed(_ d: Swarm.Dot) -> Swarm.Dot {
        var d = d
        d.x = middle.x + (d.x - middle.x) * Self.narrow
        return d
    }
}

private func smooth(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }
private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

/// The welcome's X: glass in the wordmark, and on the other pages in the
/// window's corner, where it goes from dots to glass and back. Every dot flies
/// on a spring of its own, so it can turn round at any moment.
@MainActor
final class CornerLetter: ObservableObject {
    /// All dots are back in the wordmark; the glass takes over.
    @Published private(set) var isHome = true
    /// The corner's dots are melting into glass, or have.
    @Published private(set) var isGlass = false
    /// How long the front between dots and glass takes, and how soft it is.
    static let melting = 0.9, soft = 0.5
    /// How long the corner stays dots, and glass: long enough for the violet
    /// of the glass to come and go.
    private static let asDots = 4.0, asGlass = 6.0

    private struct Flight { var at = 0.0, speed = 0.0 }
    private var flights: [Flight] = []
    /// For each dot of the large letter, the one it becomes in the small.
    private var partner: [Int] = []
    private let large = Swarm(), small = Swarm()
    private var last: Double?
    private var isAway: Bool?
    private var since = 0.0, opacity = 0.0
    private var page: Int?
    private var glass = 0.0, turnsGlass = false, dwelt = 0.0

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
            loosen()
        }
        let isStirred = pointer.map { hypot($0.x, $0.y) < 1.6 } == true
        if !isAway || isConnecting || isStirred || still { loosen() }
        small.advance(to: now.time, form: isConnecting ? .connecting : .connected, side: corner.side, finger: pointer, calm: still)
        // At this size the dim dots would be lost on the moving ground.
        var there = small.dots(around: corner.middle).map { d in
            var d = corner.narrowed(d)
            d.brightness = min(1, 0.42 + 0.68 * d.brightness)
            d.radius *= 1.2
            return d
        }
        // Dots about to fly off have to be seen at once.
        let change = step / (isAway ? Self.melting : 0.12)
        glass += min(change, max(-change, (turnsGlass ? 1 : 0) - glass))
        if glass > 0, there.count == to.count {
            for i in there.indices { there[i] = melted(there[i], to[i], corner) }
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
            dwelt += step
            if dwelt > (turnsGlass ? Self.asGlass : Self.asDots) { turnsGlass.toggle(); dwelt = 0; tell(isGlass: turnsGlass) }
            if glass == 1 { return .init(dots: [], rate: 20) }
            let isLively = glass > 0 || turnsGlass || isConnecting || small.since < 1.4 || pointer.map { hypot($0.x, $0.y) < 3 } == true
            return .init(dots: there, rate: isLively ? 60 : 30)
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

    /// The front goes from the thin stroke's foot to its head. A dot lights up
    /// as it passes, stands still on the letter and is gone into the glass.
    private func melted(_ dot: Swarm.Dot, _ l: DotLetter.Dot, _ corner: LetterPlace) -> Swarm.Dot {
        let along = (l.x - l.y + 2) / 4, k = smooth((glass * (1 + Self.soft) - along) / Self.soft), flash = sin(k * .pi), rest = corner.rest(l)
        var d = dot
        d.x = mix(d.x, rest.x, smooth(k * 2)); d.y = mix(d.y, rest.y, smooth(k * 2))
        d.radius *= 1 + 0.35 * flash
        d.brightness = min(1, d.brightness + 0.6 * flash) * (1 - smooth(k * 2 - 1))
        return d
    }

    private func loosen() {
        dwelt = 0
        guard turnsGlass else { return }
        turnsGlass = false
        tell(isGlass: false)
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

    private func tell(isGlass: Bool) {
        DispatchQueue.main.async { self.isGlass = isGlass }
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
