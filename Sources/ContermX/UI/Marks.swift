import SwiftUI

/// The Ansible brand mark for an agent's tool calls: the bundled
/// `ansible-mark` template, tinted, or an SF Symbol when it is missing.
struct AnsibleMark: View {
    var color: Color = Theme.textPrimary
    var size: CGFloat = 12
    var body: some View {
        if let img = MarkImage.load("ansible-mark", template: true) {
            Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).foregroundStyle(color)
        } else {
            Image(systemName: "play.fill").font(.system(size: size * 0.85, weight: .semibold)).foregroundStyle(color)
        }
    }
}
