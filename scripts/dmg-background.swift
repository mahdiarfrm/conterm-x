// Draws the window of the disk image: the wordmark over silver light, and a
// line of dots from the app to the Applications folder.
//
//   swiftc -parse-as-library scripts/dmg-background.swift -o /tmp/dmg-background
//   /tmp/dmg-background <out.tiff>
import AppKit
import SwiftUI

/// Sizes and places as Finder counts them, from the top left. They match the
/// window that scripts/release.sh sets up.
enum Place {
    static let window = CGSize(width: 680, height: 600), icon: CGFloat = 112
    static let app = CGPoint(x: 195, y: 290), applications = CGPoint(x: 485, y: 290), readme = CGPoint(x: 340, y: 455)
}

struct Background: View {
    private let cream = Color(red: 0.95, green: 0.92, blue: 0.86)

    private func art(_ name: String) -> some View {
        Image(nsImage: NSImage(contentsOfFile: "Sources/ContermX/Resources/\(name).png")!)
            .resizable().interpolation(.high)
    }

    private func light(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ level: Double) -> some View {
        Ellipse().fill(Color(white: 1).opacity(level)).frame(width: r * 2, height: r * 1.4)
            .blur(radius: r * 0.45).position(x: x, y: y)
    }

    /// Finder writes names in black or in white, after the system's
    /// appearance, whatever the picture. Both can be read on this grey.
    private func label(_ at: CGPoint, _ width: CGFloat) -> some View {
        Capsule().fill(Color(white: 0.54))
            .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
            .frame(width: width, height: 24)
            .position(x: at.x, y: at.y + Place.icon / 2 + 17)
    }

    /// Dots that gather towards an arrow's head.
    private var arrow: some View {
        let line = (0..<9).map { (x: CGFloat($0) * 11, y: CGFloat(0), t: Double($0) / 8) }
        let head = [(x: CGFloat(77), y: CGFloat(-11), t: 0.9), (x: 77, y: 11, t: 0.9), (x: 66, y: -22, t: 0.75), (x: 66, y: 22, t: 0.75)]
        return ZStack {
            ForEach(Array((line + head).enumerated()), id: \.offset) { _, d in
                Circle()
                    .fill(RadialGradient(colors: [.white, Color(white: 0.78), Color(white: 0.3)], center: UnitPoint(x: 0.33, y: 0.28), startRadius: 0, endRadius: 3.2 + 2.6 * d.t))
                    .opacity(0.2 + 0.8 * d.t).frame(width: 4 + 3.4 * d.t, height: 4 + 3.4 * d.t)
                    .position(x: 340 - 44 + d.x, y: Place.app.y + d.y)
            }
        }
    }

    private var applications: NSImage {
        let icon = NSWorkspace.shared.icon(forFile: "/Applications")
        // It is drawn from the picture made for its size, which starts at 32.
        icon.size = NSSize(width: 256, height: 256)
        return icon
    }

    var body: some View {
        ZStack {
            Color(white: 0.035)
            light(560, 60, 230, 0.32)
            light(180, 610, 230, 0.18)
            light(20, 20, 150, 0.10)
            ZStack {
                art("text-logo").colorMultiply(cream)
                art("text-logo-x")
                art("text-logo-x-lit")
            }
            .aspectRatio(contentMode: .fit).frame(width: 330).position(x: 340, y: 118)
            arrow
            // Finder leaves the link's own icon out; the link still takes the drop.
            Image(nsImage: applications)
                .resizable().interpolation(.high).saturation(0)
                .frame(width: Place.icon, height: Place.icon).position(Place.applications)
            label(Place.app, 118)
            label(Place.applications, 112)
            label(Place.readme, 104)
        }
        .frame(width: Place.window.width, height: Place.window.height)
        .clipped()
    }
}

@main struct Draw {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else { print("usage: dmg-background <out.tiff>"); exit(2) }
        let renderer = ImageRenderer(content: Background())
        renderer.scale = 2
        let rep = NSBitmapImageRep(cgImage: renderer.cgImage!)
        // In points, so that Finder shows it at twice the density.
        rep.size = Place.window
        try rep.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
            .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
