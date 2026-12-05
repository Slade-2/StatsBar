import SwiftUI

/// Renders one card of a metric popover. The popover itself and the settings
/// window's popup preview both build their card stacks from this view, so the
/// preview shows exactly what the popover shows.
struct MetricDetailCardContent: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var settingsStore: SettingsStore

    let metric: MonitorMetric
    let cardID: String
    /// Live cards and sparklines are only built while the popover is open (or,
    /// in settings, while the matching page is selected).
    let showsLiveCards: Bool

    var body: some View {
        switch metric {
        case .cpu:
            if let card = CPUDetailCard(rawValue: cardID) {
                cpuCard(card)
            }
        case .memory:
            if let card = MemoryDetailCard(rawValue: cardID) {
                memoryCard(card)
            }
        case .disk:
            if let card = DiskDetailCard(rawValue: cardID) {
                diskCard(card)
            }
        case .network:
            if let card = NetworkDetailCard(rawValue: cardID) {
                networkCard(card)
            }
        }
    }

    @ViewBuilder
    private func cpuCard(_ card: CPUDetailCard) -> some View {
        switch card {
        case .ring:
            ringGaugeCard
        case .cpuHistory:
            if showsLiveCards {
                liveMetricCard(.cpu)
            }
        case .gpuHistory:
            if showsLiveCards {
                liveMetricCard(.gpu)
            }
        case .cores:
            cpuCoresCard
        case .topProcesses:
            processListCard(.cpu)
        }
    }

    @ViewBuilder
    private func memoryCard(_ card: MemoryDetailCard) -> some View {
        switch card {
        case .history:
            if showsLiveCards {
                liveMetricCard(.memory)
            }
        case .breakdown:
            memoryBreakdownCard
        case .topProcesses:
            processListCard(.memory)
        }
    }

    @ViewBuilder
    private func diskCard(_ card: DiskDetailCard) -> some View {
        switch card {
        case .history:
            if showsLiveCards {
                liveMetricCard(.disk)
            }
        case .topProcesses:
            processListCard(.disk)
        }
    }

    @ViewBuilder
    private func networkCard(_ card: NetworkDetailCard) -> some View {
        switch card {
        case .history:
            if showsLiveCards {
                liveMetricCard(.network)
            }
        case .ipInfo:
            NetworkIPInfoCard()
        case .topProcesses:
            networkProcessCard
        }
    }

    private func liveMetricCard(_ metric: HistoryCardMetric) -> some View {
        HardwareMetricCard(monitor: monitor, metric: metric, width: nil)
    }

    private var accent: Color {
        switch metric {
        case .cpu: return GlassPalette.cpuAccent(for: colorScheme)
        case .memory: return GlassPalette.memoryAccent(for: colorScheme)
        case .disk: return GlassPalette.diskAccent(for: colorScheme)
        case .network: return GlassPalette.networkAccent(for: colorScheme)
        }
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
        DetailCardContainer(
            accent: accent,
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
        DetailCardContainer(
            accent: accent,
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
                                        .font(DetailCardStyle.secondaryFont)
                                        .foregroundStyle(.secondary)
                                }
                                Text(ByteFormatting.bytes(segment.bytes))
                                    .font(DetailCardStyle.valueFont)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .recessedGlassWell(cornerRadius: 8)
                        }
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private func processListCard(_ ranking: ProcessRanking) -> some View {
        DetailCardContainer(
            accent: accent,
            title: ranking.title,
            systemImage: "list.number",
            summaryLabel: nil,
            summaryValue: nil
        ) {
            let rows = rankedProcesses(monitor.metrics.processes, ranking: ranking)
            if rows.isEmpty {
                Text("暂无数据")
                    .font(DetailCardStyle.secondaryFont)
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
        HStack(spacing: 6) {
            Text("进程")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("PID")
                .frame(width: 40, alignment: .trailing)
            switch ranking {
            case .cpu:
                Text("CPU")
                    .frame(width: 58, alignment: .trailing)
            case .memory:
                Text("内存")
                    .frame(width: 76, alignment: .trailing)
            case .disk:
                Text("读")
                    .frame(width: 64, alignment: .trailing)
                Text("写")
                    .frame(width: 64, alignment: .trailing)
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
        HStack(spacing: 6) {
            Text(process.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(process.pid)")
                .frame(width: 40, alignment: .trailing)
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
                    .frame(width: 64, alignment: .trailing)
                Text(ByteFormatting.rate(process.diskWriteBytesPerSecond))
                    .frame(width: 64, alignment: .trailing)
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            isAlternate ? GlassPalette.zebraRowFill(for: colorScheme) : Color.clear,
            in: RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
        )
    }

    private var networkProcessCard: some View {
        DetailCardContainer(
            accent: accent,
            title: "Top10 网络进程",
            systemImage: "list.number",
            summaryLabel: monitor.networkProcessesAreLive ? nil : "更新中…",
            summaryValue: nil
        ) {
            let rows = rankedNetworkProcesses(monitor.networkProcesses)
            if rows.isEmpty {
                Text(monitor.networkProcessesAreLive ? "暂无数据" : "更新中…")
                    .font(DetailCardStyle.secondaryFont)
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
        HStack(spacing: 6) {
            Text("进程")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("PID")
                .frame(width: 40, alignment: .trailing)
            Text("下载")
                .frame(width: 64, alignment: .trailing)
            Text("上传")
                .frame(width: 64, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
    }

    private func networkProcessRow(
        _ process: NetworkProcessUsage,
        isAlternate: Bool
    ) -> some View {
        HStack(spacing: 6) {
            Text(process.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(process.pid)")
                .frame(width: 40, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(ByteFormatting.rate(process.downloadBytesPerSecond))
                .frame(width: 64, alignment: .trailing)
            Text(ByteFormatting.rate(process.uploadBytesPerSecond))
                .frame(width: 64, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            isAlternate ? GlassPalette.zebraRowFill(for: colorScheme) : Color.clear,
            in: RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
        )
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
            .font(DetailCardStyle.secondaryFont)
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

    private func rankedNetworkProcesses(
        _ processes: [NetworkProcessUsage]
    ) -> [NetworkProcessUsage] {
        let sorted = processes.sorted { first, second in
            first.downloadBytesPerSecond + first.uploadBytesPerSecond
                > second.downloadBytesPerSecond + second.uploadBytesPerSecond
        }
        return Array(sorted.prefix(10))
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
        .background(GlassPalette.trackFill(for: colorScheme), in: Capsule())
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

/// The empty-state card shown when a metric has no visible cards. The settings
/// UI keeps at least one card visible, so this is a defensive fallback shared
/// with the popover.
struct MetricDetailEmptyCard: View {
    let metric: MonitorMetric
    private let accent: Color? = nil

    var body: some View {
        DetailCardContainer(
            accent: accent,
            title: "\(metric.title) 详情",
            systemImage: metric.symbolName,
            summaryLabel: nil,
            summaryValue: nil
        ) {
            Text("当前未选择显示内容")
                .font(DetailCardStyle.secondaryFont)
                .foregroundStyle(.secondary)
        }
    }
}

/// Shared card chrome of the metric popovers.
struct DetailCardContainer<Content: View>: View {
    let accent: Color?
    let title: String
    let systemImage: String
    let summaryLabel: String?
    let summaryValue: String?
    private let content: Content

    init(
        accent: Color?,
        title: String,
        systemImage: String,
        summaryLabel: String?,
        summaryValue: String?,
        @ViewBuilder content: () -> Content
    ) {
        self.accent = accent
        self.title = title
        self.systemImage = systemImage
        self.summaryLabel = summaryLabel
        self.summaryValue = summaryValue
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent ?? .secondary)
                    .frame(width: 15, alignment: .leading)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                if let summaryLabel {
                    Text(summaryLabel)
                        .font(DetailCardStyle.secondaryFont)
                        .foregroundStyle(.secondary)
                }
                if let summaryValue {
                    Text(summaryValue)
                        .font(DetailCardStyle.valueFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            content
        }
        .padding(DetailCardStyle.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCardBackground(accent: accent)
    }
}

private enum DetailCardStyle {
    static let padding: CGFloat = 12
    static let secondaryFont = Font.system(size: 11, weight: .regular)
    static let valueFont = Font.system(size: 13, weight: .semibold).monospacedDigit()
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
