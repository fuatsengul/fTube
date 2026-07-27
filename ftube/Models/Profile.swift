import SwiftUI

/// A viewer profile. Each profile keeps its own history, saved videos and recommendations.
struct Profile: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var kind: Kind
    /// Index into `Profile.palette`.
    var colorIndex: Int
    /// SF Symbol shown in the avatar.
    var symbol: String

    enum Kind: String, Codable {
        case adult
        case child
    }

    init(id: UUID = UUID(), name: String, kind: Kind = .adult, colorIndex: Int = 0, symbol: String = "person.fill") {
        self.id = id
        self.name = name
        self.kind = kind
        self.colorIndex = colorIndex
        self.symbol = symbol
    }

    var isChild: Bool { kind == .child }

    var color: Color { Self.palette[colorIndex % Self.palette.count] }

    /// Avatar tints, deliberately distinct on a dark background.
    static let palette: [Color] = [
        Color(red: 0.90, green: 0.22, blue: 0.20),   // red
        Color(red: 0.20, green: 0.55, blue: 0.95),   // blue
        Color(red: 0.95, green: 0.65, blue: 0.15),   // amber
        Color(red: 0.30, green: 0.75, blue: 0.45),   // green
        Color(red: 0.65, green: 0.35, blue: 0.90),   // purple
        Color(red: 0.95, green: 0.45, blue: 0.65),   // pink
    ]

    /// Symbols offered when creating or editing a profile.
    static let adultSymbols = [
        "person.fill", "person.crop.circle.fill", "face.smiling.fill",
        "star.fill", "bolt.fill", "leaf.fill", "flame.fill", "moon.fill",
    ]

    static let childSymbols = [
        "teddybear.fill", "pawprint.fill", "gamecontroller.fill", "balloon.fill",
        "sun.max.fill", "fish.fill", "bird.fill", "heart.fill",
    ]

    static var allSymbols: [String] { adultSymbols + childSymbols }
}
