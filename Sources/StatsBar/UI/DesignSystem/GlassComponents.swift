import SwiftUI

/// Consistent header for every settings page: optional glass-tinted icon badge,
/// title, subtitle, and optional trailing control (such as a feature master toggle).
struct SettingsPageHeader<Trailing: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let subtitle: String
    let symbolName: String?
    let accent: Color
    private let trailing: Trailing

    init(
        title: String,
        subtitle: String,
        symbolName: String? = nil,
        accent: Color = .accentColor,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.accent = accent
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbolName {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.13))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            GlassPalette.specularRimGradient(for: colorScheme),
                            lineWidth: 0.75
                        )
                    Image(systemName: symbolName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 36, height: 36)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            trailing
        }
    }
}

extension SettingsPageHeader where Trailing == EmptyView {
    init(
        title: String,
        subtitle: String,
        symbolName: String? = nil,
        accent: Color = .accentColor
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            symbolName: symbolName,
            accent: accent
        ) {
            EmptyView()
        }
    }
}

/// Unified replacement for legacy `GroupBox`: a crisp header, crystalline glass
/// card body, and optional caption footer.
struct GlassSection<HeaderTrailing: View, Content: View>: View {
    let title: String?
    let footer: String?
    let accent: Color?
    let padding: CGFloat
    private let headerTrailing: HeaderTrailing
    private let content: Content

    init(
        _ title: String? = nil,
        footer: String? = nil,
        accent: Color? = nil,
        padding: CGFloat = GlassSpacing.sectionPadding,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.accent = accent
        self.padding = padding
        self.headerTrailing = headerTrailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || HeaderTrailing.self != EmptyView.self {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    headerTrailing
                }
                .padding(.horizontal, 4)
            }

            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .crystallineCard(
                    accent: accent,
                    cornerRadius: GlassRadius.section,
                    showsTopGlow: accent != nil
                )

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }
}

extension GlassSection where HeaderTrailing == EmptyView {
    init(
        _ title: String? = nil,
        footer: String? = nil,
        accent: Color? = nil,
        padding: CGFloat = GlassSpacing.sectionPadding,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title,
            footer: footer,
            accent: accent,
            padding: padding,
            headerTrailing: { EmptyView() },
            content: content
        )
    }
}

/// Subtle hairline divider placed between rows inside a `GlassSection`.
struct GlassSectionDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(GlassPalette.hairlineDivider(for: colorScheme))
            .frame(height: 0.5)
    }
}

/// Standard two-column row inside a `GlassSection`.
struct GlassSettingRow<Trailing: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let subtitle: String?
    let symbolName: String?
    let accent: Color?
    private let trailing: Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        accent: Color? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.accent = accent
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let symbolName {
                let badgeColor = accent ?? .secondary
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(badgeColor.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    Image(systemName: symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(badgeColor)
                }
                .frame(width: 24, height: 24)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            trailing
        }
        .padding(.vertical, 2)
    }
}

/// Semantic glass pill badge used for permissions, alerts, and update states.
struct GlassStatusBadge: View {
    enum Tone {
        case positive
        case warning
        case critical
        case neutral

        var color: Color {
            switch self {
            case .positive: return Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
            case .warning: return Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
            case .critical: return Color(red: 255 / 255, green: 69 / 255, blue: 58 / 255)
            case .neutral: return .secondary
            }
        }

        func foreground(for colorScheme: ColorScheme) -> Color {
            guard colorScheme == .light else { return color }
            switch self {
            case .positive: return Color(red: 21 / 255, green: 148 / 255, blue: 58 / 255)
            case .warning: return Color(red: 196 / 255, green: 106 / 255, blue: 0 / 255)
            case .critical: return Color(red: 215 / 255, green: 42 / 255, blue: 32 / 255)
            case .neutral: return .secondary
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme

    let text: String
    let symbolName: String
    let tone: Tone

    var body: some View {
        let fg = tone.foreground(for: colorScheme)
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            tone.color.opacity(colorScheme == .dark ? 0.16 : 0.12),
            in: Capsule()
        )
        .overlay {
            Capsule()
                .strokeBorder(
                    tone.color.opacity(colorScheme == .dark ? 0.34 : 0.26),
                    lineWidth: 0.5
                )
        }
    }
}

/// Unified keycap-style hotkey recorder button shared across Radial, Screenshot,
/// Pin, and Mouse settings.
struct GlassHotkeyRecorderButton: View {
    @Environment(\.colorScheme) private var colorScheme

    let displayText: String
    let isRecording: Bool
    var recordingPrompt: String = "请按下快捷键…（Esc 取消）"
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isRecording {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                }
                Text(isRecording ? recordingPrompt : displayText)
                    .font(.system(size: 12, weight: .medium, design: isRecording ? .default : .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minWidth: 120)
            .background(backgroundFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(borderColor, lineWidth: isRecording ? 1.25 : 0.75)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var backgroundFill: Color {
        if isRecording {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13)
        }
        if isHovered {
            return colorScheme == .dark
                ? Color.white.opacity(0.11)
                : Color.black.opacity(0.065)
        }
        return GlassPalette.recessedWellFill(for: colorScheme)
    }

    private var borderColor: Color {
        if isRecording {
            return Color.accentColor.opacity(0.85)
        }
        return isHovered
            ? Color.primary.opacity(0.22)
            : GlassPalette.recessedWellStroke(for: colorScheme)
    }
}

/// Compact keycap pill used in shortcut hints and overlays.
struct GlassKeycap: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(GlassPalette.recessedWellFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(GlassPalette.recessedWellStroke(for: colorScheme), lineWidth: 0.5)
            }
    }
}
