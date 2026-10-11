import SwiftUI

/// Value-scoped transitions: SwiftUI schedules frames only while a value changes.
private struct NumericValueTransition: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: Text
    let value: String

    var body: some View {
        text
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: value)
            .transaction { transaction in
                if reduceMotion { transaction.disablesAnimations = true }
            }
    }
}

private struct BarValueTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Double

    func body(content: Content) -> some View {
        content
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: value)
            .transaction { transaction in
                if reduceMotion { transaction.disablesAnimations = true }
            }
    }
}

// Keep the numeric content transition on a concrete Text, after its text styling.
extension Text {
    func animatedNumber(_ displayedValue: String) -> some View {
        NumericValueTransition(text: self, value: displayedValue)
    }
}

extension View {
    func animatedBar(_ fraction: Double) -> some View {
        modifier(BarValueTransition(value: fraction))
    }
}

/// Animate only the rendered content; the NSPopover window and its anchor stay fixed.
struct PopoverEntrance<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .scaleEffect(reduceMotion || appeared ? 1 : 0.95, anchor: .top)
            .opacity(reduceMotion || appeared ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72)) {
                    appeared = true
                }
            }
            .transaction { transaction in
                if reduceMotion { transaction.disablesAnimations = true }
            }
    }
}
