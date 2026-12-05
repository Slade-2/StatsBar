import SwiftUI

struct MetricDetailView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var popoverState: PopoverState
    @ObservedObject var settingsStore: SettingsStore

    let metric: MonitorMetric
    var maxPopoverHeight: CGFloat = 680
    let openSettings: () -> Void
    let quit: () -> Void

    private static let chromeReservedHeight: CGFloat = 88

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PopoverHeaderBar(
                title: headerTitle,
                symbolName: metric.symbolName,
                accent: metricAccent
            ) {
                if let summary = headerSummary {
                    Text(summary)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .animatedNumber(summary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .recessedGlassWell(cornerRadius: GlassRadius.pill)
                }
            }

            PopoverScrollContainer(
                maxHeight: max(maxPopoverHeight - Self.chromeReservedHeight, 220)
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .padding(.bottom, 6)
            }

            PopoverFooterBar(
                openSettingsHelp: "配置\(headerTitle)弹窗",
                openSettings: openSettings,
                quit: quit
            ) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(GlassPalette.memoryAccent(for: colorScheme))
                        .frame(width: 6, height: 6)
                    Text("每秒实时刷新")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 4)
            }
        }
        .frame(width: 330)
        .popoverBackground(accent: metricAccent)
    }

    @ViewBuilder
    private var content: some View {
        let cardIDs = visibleCardIDs
        if cardIDs.isEmpty {
            MetricDetailEmptyCard(metric: metric)
        } else {
            ForEach(cardIDs, id: \.self) { cardID in
                MetricDetailCardContent(
                    monitor: monitor,
                    settingsStore: settingsStore,
                    metric: metric,
                    cardID: cardID,
                    showsLiveCards: popoverState.visibleMetric == metric
                )
            }
        }
    }

    private var visibleCardIDs: [String] {
        switch metric {
        case .cpu:
            return settingsStore.settings.cpu.cards.visibleCards.map(\.id)
        case .memory:
            return settingsStore.settings.memory.cards.visibleCards.map(\.id)
        case .disk:
            return settingsStore.settings.disk.cards.visibleCards.map(\.id)
        case .network:
            return settingsStore.settings.network.cards.visibleCards.map(\.id)
        }
    }

    private var headerTitle: String {
        switch metric {
        case .cpu: return "CPU 与 GPU"
        case .memory: return "内存"
        case .disk: return "硬盘"
        case .network: return "网络"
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

    private var headerSummary: String? {
        switch metric {
        case .cpu:
            let cpu = monitor.metrics.cpu.map { ByteFormatting.percentage($0.total) } ?? "--"
            let gpu = monitor.metrics.gpu?.usage.map { ByteFormatting.percentage($0) } ?? "--"
            return "CPU \(cpu) · GPU \(gpu)"
        case .memory:
            guard let memory = monitor.metrics.memory else { return nil }
            return "压力 \(ByteFormatting.percentage(memory.pressure))"
        case .disk:
            guard let disk = monitor.metrics.disk else { return nil }
            return "已用 \(ByteFormatting.percentage(disk.usage))"
        case .network:
            guard let network = monitor.metrics.network else { return nil }
            return "↓ \(ByteFormatting.compactStatusRate(network.downloadBytesPerSecond))"
        }
    }
}
