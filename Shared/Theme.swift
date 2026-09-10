import HatbandCore
import SwiftUI
import UIKit

/// The nnix tokens on iOS. Light first, dark second. Greyscale: nothing in the
/// chrome carries a hue, so interaction is signalled by placement, weight and
/// symbols rather than by colour. `warning` and `danger` are the exception, and
/// they are not chrome — they are the two things a person has to notice, and
/// neither is ever the only signal: the words say it too.
nonisolated enum Theme {
    /// The packed tokens, declared once. `ThemeTests` reads these rather than
    /// keeping a second copy — it kept one, and the accent stayed dark blue in
    /// the test for two versions after the chrome went grey, so every contrast
    /// assertion about it was checking a colour the app had stopped shipping.
    enum Token {
        typealias Pair = (light: UInt32, dark: UInt32)
        static let ground: Pair = (0xF2F2F2, 0x0D0D0D)
        static let secondary: Pair = (0xD9D9D9, 0x262626)
        static let ink: Pair = (0x111111, 0xE6E6E6)
        static let accent: Pair = (0x4A4A4A, 0xBDBDBD)
        /// "Subtle mono".
        static let tertiary: Pair = (0x6E6E6E, 0x9A9A9A)
        /// System `.orange` is 1.96:1 on the light ground and `.red` is 3.17:1,
        /// so the words in them could not be read — and the worst instance was
        /// the caption warning about a homograph domain on a stranger's card.
        /// Darkened for light, near the system colours in dark.
        static let warning: Pair = (0x8A5200, 0xFFB340)
        static let danger: Pair = (0xB3261E, 0xFF5449)
    }

    private static func color(_ token: Token.Pair) -> Color {
        Color(light: token.light, dark: token.dark)
    }

    static let ground = color(Token.ground)
    static let secondary = color(Token.secondary)
    static let ink = color(Token.ink)
    static let accent = color(Token.accent)
    static let tertiary = color(Token.tertiary)
    /// Something needs attention but nothing is wrong yet.
    static let warning = color(Token.warning)
    /// Something is wrong, or is about to be destroyed.
    static let danger = color(Token.danger)

    /// `Palette.color(at:)` in light and dark.
    static func personaColor(_ index: UInt8) -> Color {
        let entry = Palette.color(at: index)
        return Color(light: rgb(entry.light), dark: rgb(entry.dark))
    }

    static let mono = Font.system(.subheadline, design: .monospaced)
    static let radius: CGFloat = 15
    /// SF Symbol; one edit if absent.
    static let hat = "hat.widebrim"
    static let flower = "camera.macro"

    /// `#rrggbb` to a packed value; 0 for anything else.
    private static func rgb(_ hex: String) -> UInt32 {
        Color.packed(hex: hex) ?? 0
    }
}

nonisolated extension Color {
    /// A dynamic colour from two packed `0xRRGGBB` values.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(packed: dark) : UIColor(packed: light)
        })
    }

    /// `#rrggbb`, either case. Nil for anything else.
    init?(hex: String) {
        guard let packed = Color.packed(hex: hex) else { return nil }
        self.init(light: packed, dark: packed)
    }

    static func packed(hex: String) -> UInt32? {
        guard hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let digits = hex.dropFirst()
        guard digits.allSatisfy({ $0.isHexDigit }) else { return nil }
        return UInt32(digits, radix: 16)
    }
}

nonisolated extension UIColor {
    convenience init(packed: UInt32) {
        let red = CGFloat((packed >> 16) & 0xFF) / 255
        let green = CGFloat((packed >> 8) & 0xFF) / 255
        let blue = CGFloat(packed & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}
