import Foundation
import HatbandCore
import SwiftUI
import Testing
@testable import Hatband

struct ThemeTests {
    /// Read from `Theme.Token`, never copied. The copy that used to live here
    /// still named the accent 0x00008B, the dark blue from before the chrome
    /// went grey, so every assertion about it passed against a colour the app
    /// no longer shipped.
    private static let groundLight = Theme.Token.ground.light
    private static let groundDark = Theme.Token.ground.dark
    private static let textTokens: [(name: String, light: UInt32, dark: UInt32)] = [
        ("ink", Theme.Token.ink.light, Theme.Token.ink.dark),
        ("accent", Theme.Token.accent.light, Theme.Token.accent.dark),
        ("tertiary", Theme.Token.tertiary.light, Theme.Token.tertiary.dark),
        ("warning", Theme.Token.warning.light, Theme.Token.warning.dark),
        ("danger", Theme.Token.danger.light, Theme.Token.danger.dark),
    ]

    /// Every persona colour clears WCAG 3:1 (glyphs, circles, bands) on
    /// both grounds; every text token clears 4.5:1.
    @Test func paletteAndTextTokensContrastWithBothGrounds() throws {
        for entry in Palette.colors {
            let light = try #require(Color.packed(hex: entry.light), "\(entry.name) light hex")
            let dark = try #require(Color.packed(hex: entry.dark), "\(entry.name) dark hex")
            #expect(ThemeTests.contrast(light, ThemeTests.groundLight) >= 3, "\(entry.name) on the light ground")
            #expect(ThemeTests.contrast(dark, ThemeTests.groundDark) >= 3, "\(entry.name) on the dark ground")
        }
        for token in ThemeTests.textTokens {
            #expect(ThemeTests.contrast(token.light, ThemeTests.groundLight) >= 4.5, "\(token.name) light")
            #expect(ThemeTests.contrast(token.dark, ThemeTests.groundDark) >= 4.5, "\(token.name) dark")
        }
    }

    private static let secondaryLight = Theme.Token.secondary.light
    private static let secondaryDark = Theme.Token.secondary.dark

    /// `Theme.secondary` is the one text surface besides the grounds (the
    /// undo banner). Ink and the accent clear 4.5:1 on it in both
    /// appearances. The tertiary token reaches only 3.6:1 on the light
    /// one, the floor for glyphs but not for text, so mono metadata never
    /// sits on that surface; on the dark one it clears 4.5:1.
    @Test func inkAndAccentContrastWithSecondary() {
        for token in ThemeTests.textTokens {
            let floor: Double = token.name == "tertiary" ? 3 : 4.5
            #expect(ThemeTests.contrast(token.light, ThemeTests.secondaryLight) >= floor, "\(token.name) light")
            #expect(ThemeTests.contrast(token.dark, ThemeTests.secondaryDark) >= floor, "\(token.name) dark")
        }
        #expect(ThemeTests.contrast(0x9A9A9A, ThemeTests.secondaryDark) >= 4.5)
        // The surface itself stands off the ground it sits on.
        #expect(ThemeTests.contrast(ThemeTests.secondaryLight, ThemeTests.groundLight) > 1.2)
        #expect(ThemeTests.contrast(ThemeTests.secondaryDark, ThemeTests.groundDark) > 1.2)
    }

