import SwiftUI

/// Visual variant for L1 floating Liquid Glass surfaces.
enum LiquidGlassStyle {
    case regular
    case clear
}

/// L1 Floating Liquid Glass Chrome.
/// Uses native macOS 26+ `.glassEffect(_:in:)` and degrades gracefully to a
/// specular-rimmed frosted material on macOS 14–15 (or opaque when Reduce
/// Transparency is enabled).
struct LiquidGlassChromeModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let shape: S
    let style: LiquidGlassStyle
    let tint: Color?
    let interactive: Bool
    let shadowRadius: CGFloat

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    colorScheme == .dark
                        ? Color(red: 28 / 255, green: 29 / 255, blue: 33 / 255)
                        : Color(red: 247 / 255, green: 247 / 255, blue: 249 / 255),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        GlassPalette.hairlineDivider(for: colorScheme),
                        lineWidth: 1
                    )
                }
                .shadow(
                    color: GlassPalette.cardShadow(for: colorScheme),
                    radius: shadowRadius,
                    y: shadowRadius * 0.35
                )
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(resolvedNativeGlass, in: shape)
        } else {
            content
                .background {
                    shape
                        .fill(style == .clear ? .ultraThinMaterial : .regularMaterial)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.10))
                            }
                        }
                        .clipShape(shape)
                }
                .overlay {
                    shape.strokeBorder(
                        GlassPalette.specularRimGradient(for: colorScheme),
                        lineWidth: 0.9
                    )
                }
                .overlay {
                    shape.stroke(
                        GlassPalette.outerHairline(for: colorScheme),
                        lineWidth: 0.5
                    )
                }
                .shadow(
                    color: GlassPalette.cardShadow(for: colorScheme),
                    radius: shadowRadius,
                    y: shadowRadius * 0.35
                )
        }
    }

    @available(macOS 26.0, *)
    private var resolvedNativeGlass: Glass {
        var glass: Glass = style == .clear ? .clear : .regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

/// Groups adjacent L1 Liquid Glass views into a native `GlassEffectContainer`
/// on macOS 26+, allowing optical morphing and batched rendering.
struct LiquidGlassContainer<Content: View>: View {
    let spacing: CGFloat?
    private let content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

/// L2 Crystalline Content Surface.
/// Designed for content cards inside windows and popovers so they stay legible
/// and avoid muddy "glass-on-glass" refraction while preserving specular edge
/// depth and subtle color dispersion.
struct CrystallineCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let accent: Color?
    let cornerRadius: CGFloat
    let showsTopGlow: Bool
    let isHovered: Bool
    let elevated: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fillColor = isHovered
            ? GlassPalette.cardHoverFill(for: colorScheme, reduceTransparency: reduceTransparency)
            : GlassPalette.cardFill(for: colorScheme, reduceTransparency: reduceTransparency)

        return content
            .background {
                ZStack {
                    if !reduceTransparency {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(fillColor)
                }
                .overlay(alignment: .top) {
                    if showsTopGlow, let accent {
                        GlassPalette.accentWashGradient(
                            accent: accent,
                            colorScheme: colorScheme,
                            intensity: isHovered ? 1.25 : 1.0
                        )
                        .frame(height: 72)
                    }
                }
                .clipShape(shape)
            }
            .overlay {
                shape.strokeBorder(
                    GlassPalette.specularRimGradient(
                        for: colorScheme,
                        isHovered: isHovered
                    ),
                    lineWidth: 1
                )
            }
            .overlay {
                shape.stroke(
                    GlassPalette.outerHairline(for: colorScheme),
                    lineWidth: 0.5
                )
            }
            .shadow(
                color: GlassPalette.cardShadow(for: colorScheme, isHovered: isHovered),
                radius: isHovered ? 12 : (elevated ? 8 : 5),
                y: isHovered ? 4 : 2
            )
    }
}

/// L3 Recessed Glass Well for nested slots, badges, keycap tracks, and breakdown tiles.
struct RecessedGlassWellModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(GlassPalette.recessedWellFill(for: colorScheme), in: shape)
            .overlay {
                shape.strokeBorder(
                    GlassPalette.recessedWellStroke(for: colorScheme),
                    lineWidth: 0.5
                )
            }
    }
}

/// Compact L1 Liquid Glass surface for chart hover tooltips.
struct LiquidGlassTooltipModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .liquidGlassChrome(
                in: RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous),
                style: .regular,
                shadowRadius: 8
            )
    }
}

/// Native `.glass` / `.glassProminent` button styles on macOS 26+ with clean
/// macOS 14–15 fallback.
struct GlassActionButtonModifier: ViewModifier {
    let prominent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}

extension View {
    func liquidGlassChrome<S: InsettableShape>(
        in shape: S,
        style: LiquidGlassStyle = .regular,
        tint: Color? = nil,
        interactive: Bool = false,
        shadowRadius: CGFloat = 12
    ) -> some View {
        modifier(
            LiquidGlassChromeModifier(
                shape: shape,
                style: style,
                tint: tint,
                interactive: interactive,
                shadowRadius: shadowRadius
            )
        )
    }

    func crystallineCard(
        accent: Color? = nil,
        cornerRadius: CGFloat = GlassRadius.card,
        showsTopGlow: Bool = true,
        isHovered: Bool = false,
        elevated: Bool = false
    ) -> some View {
        modifier(
            CrystallineCardModifier(
                accent: accent,
                cornerRadius: cornerRadius,
                showsTopGlow: showsTopGlow,
                isHovered: isHovered,
                elevated: elevated
            )
        )
    }

    func recessedGlassWell(cornerRadius: CGFloat = GlassRadius.pill) -> some View {
        modifier(RecessedGlassWellModifier(cornerRadius: cornerRadius))
    }

    func liquidGlassTooltip() -> some View {
        modifier(LiquidGlassTooltipModifier())
    }

    func glassActionButton(prominent: Bool = false) -> some View {
        modifier(GlassActionButtonModifier(prominent: prominent))
    }

    /// Smoothly dims and disables subordinate configuration sections when a
    /// feature's master switch is off.
    func glassSectionDisabled(_ disabled: Bool) -> some View {
        self
            .disabled(disabled)
            .opacity(disabled ? 0.48 : 1.0)
            .animation(.easeInOut(duration: 0.18), value: disabled)
    }
}
