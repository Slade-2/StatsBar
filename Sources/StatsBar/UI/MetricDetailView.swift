import SwiftUI

struct MetricDetailView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var popoverState: PopoverState
    @ObservedObject var settingsStore: SettingsStore

    let metric: MonitorMetric
    let openSettings: () -> Void
    let quit: () -> Void

    private let secondaryFont = Font.system(size: 11, weight: .regular)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            footer
        }
        .padding(14)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
        .popoverBackground()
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

    private var footer: some View {
        HStack(spacing: 12) {
            Label("每秒刷新", systemImage: "clock.arrow.circlepath")
                .font(secondaryFont)
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: openSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("设置")
            Button(action: quit) {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("退出 StatsBar")
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }
}