    /// Increase Contrast: every text token clears 7:1 on its ground in both
    /// appearances, and 4.5:1 on the secondary surface it may sit on.
    @Test func increasedContrastClearsSevenToOne() {
        let increased: [(name: String, pair: Theme.Token.Pair)] = [
            ("ink", Theme.Token.Increased.ink), ("accent", Theme.Token.Increased.accent),
            ("tertiary", Theme.Token.Increased.tertiary), ("warning", Theme.Token.Increased.warning),
            ("danger", Theme.Token.Increased.danger),
        ]
        let surface = Theme.Token.Increased.secondary
        for token in increased {
            #expect(ThemeTests.contrast(token.pair.light, ThemeTests.groundLight) >= 7, "\(token.name) light")
            #expect(ThemeTests.contrast(token.pair.dark, ThemeTests.groundDark) >= 7, "\(token.name) dark")
            #expect(ThemeTests.contrast(token.pair.light, surface.light) >= 4.5, "\(token.name) on secondary, light")
            #expect(ThemeTests.contrast(token.pair.dark, surface.dark) >= 4.5, "\(token.name) on secondary, dark")
        }
        // The surface stands further off the ground than it does normally.
        #expect(ThemeTests.contrast(surface.light, ThemeTests.groundLight)
                > ThemeTests.contrast(ThemeTests.secondaryLight, ThemeTests.groundLight))
        #expect(ThemeTests.contrast(surface.dark, ThemeTests.groundDark)
                > ThemeTests.contrast(ThemeTests.secondaryDark, ThemeTests.groundDark))
    }

    /// The four appearances pick the right value; a token with no increased
    /// pair, the ground, keeps its own.
    @Test func eachAppearancePicksItsValue() {
        let tertiary = Theme.Token.tertiary
        let increased = Theme.Token.Increased.tertiary
        #expect(Theme.packed(tertiary, increased: increased, dark: false, increasedContrast: false) == tertiary.light)
        #expect(Theme.packed(tertiary, increased: increased, dark: true, increasedContrast: false) == tertiary.dark)
        #expect(Theme.packed(tertiary, increased: increased, dark: false, increasedContrast: true) == increased.light)
        #expect(Theme.packed(tertiary, increased: increased, dark: true, increasedContrast: true) == increased.dark)
        let ground = Theme.Token.ground
        #expect(Theme.packed(ground, increased: nil, dark: true, increasedContrast: true) == ground.dark)
    }

    /// WCAG 2 relative luminance and contrast ratio over packed sRGB.
    private static func luminance(_ packed: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((packed >> 16) & 0xFF) + 0.7152 * channel((packed >> 8) & 0xFF)
            + 0.0722 * channel(packed & 0xFF)
    }

    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    @Test func hexParsesEitherCase() {
        #expect(Color(hex: "#4A4A4A") != nil)
        #expect(Color(hex: "#4a4a4a") != nil)
        #expect(Color.packed(hex: "#4A4A4A") == 0x4A4A4A)
        #expect(Color.packed(hex: "#4a4a4a") == 0x4A4A4A)
    }

    @Test func hexRejectsMalformed() {
        #expect(Color(hex: "00008b") == nil)
        #expect(Color(hex: "#00008") == nil)
        #expect(Color(hex: "#00008G") == nil)
        #expect(Color(hex: "#+00008") == nil)
        #expect(Color(hex: "") == nil)
    }

    @Test func personaColorsResolve() {
        for index in UInt8(0)...UInt8(12) {
            _ = Theme.personaColor(index)
        }
    }

    /// The warning pair exists because the system ones could not be read: on the
    /// light ground `.orange` is 1.96:1 and `.red` is 3.17:1, and the worst
    /// instance was the caption naming a homograph domain on a stranger's card.
    @Test func warningAndDangerAreLegibleWhereTheyAreDrawn() {
        for token in ThemeTests.textTokens where token.name == "warning" || token.name == "danger" {
            #expect(ThemeTests.contrast(token.light, ThemeTests.groundLight) >= 4.5, "\(token.name) light")
            #expect(ThemeTests.contrast(token.dark, ThemeTests.groundDark) >= 4.5, "\(token.name) dark")
        }
        // What they replaced, kept so the reason stays visible.
        #expect(ThemeTests.contrast(0xFF9500, ThemeTests.groundLight) < 3, "system orange was never legible")
        #expect(ThemeTests.contrast(0xFF3B30, ThemeTests.groundLight) < 4.5, "system red was never legible")
    }

    /// Greyscale means lightness is all that separates the accent from ink, and
    /// it separates them badly: 2.13:1 in light, 1.51:1 in dark, against the
    /// 3:1 that WCAG 1.4.1 would want if colour were the only cue. It is not the
    /// only cue — placement, weight, symbols and underlines carry it — and this
    /// records the number so that if anyone lifts the accent past 3:1 they see
    /// this test and know what it was standing in for.
    @Test func accentIsSeparatedFromInkByLightnessAlone() {
        let light = ThemeTests.contrast(Theme.Token.accent.light, Theme.Token.ink.light)
        let dark = ThemeTests.contrast(Theme.Token.accent.dark, Theme.Token.ink.dark)
        #expect(light > 2 && light < 3, "accent vs ink, light: \(light)")
        #expect(dark > 1.4 && dark < 3, "accent vs ink, dark: \(dark)")
    }

}
