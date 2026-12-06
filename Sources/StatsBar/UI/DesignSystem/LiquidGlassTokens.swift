import SwiftUI

/// Continuous squircle radius scale shared across all StatsBar surfaces.
enum GlassRadius {
    static let popover: CGFloat = 18
    static let card: CGFloat = 16
    static let section: CGFloat = 14
    static let toolbar: CGFloat = 14
    static let control: CGFloat = 10
    static let pill: CGFloat = 8
    static let row: CGFloat = 6
    static let small: CGFloat = 4
}

/// Shared layout and spacing metrics for settings pages and cards.
enum GlassSpacing {
    static let pageHorizontal: CGFloat = 24
    static let pageTop: CGFloat = 16
    static let pageBottom: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let cardPadding: CGFloat = 14
    static let sectionPadding: CGFloat = 14
    static let rowSpacing: CGFloat = 10
    static let readableContentMaxWidth: CGFloat = 780
}

/// Adaptive optical color tokens for Light and Dark Mode.
/// Never hardcodes opaque white fills that disappear in Light Mode.
enum GlassPalette {
    static func cardFill(
        for colorScheme: ColorScheme,
        reduceTransparency: Bool = false
    ) -> Color {
        if reduceTransparency {
            return colorScheme == .dark
                ? Color(white: 0.16)
                : Color(white: 0.97)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.065)
            : Color.white.opacity(0.76)
    }

    static func cardHoverFill(
        for colorScheme: ColorScheme,
        reduceTransparency: Bool = false
    ) -> Color {
        if reduceTransparency {
            return colorScheme == .dark
                ? Color(white: 0.20)
                : Color(white: 0.99)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.095)
            : Color.white.opacity(0.88)
    }

    /// Diagonal top-left to bottom-right specular bevel highlight simulating
    /// light refracting along a machined glass edge.
    static func specularRimGradient(
        for colorScheme: ColorScheme,
        isHovered: Bool = false
    ) -> LinearGradient {
        let colors: [Color]
        if colorScheme == .dark {
            colors = [
                Color.white.opacity(isHovered ? 0.34 : 0.23),
                Color.white.opacity(isHovered ? 0.12 : 0.08),
                Color.white.opacity(0.04)
            ]
        } else {
            colors = [
                Color.white.opacity(isHovered ? 1.0 : 0.94),
                Color.white.opacity(0.42),
                Color.black.opacity(isHovered ? 0.09 : 0.06)
            ]
        }
        return LinearGradient(
            colors: colors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Subtle outer contour ensuring cards stay crisp on light window canvases.
    static func outerHairline(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.black.opacity(0.32)
            : Color.black.opacity(0.075)
    }

    static func cardShadow(
        for colorScheme: ColorScheme,
        isHovered: Bool = false
    ) -> Color {
        if colorScheme == .dark {
            return Color.black.opacity(isHovered ? 0.34 : 0.22)
        }
        return Color.black.opacity(isHovered ? 0.11 : 0.055)
    }

    /// Restraint ambient specular wash along the upper glass edge.
    static func accentWashGradient(
        accent: Color,
        colorScheme: ColorScheme,
        intensity: Double = 1.0
    ) -> LinearGradient {
        let baseOpacity = (colorScheme == .dark ? 0.11 : 0.075) * intensity
        return LinearGradient(
            colors: [
                accent.opacity(baseOpacity),
                accent.opacity(baseOpacity * 0.25),
                accent.opacity(0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Recessed inner container (memory breakdown tiles, keycap wells, control tracks).
    static func recessedWellFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.04)
    }

    static func recessedWellStroke(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.07)
    }

    /// Alternating table row tint inside process lists.
    static func zebraRowFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.04)
            : Color.black.opacity(0.032)
    }

    /// Progress / ring / quota track fill.
    static func trackFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.12)
            : Color.black.opacity(0.09)
    }

    /// Hairline separator inside cards and sections.
    static func hairlineDivider(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.075)
    }

    /// Calibrated foreground accents that maintain crisp contrast in both Light and Dark Mode.
    static func cpuAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)
            : Color(red: 0 / 255, green: 113 / 255, blue: 227 / 255)
    }

    static func gpuAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 191 / 255, green: 90 / 255, blue: 242 / 255)
            : Color(red: 159 / 255, green: 62 / 255, blue: 213 / 255)
    }

    static func memoryAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
            : Color(red: 31 / 255, green: 169 / 255, blue: 68 / 255)
    }

    static func diskAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
            : Color(red: 217 / 255, green: 119 / 255, blue: 6 / 255)
    }

    static func networkAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 100 / 255, green: 210 / 255, blue: 255 / 255)
            : Color(red: 2 / 255, green: 132 / 255, blue: 199 / 255)
    }

    static func tokensAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 255 / 255, green: 214 / 255, blue: 10 / 255)
            : Color(red: 180 / 255, green: 126 / 255, blue: 0 / 255)
    }

    static func gptAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 16 / 255, green: 163 / 255, blue: 127 / 255)
            : Color(red: 13 / 255, green: 138 / 255, blue: 107 / 255)
    }

    static func antigravityAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 66 / 255, green: 133 / 255, blue: 244 / 255)
            : Color(red: 26 / 255, green: 115 / 255, blue: 232 / 255)
    }

    /// Monotonically ordered activity heatmap colors for Dark and Light Mode.
    static func heatmapColor(level: Int, colorScheme: ColorScheme) -> Color {
        let clamped = min(max(level, 0), 4)
        if clamped == 0 {
            return colorScheme == .dark
                ? Color.white.opacity(0.07)
                : Color.black.opacity(0.06)
        }
        let shades: [UInt32] = colorScheme == .dark
            ? [0x1C4263, 0x256496, 0x3288C8, 0x5BB0F8]
            : [0xB6D8F6, 0x76B4EC, 0x2F84D8, 0x0A5AB2]
        let hex = shades[clamped - 1]
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
