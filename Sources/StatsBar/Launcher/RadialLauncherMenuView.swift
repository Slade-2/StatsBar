import SwiftUI

struct RadialLauncherMenuView: View {
    @ObservedObject var store: RadialLauncherStore

    // Compact ring size
    private let innerRadius: CGFloat = 65
    private let outerRadius: CGFloat = 145

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Solid dark background matching the design
                Circle()
                    .fill(Color(white: 0.1, opacity: 0.95))
                    .frame(width: outerRadius * 2, height: outerRadius * 2)
                    .shadow(color: .black.opacity(0.8), radius: 20, y: 10)

                if store.pinnedItems.isEmpty {
                    Text("去设置里添加应用/网页")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .frame(width: innerRadius * 1.6)
                } else {
                    ForEach(Array(store.pinnedItems.enumerated()), id: \.element.id) { index, item in
                        sliceView(for: item, index: index, total: store.pinnedItems.count)
                    }
                }

                // Center Cutout Preview
                centerPreview
                    .frame(width: innerRadius * 2, height: innerRadius * 2)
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

    @ViewBuilder
    private func sliceView(for item: PinnedLaunchItem, index: Int, total: Int) -> some View {
        let math = RadialLauncherMath.getSliceMath(index: index, total: total)
        let isHovered = store.hoveredItem?.id == item.id

        ZStack {
            // Invisible when idle to remove dividing lines, blue when hovered
            PieSliceShape(startDegrees: math.start, endDegrees: math.end, innerRadius: innerRadius, outerRadius: outerRadius)
                .fill(isHovered ? Color.blue.opacity(0.3) : Color.clear)
                .overlay(
                    PieSliceShape(startDegrees: math.start, endDegrees: math.end, innerRadius: innerRadius, outerRadius: outerRadius)
                        .stroke(isHovered ? Color.blue.opacity(0.8) : Color.clear, lineWidth: 1.5)
                )
                .animation(.easeOut(duration: 0.1), value: isHovered)

            let radians = math.mid * .pi / 180
            let midRadius = (innerRadius + outerRadius) / 2
            let x = cos(radians) * midRadius
            let y = sin(radians) * midRadius

            // Large icons relative to the compact ring size
            LauncherIconView(
                image: store.icon(for: item),
                size: isHovered ? 52 : 44,
                cornerRadius: iconCornerRadius(for: item, size: isHovered ? 52 : 44)
            )
                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                .offset(x: x, y: y)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: isHovered)
        }
    }

    @ViewBuilder
    private var centerPreview: some View {
        // Very dark center circle
        Circle()
            .fill(Color.black.opacity(0.85))
            .shadow(color: .black.opacity(0.6), radius: 10)
            .overlay(Circle().stroke(Color(white: 0.15), lineWidth: 1))
            .overlay {
                if let item = store.hoveredItem {
                    VStack(spacing: 4) {
                        LauncherIconView(
                            image: store.icon(for: item),
                            size: 40,
                            cornerRadius: iconCornerRadius(for: item, size: 40)
                        )
                        Text(item.name)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .frame(width: innerRadius * 1.6)
                    }
            }
        }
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
