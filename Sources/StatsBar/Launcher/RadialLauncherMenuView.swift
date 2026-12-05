import SwiftUI

struct RadialLauncherMenuView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: RadialLauncherStore

    // Compact ring size
    private let innerRadius: CGFloat = 65
    private let outerRadius: CGFloat = 145

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ringContent
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    updateHover(at: location, size: geo.size)
                case .ended:
                    store.hoveredItem = nil
                }
            }
        }
    }

    /// All slices, icons, and the center lens live INSIDE the view receiving
    /// `.liquidGlassChrome`, so macOS renders Liquid Glass strictly behind them
    /// and never blurs or elevates glass over the icons.
    private var ringContent: some View {
        ZStack {
            if !store.pinnedItems.isEmpty {
                ForEach(Array(store.pinnedItems.enumerated()), id: \.element.id) { index, item in
                    sliceView(for: item, index: index, total: store.pinnedItems.count)
                }
            }

            centerPreview
                .frame(width: innerRadius * 2, height: innerRadius * 2)

            Circle()
                .strokeBorder(
                    GlassPalette.specularRimGradient(for: colorScheme),
                    lineWidth: 1.0
                )
                .allowsHitTesting(false)
        }
        .frame(width: outerRadius * 2, height: outerRadius * 2)
        .liquidGlassChrome(
            in: Circle(),
            style: .regular,
            shadowRadius: 24
        )
    }

    @ViewBuilder
    private func sliceView(for item: PinnedLaunchItem, index: Int, total: Int) -> some View {
        let math = RadialLauncherMath.getSliceMath(index: index, total: total)
        let isHovered = store.hoveredItem?.id == item.id
        let accent = GlassPalette.cpuAccent(for: colorScheme)
        let sliceShape = PieSliceShape(
            startDegrees: math.start,
            endDegrees: math.end,
            innerRadius: innerRadius,
            outerRadius: outerRadius
        )

        ZStack {
            sliceShape
                .fill(
                    isHovered
                        ? AnyShapeStyle(
                            RadialGradient(
                                colors: [
                                    accent.opacity(colorScheme == .dark ? 0.42 : 0.28),
                                    accent.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                ],
                                center: .center,
                                startRadius: innerRadius,
                                endRadius: outerRadius
                            )
                        )
                        : AnyShapeStyle(Color.clear)
                )
                .overlay(
                    sliceShape
                        .stroke(
                            isHovered ? accent.opacity(0.85) : Color.clear,
                            lineWidth: 1.5
                        )
                )
                .animation(.easeOut(duration: 0.12), value: isHovered)

            let radians = math.mid * .pi / 180
            let midRadius = (innerRadius + outerRadius) / 2
            let x = cos(radians) * midRadius
            let y = sin(radians) * midRadius
            let iconSize: CGFloat = isHovered ? 52 : 44

            LauncherIconView(
                image: store.icon(for: item),
                size: iconSize,
                cornerRadius: iconCornerRadius(for: item, size: iconSize)
            )
            .shadow(
                color: .black.opacity(isHovered ? 0.48 : 0.30),
                radius: isHovered ? 7 : 3,
                y: isHovered ? 3 : 1
            )
            .offset(x: x, y: y)
            .animation(.spring(response: 0.24, dampingFraction: 0.65), value: isHovered)
        }
    }

    /// Sculpted crystalline center lens (avoids nested glass-on-glass artifacts
    /// while providing clear contrast for the hovered icon and label).
    @ViewBuilder
    private var centerPreview: some View {
        Circle()
            .fill(
                colorScheme == .dark
                    ? Color.black.opacity(0.32)
                    : Color.white.opacity(0.52)
            )
            .overlay {
                Circle()
                    .strokeBorder(
                        GlassPalette.specularRimGradient(for: colorScheme),
                        lineWidth: 1.0
                    )
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.30 : 0.10),
                radius: 8,
                y: 2
            )
            .overlay {
                if let item = store.hoveredItem {
                    VStack(spacing: 4) {
                        LauncherIconView(
                            image: store.icon(for: item),
                            size: 40,
                            cornerRadius: iconCornerRadius(for: item, size: 40)
                        )
                        .shadow(color: .black.opacity(0.28), radius: 4, y: 1)
                        Text(item.name)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(width: innerRadius * 1.6)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else if store.pinnedItems.isEmpty {
                    Text("去设置里添加\n应用或网页")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(width: innerRadius * 1.6)
                } else {
                    Circle()
                        .fill(Color.primary.opacity(0.28))
                        .frame(width: 8, height: 8)
                }
            }
            .animation(.easeOut(duration: 0.12), value: store.hoveredItem?.id)
    }

    private func iconCornerRadius(for item: PinnedLaunchItem, size: CGFloat) -> CGFloat {
        if case .web = item.kind {
            return LauncherIconView.webCornerRadius(for: size)
        }
        return 0
    }

    private func updateHover(at point: CGPoint, size: CGSize) {
        let index = RadialLauncherMath.activeIndex(
            for: point,
            in: size,
            innerRadius: innerRadius,
            outerRadius: 9999, // Maintains infinite tracking
            total: store.pinnedItems.count
        )
        if let idx = index, store.pinnedItems.indices.contains(idx) {
            store.hoveredItem = store.pinnedItems[idx]
        } else {
            store.hoveredItem = nil
        }
    }
}
