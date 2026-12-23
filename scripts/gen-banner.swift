// Draws the banner at the top of a README: the wordmark over silver light,
// centred for the Mac, beside a capture of the app for the phone.
//
//   swiftc -parse-as-library scripts/gen-banner.swift -o /tmp/gen-banner
//   /tmp/gen-banner mac docs/assets/banner.png
//   /tmp/gen-banner phone <iphone-capture.png> <conterm-x-ios>/docs/assets/banner.png
import AppKit
import SwiftUI

struct Banner: View {
    static let size = CGSize(width: 1280, height: 640)
    /// The phone's capture; without one the wordmark stands alone in the centre.
    let picture: NSImage?
    private var phone: Bool { picture != nil }
    private let cream = Color(red: 0.95, green: 0.92, blue: 0.86)

    private func art(_ name: String) -> some View {
        Image(nsImage: NSImage(contentsOfFile: "Sources/ContermX/Resources/\(name).png")!)
            .resizable().interpolation(.high)
    }

    private func light(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ level: Double) -> some View {
        Ellipse().fill(Color(white: 1).opacity(level)).frame(width: r * 2, height: r * 1.4)
            .blur(radius: r * 0.45).position(x: x, y: y)
    }

    private func device(_ picture: NSImage) -> some View {
        let radius: CGFloat = 50, bezel: CGFloat = 9
        return Image(nsImage: picture).resizable().interpolation(.high).scaledToFit()
            .frame(width: 318)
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
            if let picture { device(picture).offset(x: 846, y: 70) }
            VStack(alignment: phone ? .leading : .center, spacing: phone ? 34 : 40) {
                ZStack {
                    art("text-logo").colorMultiply(cream)
                    art("text-logo-x")
                    art("text-logo-x-lit")
                }
                .aspectRatio(contentMode: .fit)
                .frame(width: phone ? 620 : 700)
                Text(phone ? "for iPhone and iPad" : "a modern way to connect")
                    .font(.system(size: phone ? 23 : 24, design: .monospaced)).tracking(5)
                    .foregroundStyle(cream.opacity(0.7))
                    .padding(.leading, phone ? 6 : 5) // centred, this evens out the tracking after the last letter
            }
            .padding(.leading, phone ? 96 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: phone ? .leading : .center)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }
}

@main struct Draw {
    @MainActor static func main() throws {
        let a = CommandLine.arguments
        let picture = a.count == 4 && a[1] == "phone" ? NSImage(contentsOfFile: a[2]) : nil
        guard picture != nil || (a.count == 3 && a[1] == "mac") else {
            print("usage: gen-banner mac <output.png> | phone <picture> <output.png>"); exit(2)
        }
        let renderer = ImageRenderer(content: Banner(picture: picture))
        renderer.scale = 2
        let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: a.last!))
    }
}
