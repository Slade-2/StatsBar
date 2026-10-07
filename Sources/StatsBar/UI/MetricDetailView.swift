import SwiftUI

struct MetricDetailView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var popoverState: PopoverState
    @ObservedObject var settingsStore: SettingsStore

    let metric: MonitorMetric
    let openSettings: () -> Void
    let quit: () -> Void

    private let cardCornerRadius: CGFloat = 10
    private let cardPadding: CGFloat = 12
    private let secondaryFont = Font.system(size: 11, weight: .regular)
    private let valueFont = Font.system(size: 13, weight: .semibold).monospacedDigit()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            footer
        }
        .padding(14)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var content: some View {
        switch metric {
        case .cpu:
            cpuContent
        case .memory:
            memoryContent
        case .disk:
            diskContent
        case .network:
            networkContent
        }
    }

    @ViewBuilder
    private var cpuContent: some View {
        let cards = settingsStore.settings.cpu.cards

        if cards.visibleCards.isEmpty {
            emptyContentCard
        } else {
            ForEach(cards.visibleCards) { card in
                switch card {
                case .ring:
                    ringGaugeCard
                case .cpuHistory:
                    if popoverState.visibleMetric == metric {
                        historyOverviewCard(.cpu)
                    }
                case .gpuHistory:
                    if popoverState.visibleMetric == metric {
                        historyOverviewCard(.gpu)
                    }
                case .cores:
                    cpuCoresCard
                case .topProcesses:
                    processListCard(.cpu)
                }
            }
        }
    }

    @ViewBuilder
    private var memoryContent: some View {
        let cards = settingsStore.settings.memory.cards

        if cards.visibleCards.isEmpty {
            emptyContentCard
        } else {
            ForEach(cards.visibleCards) { card in
                switch card {
                case .history:
                    if popoverState.visibleMetric == metric {
                        historyOverviewCard(.memory)
                    }
                case .breakdown:
                    memoryBreakdownCard
                case .topProcesses:
                    processListCard(.memory)
                }
            }
        }
    }

    @ViewBuilder
    private var diskContent: some View {
        let cards = settingsStore.settings.disk.cards

        if cards.visibleCards.isEmpty {
            emptyContentCard
        } else {
            ForEach(cards.visibleCards) { card in
                switch card {
                case .history:
                    if popoverState.visibleMetric == metric {
                        historyOverviewCard(.disk)
                    }
                case .topProcesses:
                    processListCard(.disk)
                }
            }
        }
    }

    @ViewBuilder
    private var networkContent: some View {
        let cards = settingsStore.settings.network.cards

        if cards.visibleCards.isEmpty {
            emptyContentCard
        } else {
            ForEach(cards.visibleCards) { card in
                switch card {
                case .history:
                    if popoverState.visibleMetric == metric {
                        historyOverviewCard(.network)
                    }
                case .topProcesses:
                    networkProcessCard
                }
            }
        }
    }

    private func historyOverviewCard(_ metric: HistoryCardMetric) -> some View {
        HistoryOverviewCard(
            historyStore: historyStore,
            metrics: monitor.metrics,
            metric: metric,
            timeRange: settingsStore.settings.historyTimeRange
        )
    }

    private var ringGaugeCard: some View {
        RingGaugeCard(
            cpuUsage: monitor.metrics.cpu?.total,
            cpuTemperature: monitor.metrics.sensors?.temperatureCelsius,
            cpuFrequencyMHz: monitor.metrics.cpuPClusterFrequencyMHz,
            gpuUsage: monitor.metrics.gpu?.usage,
            gpuTemperature: monitor.metrics.gpu?.temperatureCelsius,
            gpuFrequencyMHz: monitor.metrics.gpu?.frequencyMHz
        )
    }

    private var cpuCoresCard: some View {
        card(
            title: "核心使用率",
            systemImage: "cpu",
            summaryLabel: nil,
            summaryValue: nil
        ) {
            if let cores = monitor.metrics.cpu?.cores, !cores.isEmpty {
                LazyVGrid(columns: coreColumns, alignment: .leading, spacing: 8) {
                    ForEach(cores) { core in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 3) {
                                Text("C\(core.id)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 1)
                                Text(ByteFormatting.percentage(core.usage))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            }
                            ProgressView(value: core.usage)
                                .progressViewStyle(.linear)
                                .tint(coreColor(core.usage))
                        }
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private var memoryBreakdownCard: some View {
        card(
            title: "内存分类",
            systemImage: "chart.pie",
            summaryLabel: nil,
            summaryValue: nil
        ) {
            if let memory = monitor.metrics.memory {
                VStack(alignment: .leading, spacing: 10) {
                    segmentedMemoryBar(memory)
                    LazyVGrid(columns: fourColumns, spacing: 6) {
                        ForEach(memorySegments(memory)) { segment in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(segment.color)
                                        .frame(width: 6, height: 6)
                                    Text(segment.title)
                                        .font(secondaryFont)
                                        .foregroundStyle(.secondary)
                                }
                                Text(ByteFormatting.bytes(segment.bytes))
                                    .font(valueFont)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .background(
                                Color.white.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        }
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private func processListCard(_ ranking: ProcessRanking) -> some View {
        card(
            title: ranking.title,
            systemImage: "list.number",
            summaryLabel: nil,
            summaryValue: nil
        ) {
            let rows = rankedProcesses(monitor.metrics.processes, ranking: ranking)
            if rows.isEmpty {
                Text("暂无数据")
                    .font(secondaryFont)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    processHeader(ranking)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, process in
                        processRow(
                            process,
                            ranking: ranking,
                            isAlternate: index.isMultiple(of: 2)
                        )
                    }
                }
            }
        }
    }

    private func processHeader(_ ranking: ProcessRanking) -> some View {
        HStack(spacing: 8) {
            Text("进程")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("PID")
                .frame(width: 58, alignment: .trailing)
            switch ranking {
            case .cpu:
                Text("CPU")
                    .frame(width: 58, alignment: .trailing)
            case .memory:
                Text("内存")
                    .frame(width: 76, alignment: .trailing)
            case .disk:
                Text("读")
                    .frame(width: 70, alignment: .trailing)
                Text("写")
                    .frame(width: 70, alignment: .trailing)
            }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
    }

    private func processRow(
        _ process: ProcessUsage,
        ranking: ProcessRanking,
        isAlternate: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Text(process.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(process.pid)")
                .frame(width: 58, alignment: .trailing)
                .foregroundStyle(.secondary)
            switch ranking {
            case .cpu:
                Text(ByteFormatting.processPercentage(process.cpuUsage))
                    .frame(width: 58, alignment: .trailing)
            case .memory:
                Text(ByteFormatting.bytes(process.memoryBytes))
                    .frame(width: 76, alignment: .trailing)
            case .disk:
                Text(ByteFormatting.rate(process.diskReadBytesPerSecond))
                    .frame(width: 70, alignment: .trailing)
                Text(ByteFormatting.rate(process.diskWriteBytesPerSecond))
                    .frame(width: 70, alignment: .trailing)
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            isAlternate ? Color.white.opacity(0.035) : Color.clear,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
    }

    private var emptyContentCard: some View {
        card(
            title: "\(metric.title) 详情",
            systemImage: metric.symbolName,
            summaryLabel: nil,
            summaryValue: nil
        ) {
            Text("当前未选择显示内容")
                .font(secondaryFont)
                .foregroundStyle(.secondary)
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

    private var coreColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 6, alignment: .leading),
            count: 5
        )
    }

    private var fourColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 6, alignment: .leading),
            count: 4
        )
    }

    private var placeholder: some View {
        Text("正在采样")
            .font(secondaryFont)
            .foregroundStyle(.secondary)
    }

    private func rankedProcesses(
        _ processes: [ProcessUsage],
        ranking: ProcessRanking
    ) -> [ProcessUsage] {
        let sorted = processes.sorted { first, second in
            switch ranking {
            case .cpu:
                return first.cpuUsage > second.cpuUsage
            case .memory:
                return first.memoryBytes > second.memoryBytes
            case .disk:
                return first.diskReadBytesPerSecond + first.diskWriteBytesPerSecond
                    > second.diskReadBytesPerSecond + second.diskWriteBytesPerSecond
            }
        }
        return Array(sorted.prefix(10))
    }

    private var networkProcessCard: some View {
        card(
            title: "Top10 网络进程",
            systemImage: "list.number",
            summaryLabel: monitor.networkProcessesAreLive ? nil : "更新中…",
            summaryValue: nil
        ) {
            let rows = rankedNetworkProcesses(monitor.networkProcesses)
            if rows.isEmpty {
                Text(monitor.networkProcessesAreLive ? "暂无数据" : "更新中…")
                    .font(secondaryFont)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    networkProcessHeader
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, process in
                        networkProcessRow(
                            process,
                            isAlternate: index.isMultiple(of: 2)
                        )
                    }
                }
            }
        }
    }

    private var networkProcessHeader: some View {
        HStack(spacing: 8) {
            Text("进程")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("PID")
                .frame(width: 58, alignment: .trailing)
            Text("下载")
                .frame(width: 70, alignment: .trailing)
            Text("上传")
                .frame(width: 70, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
    }

    private func networkProcessRow(
        _ process: NetworkProcessUsage,
        isAlternate: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Text(process.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(process.pid)")
                .frame(width: 58, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(ByteFormatting.rate(process.downloadBytesPerSecond))
                .frame(width: 70, alignment: .trailing)
            Text(ByteFormatting.rate(process.uploadBytesPerSecond))
                .frame(width: 70, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            isAlternate ? Color.white.opacity(0.035) : Color.clear,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
    }

    private func rankedNetworkProcesses(
        _ processes: [NetworkProcessUsage]
    ) -> [NetworkProcessUsage] {
        let sorted = processes.sorted { first, second in
            first.downloadBytesPerSecond + first.uploadBytesPerSecond
                > second.downloadBytesPerSecond + second.uploadBytesPerSecond
        }
        return Array(sorted.prefix(10))
    }

    private func card<Content: View>(
        title: String,
        systemImage: String,
        summaryLabel: String?,
        summaryValue: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                if let summaryLabel {
                    Text(summaryLabel)
                        .font(secondaryFont)
                        .foregroundStyle(.secondary)
                }
                if let summaryValue {
                    Text(summaryValue)
                        .font(valueFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            content()
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.white.opacity(0.06),
            in: RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
        }
    }

    private func segmentedMemoryBar(_ memory: MemoryUsage) -> some View {
        let segments = memorySegments(memory)
        let total = max(segments.reduce(0) { $0 + $1.bytes }, 1)

        return GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(segments) { segment in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(segment.color)
                        .frame(
                            width: max(
                                proxy.size.width * CGFloat(segment.bytes) / CGFloat(total) - 2,
                                2
                            ),
                            height: 10
                        )
                }
            }
        }
        .frame(height: 10)
        .background(Color.white.opacity(0.08), in: Capsule())
        .clipShape(Capsule())
    }

    private func memorySegments(_ memory: MemoryUsage) -> [MemorySegment] {
        [
            MemorySegment(title: "活跃", bytes: memory.activeBytes, color: .blue),
            MemorySegment(title: "联动", bytes: memory.wiredBytes, color: .orange),
            MemorySegment(title: "压缩", bytes: memory.compressedBytes, color: .purple),
            MemorySegment(title: "空闲", bytes: memory.freeBytes, color: .secondary.opacity(0.45))
        ]
    }

    private func coreColor(_ usage: Double) -> Color {
        switch usage {
        case 0.75...:
            return .red
        case 0.45...:
            return .orange
        default:
            return .blue
        }
    }
}

private enum ProcessRanking {
    case cpu
    case memory
    case disk

    var title: String {
        switch self {
        case .cpu:
            return "Top10 CPU 进程"
        case .memory:
            return "Top10 内存进程"
        case .disk:
            return "Top10 磁盘进程"
        }
    }
}

private struct MemorySegment: Identifiable {
    let title: String
    let bytes: UInt64
    let color: Color

    var id: String { title }
}
