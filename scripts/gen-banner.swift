// Draws the banner at the top of a README: the wordmark over silver light,
// with a picture of the app beside it.
//
//   swiftc -parse-as-library scripts/gen-banner.swift -o /tmp/gen-banner
//   /tmp/gen-banner mac docs/assets/screens/x-window.png docs/assets/banner.png
//   /tmp/gen-banner phone <iphone-capture.png> <conterm-x-ios>/docs/assets/banner.png
import AppKit
import SwiftUI

struct Banner: View {
    static let size = CGSize(width: 1280, height: 640)
    let phone: Bool
    let picture: NSImage
    private let cream = Color(red: 0.95, green: 0.92, blue: 0.86)

    private func art(_ name: String) -> some View {
        Image(nsImage: NSImage(contentsOfFile: "Sources/ContermX/Resources/\(name).png")!)
            .resizable().interpolation(.high)
    }

    private func light(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ level: Double) -> some View {
        Ellipse().fill(Color(white: 1).opacity(level)).frame(width: r * 2, height: r * 1.4)
            .blur(radius: r * 0.45).position(x: x, y: y)
    }

    private var device: some View {
        let radius: CGFloat = phone ? 50 : 16, bezel: CGFloat = phone ? 9 : 0
        return Image(nsImage: picture).resizable().interpolation(.high).scaledToFit()
            .frame(width: phone ? 318 : 860)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .padding(bezel)
            .background(.black, in: .rect(cornerRadius: radius + bezel, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius + bezel, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                  lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.6), radius: 40, y: 24)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.035)
            light(1010, 130, 330, 0.34)
            light(560, 690, 300, 0.20)
            light(60, 20, 220, 0.10)
            device.offset(x: phone ? 846 : 640, y: phone ? 70 : 96)
            VStack(alignment: .leading, spacing: 34) {
                ZStack {
                    art("text-logo").colorMultiply(cream)
                    art("text-logo-x")
                    art("text-logo-x-lit")
                }
                .aspectRatio(contentMode: .fit)
                .frame(width: phone ? 620 : 480)
                Text(phone ? "for iPhone and iPad" : "a modern way to connect")
                    .font(.system(size: phone ? 23 : 20, design: .monospaced)).tracking(phone ? 5 : 4)
                    .foregroundStyle(cream.opacity(0.7))
                    .padding(.leading, 6)
            }
            .frame(maxHeight: .infinity)
            .padding(.leading, phone ? 96 : 80)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }
}

@main struct Draw {
    @MainActor static func main() throws {
        let a = CommandLine.arguments
        guard a.count == 4, let picture = NSImage(contentsOfFile: a[2]) else {
            print("usage: gen-banner mac|phone <picture> <output.png>"); exit(2)
        }
        let renderer = ImageRenderer(content: Banner(phone: a[1] == "phone", picture: picture))
        renderer.scale = 2
        let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: a[3]))
    }
}
