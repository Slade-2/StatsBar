import SwiftUI

/// Shared Tokens-card surface used by the settings page and status popover.
/// Delegates to the unified L2 Crystalline Glass card system.
extension View {
    func tokenUsageCard(
        accent: Color? = nil,
        cornerRadius: CGFloat = GlassRadius.card,
        showsTopGradient: Bool = true
    ) -> some View {
        crystallineCard(
            accent: accent ?? (showsTopGradient ? Color.accentColor : nil),
            cornerRadius: cornerRadius,
            showsTopGlow: showsTopGradient
        )
    }
}

enum TokenUsageQuotaStyle {
    static func tint(forRemaining remaining: Double) -> Color {
        if remaining <= 10 { return .red }
        if remaining <= 30 { return .orange }
        return .green
    }
}
