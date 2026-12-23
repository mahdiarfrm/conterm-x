// Draws docs/assets/banner.png, the splash screen as a picture: the top of the
// README, and what a link to the repository or the site unfurls to.
//
//   swiftc -parse-as-library scripts/gen-banner.swift \
//     Sources/ContermX/UI/ContermGlyph.swift -o /tmp/gen-banner && /tmp/gen-banner
import AppKit
import SwiftUI

struct Banner: View {
    static let size = CGSize(width: 1280, height: 640)
    private let cream = Color(red: 0.95, green: 0.92, blue: 0.86)
    private let violet = Color(red: 0.56, green: 0.20, blue: 1)

    private func art(_ name: String) -> Image {
        Image(nsImage: NSImage(contentsOfFile: "Sources/ContermX/Resources/\(name).png")!)
            .resizable().interpolation(.high)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ContermGlyph().fill(Color(white: 0.88)).frame(width: 64, height: 64)
                .padding(.leading, 4)
            ZStack {
                art("text-logo").renderingMode(.template).foregroundStyle(cream)
                art("text-logo-x")
                // The violet, a third of the way up the letter.
                art("text-logo-x-lit")
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: 0.24), .init(color: .clear, location: 0.46)],
                                       startPoint: UnitPoint(x: 0.68, y: 1.16), endPoint: UnitPoint(x: 1.01, y: -0.16))
                    }
                    .shadow(color: violet.opacity(0.75), radius: 14)
                    .shadow(color: violet.opacity(0.45), radius: 44)
            }
            .aspectRatio(contentMode: .fit)
            .frame(width: 640)
            .padding(.top, 30)
            Text("a modern way to connect")
                .font(.system(size: 23, design: .monospaced)).tracking(6)
                .foregroundStyle(cream.opacity(0.55))
                .padding(.top, 36).padding(.leading, 6)
        }
        .padding(.leading, 96).padding(.bottom, 84)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .bottomLeading)
        .background(Color(red: 0.066, green: 0.07, blue: 0.08))
    }
}

@main struct Draw {
    @MainActor static func main() throws {
        let renderer = ImageRenderer(content: Banner())
        renderer.scale = 2
        let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: "docs/assets/banner.png"))
    }
}
