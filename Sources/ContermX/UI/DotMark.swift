import SwiftUI

/// A connection in dots: an X that waves run through until it is made. Its
/// waves don't repeat within a minute, so unlike `DotSphere` it can't be
/// played from frames drawn once; it is drawn while it is on screen.
struct DotMark: View {
    var size: CGFloat = 28
    var form = Swarm.Form.connecting
    let label: String

    var body: some View {
        Color.clear.frame(width: size, height: size)
            // Room for dots that are pushed or thrown out of the letter.
            .overlay { DotFieldView(form: form, side: size).padding(-size * 0.35) }
            .accessibilityElement()
            .accessibilityLabel(label)
    }
}

/// The dots, drawn anywhere in the space it is given.
struct DotFieldView: View {
    let form: Swarm.Form
    let side: CGFloat
    /// Once connected, the dots fly to these places and are gone.
    var landing: [CGPoint] = []
    @State private var swarm = Swarm()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        DotPlayer { now in
            let middle = CGPoint(x: now.size.width / 2, y: now.size.height / 2)
            let pointer = now.pointer.map { CGPoint(x: ($0.x - middle.x) / side * 2, y: ($0.y - middle.y) / side * 2) }
            swarm.advance(to: now.time, form: form, side: side, finger: side >= 90 ? pointer : nil, calm: still)
            // Small marks move too little for more frames to show.
            return .init(dots: swarm.dots(around: middle, landing: landing), rate: still ? 20 : side < 56 ? 30 : 60)
        }
        .allowsHitTesting(false)
    }
}
