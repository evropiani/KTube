import SwiftUI
import UIKit

extension Color {
    /** An opaque colour from packed 0xRRGGBB (or 0xAARRGGBB, alpha ignored). */
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xff) / 255,
            green: Double((argb >> 8) & 0xff) / 255,
            blue: Double(argb & 0xff) / 255,
            opacity: 1
        )
    }

    /** "#RRGGBB", or nil. */
    init?(hex: String) {
        guard let argb = KColors.parseHex(hex) else { return nil }
        self.init(argb: argb)
    }
}

/**
 * KTube's palette is Kinema's (and Kultr's): cream pages and warm black text in light
 * mode, warm charcoal in dark (pure black with Night mode), and one orange
 * for whatever you can tap. Colour is flat everywhere; the posters and
 * backdrops are the only colourful things on screen.
 */
struct KColors: Equatable {
    var dark: Bool
    /** Night mode: dark, on pure black, with less light behind the content. */
    var night = false
    var accent: Color
    var accentArgb: UInt32
    var onAccent: Color
    var background: Color
    var elevated: Color
    var ink: Color
    var ink2: Color
    var ink3: Color
    var ink4: Color
    var glass: Color
    var glassStrong: Color
    var edge: Color
    var line: Color
    var danger = Color(argb: 0xFF5F57)
    var warning = Color(argb: 0xFFBD2E)
    var success = Color(argb: 0x45D67A)

    /** Kultr's orange. */
    static let orange: UInt32 = 0xFF7A3D

    static func parseHex(_ hex: String) -> UInt32? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return v
    }

    /** Relative luminance (0 black … 1 white) of 0xRRGGBB. */
    static func luminance(_ argb: UInt32) -> Double {
        func channel(_ v: UInt32) -> Double {
            let c = Double(v & 0xff) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(argb >> 16) + 0.7152 * channel(argb >> 8) + 0.0722 * channel(argb)
    }

    var accentSoft: Color { accent.opacity(0.18) }
    /** The fill of a tinted button, like Apple Music's Play and Shuffle. */
    var sand: Color { dark ? ink.opacity(0.1) : Color(argb: 0xEADFCC) }

    static func make(dark: Bool, accent picked: UInt32 = orange, night: Bool) -> KColors {
        // The orange is darkened in light mode until it reads as text on cream.
        let argb = dark ? picked : readableOnLight(picked)
        let accent = Color(argb: argb)
        let inkBase = Color(argb: dark ? 0xF3EDE2 : 0x1F1A14)
        // Whichever of white and ink reads better on the accent.
        let onAccent: Color = KColors.luminance(argb) > 0.2 ? Color(argb: 0x1F1A14) : .white
        if dark {
            // Night mode is for OLED screens: black pixels are switched off, so
            // the background is true black and raised surfaces only just lift.
            return KColors(
                dark: true,
                night: night,
                accent: accent,
                accentArgb: argb,
                onAccent: onAccent,
                background: Color(argb: night ? 0x000000 : 0x1C1A17),
                elevated: Color(argb: night ? 0x0E0D0B : 0x26231F),
                ink: inkBase,
                ink2: inkBase.opacity(0.7),
                ink3: inkBase.opacity(0.5),
                ink4: inkBase.opacity(0.26),
                glass: inkBase.opacity(0.07),
                glassStrong: inkBase.opacity(0.12),
                edge: inkBase.opacity(0.22),
                line: inkBase.opacity(0.1)
            )
        }
        let paper = Color(argb: 0xFFFCF6)
        return KColors(
            dark: false,
            accent: accent,
            accentArgb: argb,
            onAccent: onAccent,
            background: Color(argb: 0xF6F0E5),
            elevated: paper,
            ink: inkBase,
            ink2: Color(argb: 0x5A5046),
            ink3: Color(argb: 0x6E6255),
            ink4: Color(argb: 0xA89C8D),
            glass: paper.opacity(0.8),
            glassStrong: paper,
            edge: inkBase.opacity(0.16),
            line: inkBase.opacity(0.12)
        )
    }

    /**
     * The colour darkened until its luminance is at most 0.15, so it reads as
     * text on cream (4.5:1). Hue stays, and pale colours gain a little
     * saturation so they turn deeper rather than grey.
     */
    static func readableOnLight(_ argb: UInt32) -> UInt32 {
        let target = 0.15
        guard KColors.luminance(argb) > target else { return argb }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(
            red: CGFloat((argb >> 16) & 0xff) / 255,
            green: CGFloat((argb >> 8) & 0xff) / 255,
            blue: CGFloat(argb & 0xff) / 255,
            alpha: 1
        ).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        if s > 0.05 { s = min(1, max(s, 0.45) * 1.1) }
        var color = argb
        while v > 0.3 {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            UIColor(hue: h, saturation: s, brightness: v, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
            color = (UInt32(r * 255) << 16) | (UInt32(g * 255) << 8) | UInt32(b * 255)
            if KColors.luminance(color) <= target { break }
            v -= 0.02
        }
        return color
    }
}

struct KRadii: Equatable {
    var xs: CGFloat
    var sm: CGFloat
    var md: CGFloat
    var lg: CGFloat
    var xl: CGFloat

    static let soft = KRadii(xs: 8, sm: 12, md: 16, lg: 24, xl: 32)
}

struct KTheme: Equatable {
    var colors: KColors
    var radii: KRadii
    var settings: Settings

    static let fallback = KTheme(
        colors: .make(dark: true, night: false),
        radii: .soft,
        settings: Settings()
    )
}

private struct KThemeKey: EnvironmentKey {
    static let defaultValue = KTheme.fallback
}

extension EnvironmentValues {
    var theme: KTheme {
        get { self[KThemeKey.self] }
        set { self[KThemeKey.self] = newValue }
    }
}

/**
 * The type scale, as in Kultr: on iOS's own text styles, so every size
 * follows Larger Text in the iPhone's settings.
 */
enum KFont {
    static let display = Font.largeTitle.bold()
    static let headlineLarge = Font.largeTitle.bold()
    static let headlineMedium = Font.title.bold()
    static let headlineSmall = Font.title2.bold()
    static let titleLarge = Font.title2.bold()
    static let titleMedium = Font.headline
    static let titleSmall = Font.subheadline.weight(.semibold)
    static let bodyLarge = Font.body
    static let bodyMedium = Font.subheadline
    static let bodySmall = Font.footnote
    static let labelLarge = Font.subheadline.weight(.semibold)
    static let labelMedium = Font.footnote.weight(.medium)
    static let labelSmall = Font.caption.weight(.medium)
    /** A small label above a heading ("MOVIE", "SERIES"). */
    static let eyebrow = Font.caption.weight(.semibold)
}

extension KTheme {
    /** Reduce motion, from KTube's setting or the system's. */
    var reduceMotion: Bool { settings.reduceMotion || UIAccessibility.isReduceMotionEnabled }

    /** The spring used for moving highlights and rows, or none with Reduce motion. */
    var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82) }

    /** A quick ease for things appearing and going. */
    var ease: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.22) }
}
