import AppKit
import CxNvim

/// Something that follows a value without overshooting it, and can be sent
/// elsewhere at any moment.
struct EditorSpring {
    var value: Double, target: Double, velocity = 0.0
    init(_ v: Double) { value = v; target = v }
    var isSettled: Bool { value == target && velocity == 0 }
    mutating func jump(_ to: Double) { value = to; target = to; velocity = 0 }
    mutating func jump() { jump(target) }
    /// `stiffness` is how many times a second it closes most of the way.
    mutating func step(_ dt: Double, _ stiffness: Double) {
        let x = value - target, a = velocity + stiffness * x, e = exp(-stiffness * dt)
        value = target + (x + a * dt) * e
        velocity = (velocity - stiffness * a * dt) * e
        if abs(value - target) < 0.004, abs(velocity) < 0.1 { jump() }
    }
}

/// One of Neovim's windows. Each row is a picture of its own, so what is
/// scrolled only moves, and only rows with other text are drawn.
@MainActor
final class EditorGridLayer {
    let layer = CALayer()
    /// The part that scrolls is seen through this.
    private let body = CALayer(), strip = CALayer()
    /// Its ground goes on around it where it reaches the edge of the view.
    let rim = CAShapeLayer()
    private struct Row { var layer: CALayer, stamp: Int, hidden: [Range<Int>] }
    /// By their place in all that has gone by, so a row keeps its layer while it
    /// is scrolled, and those that have left are there until they are out of
    /// sight.
    private var rows: [Int: Row] = [:]
    /// Those above and below that stay where they are.
    private var fixed: [Int: Row] = [:]
    private var spare: [CALayer] = []

    /// Which row is at the top.
    private(set) var scroll: EditorSpring
    /// Where the fingers have it.
    var finger: Double? { didSet { if finger == nil { waits = false } } }
    /// The fingers are ahead of the rows there are.
    private var waits = false
    private(set) var top = 0, height = 0
    /// How many rows this has drawn, for tests and measurements.
    private(set) var drawn = 0

    init(_ g: NvimScreen.Grid) {
        scroll = .init(Double(g.scrolled))
        body.masksToBounds = true
        body.addSublayer(strip)
        rim.fillRule = .evenOdd
        layer.addSublayer(rim)
        layer.addSublayer(body)
    }
    func reach(_ around: NSEdgeInsets, _ ground: CGColor?) {
        let b = layer.bounds, all = CGRect(x: -around.left, y: -around.top, width: b.width + around.left + around.right, height: b.height + around.top + around.bottom)
        guard let ground, all != b else { rim.path = nil; return }
        let p = CGMutablePath()
        p.addRect(all); p.addRect(b)
        rim.path = p
        rim.fillColor = ground
    }

    func update(_ g: NvimScreen.Grid, _ p: EditorPainter, scale: CGFloat, hidden: (Int) -> [Range<Int>] = { _ in [] }) {
        let cell = p.font.cellSize, width = CGFloat(g.columns) * cell.width, part = g.body
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: CGFloat(g.rows.count) * cell.height)
        body.frame = CGRect(x: 0, y: CGFloat(part.lowerBound) * cell.height, width: width, height: CGFloat(part.count) * cell.height)
        strip.anchorPoint = .zero
        top = part.lowerBound; height = part.count
        var kept: Set<Int> = []
        for (i, r) in g.rows.enumerated() {
            let cover = hidden(i)
            if part.contains(i) {
                let key = g.scrolled + i - top
                kept.insert(key)
                show(r, cover, at: key, in: strip, &rows, p, scale)
            } else { show(r, cover, at: i, in: layer, &fixed, p, scale) }
        }
        for (k, r) in fixed where k >= g.rows.count || part.contains(k) { retire(r); fixed[k] = nil }
        scroll.target = Double(g.scrolled)
        // One that comes from far away needs no more than a window's height to
        // be seen coming.
        if abs(scroll.value - scroll.target) > Double(height) { scroll.value = scroll.target + (scroll.value < scroll.target ? -1 : 1) * Double(height) }
        prune(keeping: kept)
        place(cell)
    }

    private func show(_ r: NvimScreen.Row, _ hidden: [Range<Int>], at key: Int, in parent: CALayer, _ all: inout [Int: Row], _ p: EditorPainter, _ scale: CGFloat) {
        let cell = p.font.cellSize
        var row = all[key] ?? {
            let l = spare.popLast() ?? CALayer()
            l.anchorPoint = .zero
            l.contentsGravity = .topLeft
            return Row(layer: l, stamp: -1, hidden: [])
        }()
        if row.layer.superlayer !== parent { parent.addSublayer(row.layer) }
        if row.stamp != r.stamp || row.hidden != hidden || row.layer.contentsScale != scale {
            row.stamp = r.stamp; row.hidden = hidden
            row.layer.contentsScale = scale
            row.layer.contents = p.picture(r.cells, hidden: hidden)
            drawn += 1
        }
        row.layer.frame = CGRect(x: 0, y: CGFloat(key) * cell.height, width: CGFloat(r.cells.count) * cell.width, height: cell.height)
        all[key] = row
    }
    private func retire(_ r: Row) {
        r.layer.removeFromSuperlayer()
        r.layer.contents = nil
        if spare.count < 64 { spare.append(r.layer) }
    }
    private func prune(keeping: Set<Int>) {
        // What is in sight now or on the way to where it goes.
        let from = Int(min(scroll.value, scroll.target).rounded(.down)) - 1, to = Int(max(scroll.value, scroll.target).rounded(.up)) + height + 1
        for (k, r) in rows where !keeping.contains(k) && !(from..<to).contains(k) { retire(r); rows[k] = nil }
    }
    /// Everything is to be drawn again.
    func forget() {
        for k in rows.keys { rows[k]!.stamp = -1 }
        for k in fixed.keys { fixed[k]!.stamp = -1 }
    }

    private func place(_ cell: CGSize) {
        strip.position = CGPoint(x: 0, y: -(CGFloat(scroll.value) * cell.height * layerScale).rounded() / layerScale)
    }
    private var layerScale: CGFloat { max(1, rows.first?.value.layer.contentsScale ?? 2) }

    /// Moves on by a moment. False once it is where it belongs.
    func step(_ dt: Double, _ stiffness: Double, _ cell: CGSize) -> Bool {
        if let finger {
            // As far as there are rows to show: those beyond are on their way.
            var first = Int(scroll.target), last = first + height
            while rows[first - 1] != nil { first -= 1 }
            while rows[last] != nil { last += 1 }
            let goal = min(max(finger, Double(first)), Double(last - height)), way = goal - scroll.value
            // Those it had to wait for can come many at a time.
            if waits, abs(way) > 1.5 { scroll.value += way * (1 - exp(-90 * dt)) } else { scroll.value = goal; waits = false }
            if goal != finger { waits = true }
            scroll.velocity = 0
        } else {
            guard !scroll.isSettled else { return false }
            scroll.step(dt, stiffness)
        }
        place(cell)
        if scroll.isSettled { prune(keeping: Set(Int(scroll.target)..<Int(scroll.target) + height)) }
        return finger != nil || !scroll.isSettled
    }
    /// How far what is seen is behind what is there, in rows.
    var behind: Double { scroll.target - scroll.value }
    func jump(_ cell: CGSize) {
        scroll.jump()
        place(cell)
        prune(keeping: Set(Int(scroll.target)..<Int(scroll.target) + height))
    }
}
