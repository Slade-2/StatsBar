import SwiftUI

/// Native translucent Liquid Glass surface for menu-bar popovers.
/// Rather than painting an opaque box over NSPopover (which hides macOS 26+'s
/// native Liquid Glass shell and creates a seam at the popover arrow), this
/// modifier lets the system popover glass breathe while adding a restrained
/// top ambient wash matched to the popover's semantic accent.
private struct PopoverBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let accent: Color?

    func body(content: Content) -> some View {
        content
            .background {
                ZStack(alignment: .top) {
                    if reduceTransparency {
                        colorScheme == .dark
                            ? Color(red: 26 / 255, green: 27 / 255, blue: 30 / 255)
                            : Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255)
                    } else {
                        Color.clear
                    }

                    if let accent {
                        LinearGradient(
                            colors: [
                                accent.opacity(colorScheme == .dark ? 0.11 : 0.07),
                                accent.opacity(0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 84)
                    }
                }
            }
    }
}

extension View {
    func popoverBackground(accent: Color? = nil) -> some View {
        modifier(PopoverBackground(accent: accent))
    }
}

/// Adaptive vertical scroll wrapper for menu-bar popovers.
/// - Fits the content's exact natural height when it fits within `maxHeight`
///   (zero extra blank space, scroll disabled, indicators hidden).
/// - Smoothly caps height at `maxHeight` and enables scrolling when cards
///   exceed the screen budget, keeping the popover header and footer pinned.
/// - Uses a single persistent ScrollView so child view state (charts, caches)
///   is never reset when content height changes.
struct PopoverScrollContainer<Content: View>: View {
    let maxHeight: CGFloat
    private let content: Content

    @State private var measuredHeight: CGFloat?

    init(maxHeight: CGFloat, @ViewBuilder content: () -> Content) {
        self.maxHeight = max(maxHeight, 160)
        self.content = content()
    }

    private var needsScrolling: Bool {
        guard let measuredHeight else { return false }
        return measuredHeight > maxHeight + 1
    }

    private var resolvedHeight: CGFloat? {
        guard let measuredHeight, measuredHeight > 0 else { return nil }
        return min(measuredHeight, maxHeight)
    }

    var body: some View {
        ScrollView(.vertical) {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: PopoverContentHeightKey.self,
                            value: ceil(proxy.size.height)
                        )
                    }
                }
        }
        .scrollDisabled(!needsScrolling)
        .scrollIndicators(needsScrolling ? .automatic : .never)
        .frame(height: resolvedHeight)
        .frame(maxHeight: maxHeight)
        .onPreferenceChange(PopoverContentHeightKey.self) { height in
            if height > 0, measuredHeight != height {
                measuredHeight = height
            }
        }
    }
}

private struct PopoverContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Shared compact header pinned at the top of all 5 status-bar popovers.
struct PopoverHeaderBar<Trailing: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let symbolName: String
    let accent: Color
    private let trailing: Trailing

    init(
        title: String,
        symbolName: String,
        accent: Color,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.symbolName = symbolName
        self.accent = accent
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(accent.opacity(colorScheme == .dark ? 0.22 : 0.14))
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        GlassPalette.specularRimGradient(for: colorScheme),
                        lineWidth: 0.5
                    )
                Image(systemName: symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 24, height: 24)

            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 6)

            trailing
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }
}

/// Hoverable icon button used in the pinned popover footer bar.
struct PopoverIconButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String
    let helpText: String
    var destructive: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    isHovered
                        ? (destructive ? Color.red : Color.primary)
                        : Color.secondary
                )
                .frame(width: 26, height: 26)
                .background(
                    isHovered
                        ? (destructive
                            ? Color.red.opacity(colorScheme == .dark ? 0.18 : 0.12)
                            : GlassPalette.recessedWellFill(for: colorScheme))
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

/// Shared bottom action bar pinned at the bottom of all 5 status-bar popovers.
struct PopoverFooterBar<Leading: View>: View {
    let openSettingsHelp: String
    let openSettings: () -> Void
    let quit: () -> Void
    private let leading: Leading

    init(
        openSettingsHelp: String = "打开设置",
        openSettings: @escaping () -> Void,
        quit: @escaping () -> Void,
        @ViewBuilder leading: () -> Leading
    ) {
        self.openSettingsHelp = openSettingsHelp
        self.openSettings = openSettings
        self.quit = quit
        self.leading = leading()
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassSectionDivider()
                .padding(.horizontal, 14)

            HStack(spacing: 6) {
                leading
                Spacer(minLength: 8)
                PopoverIconButton(
                    systemImage: "gearshape",
                    helpText: openSettingsHelp,
                    action: openSettings
                )
                PopoverIconButton(
                    systemImage: "power",
                    helpText: "退出 StatsBar",
                    destructive: true,
                    action: quit
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}
