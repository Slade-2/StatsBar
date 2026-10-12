import SwiftUI

/// The opaque surface originally used by the Tokens popover.
private struct PopoverBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(colorScheme == .dark
                ? Color(red: 26.0 / 255, green: 27.0 / 255, blue: 30.0 / 255)
                : Color(red: 245.0 / 255, green: 245.0 / 255, blue: 247.0 / 255))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension View {
    func popoverBackground() -> some View {
        modifier(PopoverBackground())
    }
}
