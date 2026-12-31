import Foundation

/// A screen that a page is laid out for, in the page's own pixels.
struct PageScreen: Hashable {
    var width: Int, height: Int?

    static let phone = PageScreen(width: 390, height: 844), tablet = PageScreen(width: 820, height: 1180)
    static let laptop = PageScreen(width: 1280, height: 800), desktop = PageScreen(width: 1920, height: 1080)
    /// What is left free around one that has a height, for its edges to be taken.
    static let edge = 26.0

    var turned: PageScreen { height.map { .init(width: $0, height: width) } ?? self }
    var isKnown: Bool { [Self.phone, .tablet, .laptop, .desktop].contains { self == $0 || self == $0.turned } }
    var name: String {
        switch self {
        case .phone, Self.phone.turned: "Phone"
        case .tablet, Self.tablet.turned: "Tablet"
        case .laptop: "Laptop"
        case .desktop: "Desktop"
        default: "Your Own"
        }
    }
    var symbol: String {
        switch self {
        case .laptop: "laptopcomputer"
        case .desktop: "display"
        case .tablet: "ipad"
        case Self.tablet.turned: "ipad.landscape"
        case Self.phone.turned: "iphone.landscape"
        default: width < 600 ? "iphone" : width < 1100 ? "ipad" : "laptopcomputer"
        }
    }
    var size: String { height.map { "\(width) × \($0)" } ?? "\(width) wide" }

    /// How much of its size it has where there is only so much room.
    func zoom(in room: CGSize, _ zoom: Double = 1) -> Double {
        let w = room.width / (Double(width) * zoom), h = height.map { room.height / (Double($0) * zoom) } ?? 1
        return max(zoom * min(1, w, h), 0.05)
    }
}
