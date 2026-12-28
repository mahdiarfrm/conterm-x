import SwiftUI

/// An agent at work, and nothing else: see `DotFigure` for the rest.
struct DotSphere: View {
    var size: CGFloat = 18
    var body: some View { DotMotion(.sphere, size: size) }
}
