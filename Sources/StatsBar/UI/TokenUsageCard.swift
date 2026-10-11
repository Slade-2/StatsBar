import SwiftUI

/// Shared Tokens-card surface used by the settings page and status popover.
struct TokenUsageCardBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let accent: Color?
    let cornerRadius: CGFloat
    let showsTopGradient: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let accentColor = accent ?? Color.accentColor
        let gradientOpacity = accent == nil ? 0.05 : 0.10
        return content
            .background {
                shape
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.035))
                    .overlay(alignment: .top) {
                        if showsTopGradient {
                            LinearGradient(
                                colors: [accentColor.opacity(gradientOpacity), accentColor.opacity(0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 64)
                        }
                    }
                    .clipShape(shape)
            }
            .overlay {
                shape.stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 0.5)
            }
    }
}

extension View {
    func tokenUsageCard(
        accent: Color? = nil,
        cornerRadius: CGFloat = 16,
        showsTopGradient: Bool = true
    ) -> some View {
        modifier(TokenUsageCardBackground(
            accent: accent,
            cornerRadius: cornerRadius,
            showsTopGradient: showsTopGradient
        ))
    }
}

enum TokenUsageQuotaStyle {
    static func tint(forRemaining remaining: Double) -> Color {
        if remaining <= 10 { return .red }
        if remaining <= 30 { return .orange }
        return .green
    }
}
