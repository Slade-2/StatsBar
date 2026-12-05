import SwiftUI

/// Full-height dual-pane hardware settings page (CPU/GPU, Memory, Disk, Network):
/// card visibility switches on the left, live Liquid Glass popover preview with
/// drag-to-reorder filling the remaining window height on the right.
struct MetricDetailSettingsView<Card: DetailCard>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var monitor: SystemMonitor

    let title: String
    let subtitle: String
    let metric: MonitorMetric
    let cardsKeyPath: WritableKeyPath<AppSettings, CardPreferences<Card>>

    var body: some View {
        let preferences = store.settings[keyPath: cardsKeyPath]
        let accent = metricAccent

        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: title,
                subtitle: subtitle,
                symbolName: metric.symbolName,
                accent: accent
            ) {
                Button("恢复默认布局") {
                    store.resetCards(cardsKeyPath)
                }
                .controlSize(.small)
                .glassActionButton()
                .disabled(preferences == CardPreferences<Card>())
            }

            HStack(alignment: .top, spacing: 20) {
                leftCardList(preferences: preferences, accent: accent)
                    .frame(width: 248)

                rightPreviewStage(preferences: preferences, accent: accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, GlassSpacing.pageHorizontal)
        .padding(.top, GlassSpacing.pageTop)
        .padding(.bottom, GlassSpacing.pageBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func leftCardList(
        preferences: CardPreferences<Card>,
        accent: Color
    ) -> some View {
        let visibleOrder = preferences.visibleCards
        return GlassSection(
            "详情卡片",
            footer: "按住右侧预览中的任意卡片上下拖动，即可实时调整弹窗显示顺序。"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(preferences.entries.enumerated()), id: \.element.id) { index, entry in
                    if let card = Card(rawValue: entry.id) {
                        if index > 0 {
                            GlassSectionDivider()
                        }
                        let orderNumber = visibleOrder.firstIndex(of: card).map { $0 + 1 }
                        let canHide = !(entry.visible && preferences.visibleCount <= 1)
                        HStack(spacing: 10) {
                            orderBadge(number: orderNumber, accent: accent)
                            Text(card.title)
                                .font(.system(size: 13))
                                .foregroundStyle(entry.visible ? .primary : .secondary)
                            Spacer(minLength: 8)
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { entry.visible },
                                    set: { visible in
                                        store.updateCards(cardsKeyPath) {
                                            $0.setVisible(visible, for: card)
                                        }
                                    }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(!canHide)
                            .help(canHide ? "显示或隐藏卡片" : "每个弹窗至少保留一张卡片")
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func orderBadge(number: Int?, accent: Color) -> some View {
        ZStack {
            Circle()
                .fill(
                    number != nil
                        ? accent.opacity(colorScheme == .dark ? 0.22 : 0.14)
                        : GlassPalette.recessedWellFill(for: colorScheme)
                )
            Text(number.map { "\($0)" } ?? "—")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(number != nil ? accent : .secondary)
        }
        .frame(width: 20, height: 20)
    }

    private func rightPreviewStage(
        preferences: CardPreferences<Card>,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("弹窗实时预览")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Label("支持拖动排序 · 330 pt 实机比例", systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)

            ZStack {
                previewBackdrop(accent: accent)

                ScrollView(.vertical) {
                    VStack {
                        DetailCardPreviewPane(
                            visibleCards: preferences.visibleCards,
                            headerTitle: title,
                            headerSymbol: metric.symbolName,
                            headerAccent: accent,
                            onCommitOrder: { visibleOrder in
                                store.updateCards(cardsKeyPath) {
                                    $0.applyVisibleOrder(visibleOrder)
                                }
                            }
                        ) { card in
                            MetricDetailCardContent(
                                monitor: monitor,
                                settingsStore: store,
                                metric: metric,
                                cardID: card.id,
                                showsLiveCards: true
                            )
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                    .padding(.horizontal, 16)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: GlassRadius.section, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GlassRadius.section, style: .continuous)
                    .strokeBorder(GlassPalette.specularRimGradient(for: colorScheme), lineWidth: 0.75)
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassRadius.section, style: .continuous)
                    .stroke(GlassPalette.outerHairline(for: colorScheme), lineWidth: 0.5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Subtle ambient wallpaper-like backdrop behind the live popover preview
    /// so the user can perceive the Liquid Glass translucency and depth.
    private func previewBackdrop(accent: Color) -> some View {
        ZStack {
            Rectangle()
                .fill(
                    colorScheme == .dark
                        ? Color(white: 0.09)
                        : Color(red: 234 / 255, green: 238 / 255, blue: 245 / 255)
                )

            RadialGradient(
                colors: [
                    accent.opacity(colorScheme == .dark ? 0.24 : 0.16),
                    accent.opacity(0)
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 340
            )

            RadialGradient(
                colors: [
                    GlassPalette.gpuAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.12),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 320
            )
        }
    }

    private var metricAccent: Color {
        switch metric {
        case .cpu: return GlassPalette.cpuAccent(for: colorScheme)
        case .memory: return GlassPalette.memoryAccent(for: colorScheme)
        case .disk: return GlassPalette.diskAccent(for: colorScheme)
        case .network: return GlassPalette.networkAccent(for: colorScheme)
        }
    }
}
