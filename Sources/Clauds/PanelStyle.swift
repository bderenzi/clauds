import SwiftUI

/// A color as numbers, so that `PanelCheck` can compute the contrast of texts.
struct RGB: Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        (self.r, self.g, self.b, self.a) = (r, g, b, a)
    }

    static let white = RGB(1, 1, 1)
    static let black = RGB(0, 0, 0)

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    func opacity(_ value: Double) -> RGB { RGB(r, g, b, a * value) }

    /// `share` of the other color.
    func mixed(_ other: RGB, _ share: Double) -> RGB {
        RGB(r + (other.r - r) * share, g + (other.g - g) * share, b + (other.b - b) * share, a)
    }

    /// The color that shows when this one is drawn on an opaque color.
    func over(_ below: RGB) -> RGB {
        RGB(below.r + (r - below.r) * a, below.g + (g - below.g) * a, below.b + (b - below.b) * a)
    }

    /// WCAG contrast ratio of two opaque colors.
    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        func luminance(_ c: RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// The colors of the panel in light and dark.
struct PanelTheme: Equatable {
    var dark: Bool
    /// Increase Contrast: solid lines.
    var solidLines = false
    /// Reduce Transparency: no tint glow.
    var noTint = false

    /// The colors of the accounts.
    static let tints: [RGB] = [
        RGB(0.20, 0.78, 0.55),   // green
        RGB(0.33, 0.56, 1.00),   // blue
        RGB(1.00, 0.62, 0.26),   // orange
        RGB(0.98, 0.36, 0.55),   // pink
        RGB(0.65, 0.45, 1.00),   // purple
        RGB(0.14, 0.72, 0.82),   // teal
        RGB(0.56, 0.74, 0.24),   // olive
        RGB(0.86, 0.38, 0.85),   // magenta
    ]

    static func tint(_ index: Int) -> RGB { tints[((index % tints.count) + tints.count) % tints.count] }

    static let glowRadius = 330.0
    /// A card of the list is at least this far from the middle of the glow: a current account card is above it.
    static let nearestCard = 150.0

    var background: RGB { dark ? RGB(0.075, 0.078, 0.095) : RGB(0.965, 0.965, 0.98) }
    var card: RGB { RGB.white.opacity(dark ? 0.055 : 0.85) }
    var line: RGB {
        if solidLines { return dark ? RGB(0.62, 0.62, 0.66) : RGB(0.42, 0.42, 0.46) }
        return dark ? RGB.white.opacity(0.09) : RGB.black.opacity(0.07)
    }
    var edge: RGB {
        if solidLines { return line }
        return dark ? RGB.white.opacity(0.14) : RGB.black.opacity(0.08)
    }
    var text: RGB { dark ? .white : RGB(0.08, 0.08, 0.11) }
    var dim: RGB { dark ? RGB.white.opacity(0.70) : RGB.black.opacity(0.66) }
    var track: RGB { dark ? RGB.white.opacity(0.10) : RGB.black.opacity(0.08) }
    /// The selected segment of the picker.
    var pill: RGB { dark ? RGB.white.opacity(0.17) : .white }
    /// The capsule of the next account.
    var well: RGB { dark ? RGB.black.opacity(0.28) : RGB.black.opacity(0.04) }

    /// The tint of the glow and of the current account card. Darker in dark, so that texts on it stay clear.
    func wash(_ tint: RGB) -> RGB { dark ? tint.mixed(.black, 0.45) : tint }
    var glowOpacity: Double { noTint ? 0 : dark ? 0.30 : 0.20 }
    var cardTintOpacity: Double { noTint ? 0 : dark ? 0.22 : 0.16 }

    /// The color of a ring or a bar.
    func bar(_ level: PanelFacts.Level, tint: RGB) -> RGB {
        switch level {
        case .normal: return tint
        case .high: return RGB(1.00, 0.66, 0.15)
        case .full: return RGB(1.00, 0.30, 0.30)
        }
    }

    /// The color of a percent or a state.
    func levelText(_ level: PanelFacts.Level) -> RGB {
        switch level {
        case .normal: return text
        case .high: return dark ? RGB(1.00, 0.74, 0.32) : RGB(0.55, 0.31, 0.00)
        case .full: return dark ? RGB(1.00, 0.56, 0.54) : RGB(0.72, 0.09, 0.09)
        }
    }

    /// Behind the white text of the Switch button.
    func button(_ tint: RGB) -> RGB { tint.mixed(.black, 0.36) }
}

private struct PanelThemeKey: EnvironmentKey {
    static let defaultValue = PanelTheme(dark: false)
}

/// False in the pictures: Liquid Glass does not draw in an offscreen view.
private struct PanelGlassKey: EnvironmentKey {
    static let defaultValue = true
}

/// True in the picture of Increase Contrast: an offscreen view does not get that setting from its appearance.
private struct PanelSolidLinesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var panelTheme: PanelTheme {
        get { self[PanelThemeKey.self] }
        set { self[PanelThemeKey.self] = newValue }
    }

    var panelSolidLines: Bool {
        get { self[PanelSolidLinesKey.self] }
        set { self[PanelSolidLinesKey.self] = newValue }
    }

    var panelGlass: Bool {
        get { self[PanelGlassKey.self] }
        set { self[PanelGlassKey.self] = newValue }
    }
}
