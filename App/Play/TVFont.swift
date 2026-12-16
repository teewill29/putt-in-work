import SwiftUI

/// The TV's typeface (owner, build 45: the rounded heavy system font looked "like a fridge magnet
/// set"; he wants something distinguished, like a golf broadcast). Avenir Next Condensed ships with
/// macOS 13: a clean condensed sans in the spirit of broadcast graphics, our own choice (no tour
/// branding). Falls back to the system font if a face is missing.
enum TVFont {
    /// The layouts were sized for the system font; this face is smaller for its point size, so it
    /// runs 12 % up to stay readable from 8 ft (CLAUDE.md rule 9).
    static let scale: CGFloat = 1.12

    static func make(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        Font.custom(name(weight), size: size * scale)
    }

    static func name(_ weight: Font.Weight) -> String {
        switch weight {
        case .black, .heavy, .bold: return "AvenirNextCondensed-DemiBold"
        case .semibold: return "AvenirNextCondensed-Medium"
        case .light, .thin, .ultraLight: return "AvenirNextCondensed-UltraLight"
        default: return "AvenirNextCondensed-Regular"
        }
    }
}
