import Charts
import Darwin
import SwiftUI

/// The settings window's dashboard tab: system information, live metrics and
/// the history charts. The history cards are only created while this view is
/// on screen, matching the popovers' on-demand Charts usage.
struct DashboardView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var settingsStore: SettingsStore

    @State private var info: SystemHardwareInfo?
    @State private var pressureBand: MemoryPressureBand = .normal

    private static let metricColumns = [
        GridItem(
            .adaptive(minimum: 148, maximum: .infinity),
            spacing: 12,
            alignment: .top
        )
    ]
    private static let infoColumns: [GridItem] = (0..<5).map { index in
        GridItem(
            .flexible(),
            spacing: index == 4 ? 0 : 16,
            alignment: .leading
        )
    }
    private static let historyMetrics: [HistoryCardMetric] = [
        .cpu,
        .gpu,
        .memory,
        .disk,
        .network
    ]
    private static let historyColumns = [
        GridItem(.flexible(), spacing: 12, alignment: .top),
        GridItem(.flexible(), spacing: 12, alignment: .top)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            title
            systemInfoCard
            metricSection
            historySection
        }
        .onAppear {
            if info == nil {
                info = SystemHardwareInfo.current()
            }
            updatePressureBand()
        }
        .onReceive(monitor.$metrics) { _ in
            updatePressureBand()
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("仪表盘")
                .font(.system(size: 22, weight: .semibold))
            Text("一屏查看硬件状态与历史曲线")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var systemInfoCard: some View {
        LazyVGrid(
            columns: Self.infoColumns,
            alignment: .leading,
            spacing: 12
        ) {
            infoItem(label: "设备型号", value: info?.model ?? "--")
            infoItem(label: "芯片", value: info?.chip ?? "--")
            infoItem(
                label: "内存",
                value: info.map { ByteFormatting.bytes($0.memoryBytes) } ?? "--"
            )
            infoItem(label: "系统版本", value: info?.macOSVersion ?? "--")
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                infoItem(
                    label: "运行时长",
                    value: SystemHardwareInfo.uptimeText(
                        ProcessInfo.processInfo.systemUptime
                    )
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCardBackground()
    }

    private func infoItem(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.middle)
                .help(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metricSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("实时指标")
            LazyVGrid(columns: Self.metricColumns, alignment: .leading, spacing: 12) {
                cpuCard
                gpuCard
                memoryCard
                diskCard
                networkCard
            }
        }
    }

    private var cpuCard: some View {
        let cpu = monitor.metrics.cpu
        let primary = primaryParts(
            cpu.map { ByteFormatting.percentage($0.total) }
        )

        return DashboardMetricCard(
            title: "CPU",
            symbolName: "cpu",
            accent: DashboardTheme.cpu,
            primaryValue: primary.value,
            primaryUnit: primary.unit,
            details: [
                .init(
                    label: "温度",
                    value: ByteFormatting.temperature(
                        monitor.metrics.sensors?.temperatureCelsius
                    )
                ),
                .init(
                    label: "P 集群频率",
                    value: ByteFormatting.frequency(
                        monitor.metrics.cpuPClusterFrequencyMHz
                    )
                ),
                .init(
                    label: "User",
                    value: cpu.map { ByteFormatting.percentage($0.user) } ?? "--"
                ),
                .init(
                    label: "System",
                    value: cpu.map { ByteFormatting.percentage($0.system) } ?? "--"
                )
            ],
            sparkline: DashboardSparklineConfiguration(
                historyStore: monitor.historyStore,
                metrics: monitor.metrics,
                descriptor: HistorySeriesDescriptor(
                    metric: .cpu,
                    title: "CPU",
                    color: DashboardTheme.cpu,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: cpu.map { $0.total * 100 }
                ),
                timeRange: settingsStore.settings.historyTimeRange
            )
        )
    }

    private var gpuCard: some View {
        let gpu = monitor.metrics.gpu
        let primary = primaryParts(
            gpu?.usage.map { ByteFormatting.percentage($0) }
        )

        return DashboardMetricCard(
            title: "GPU",
            symbolName: "cpu.fill",
            accent: DashboardTheme.gpu,
            primaryValue: primary.value,
            primaryUnit: primary.unit,
            details: [
                .init(
                    label: "温度",
                    value: ByteFormatting.temperature(gpu?.temperatureCelsius)
                ),
                .init(
                    label: "频率",
                    value: ByteFormatting.frequency(gpu?.frequencyMHz)
                )
            ],
            sparkline: DashboardSparklineConfiguration(
                historyStore: monitor.historyStore,
                metrics: monitor.metrics,
                descriptor: HistorySeriesDescriptor(
                    metric: .gpu,
                    title: "GPU",
                    color: DashboardTheme.gpu,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: gpu?.usage.map { $0 * 100 }
                ),
                timeRange: settingsStore.settings.historyTimeRange
            )
        )
    }

    private var memoryCard: some View {
        let memory = monitor.metrics.memory
        let primary = primaryParts(
            memory.map { ByteFormatting.percentage($0.pressure) }
        )

        return DashboardMetricCard(
            title: "内存",
            symbolName: "memorychip",
            accent: DashboardTheme.memory,
            primaryValue: primary.value,
            primaryUnit: primary.unit,
            primaryColor: memory == nil ? .primary : pressureBand.color,
            details: [
                .init(
                    label: "可用",
                    value: memory.map {
                        ByteFormatting.gigabytes($0.availableBytes)
                    } ?? "--"
                ),
                .init(
                    label: "已用",
                    value: memory.map {
                        ByteFormatting.gigabytes($0.usedBytes)
                    } ?? "--"
                )
            ],
            sparkline: DashboardSparklineConfiguration(
                historyStore: monitor.historyStore,
                metrics: monitor.metrics,
                descriptor: HistorySeriesDescriptor(
                    metric: .memoryPressure,
                    title: "内存压力",
                    color: DashboardTheme.memory,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: memory.map { $0.pressure * 100 }
                ),
                timeRange: settingsStore.settings.historyTimeRange
            )
        )
    }

    private var diskCard: some View {
        let disk = monitor.metrics.disk
        let primary = primaryParts(
            disk.map { ByteFormatting.percentage($0.usage) }
        )

        return DashboardMetricCard(
            title: "硬盘",
            symbolName: "internaldrive",
            accent: DashboardTheme.disk,
            primaryValue: primary.value,
            primaryUnit: primary.unit,
            details: [
                .init(
                    label: "可用容量",
                    value: disk.map {
                        ByteFormatting.bytes($0.availableBytes)
                    } ?? "--"
                ),
                .init(
                    label: "读速率",
                    value: disk.map {
                        ByteFormatting.rate($0.readBytesPerSecond)
                    } ?? "--"
                ),
                .init(
                    label: "写速率",
                    value: disk.map {
                        ByteFormatting.rate($0.writtenBytesPerSecond)
                    } ?? "--"
                )
            ],
            sparkline: DashboardSparklineConfiguration(
                historyStore: monitor.historyStore,
                metrics: monitor.metrics,
                descriptor: HistorySeriesDescriptor(
                    metric: .diskRead,
                    title: "读",
                    color: DashboardTheme.disk,
                    formatter: .rate,
                    showsDot: false,
                    currentValue: disk?.readBytesPerSecond
                ),
                timeRange: settingsStore.settings.historyTimeRange
            )
        )
    }

    private var networkCard: some View {
        let network = monitor.metrics.network
        let primary = primaryParts(
            network.map { ByteFormatting.rate($0.downloadBytesPerSecond) }
        )

        return DashboardMetricCard(
            title: "网络",
            symbolName: "network",
            accent: DashboardTheme.network,
            primaryValue: primary.value,
            primaryUnit: primary.unit,
            leadingSymbol: "↓",
            details: [
                .init(
                    label: "上传 ↑",
                    value: network.map {
                        ByteFormatting.rate($0.uploadBytesPerSecond)
                    } ?? "--"
                )
            ],
            sparkline: DashboardSparklineConfiguration(
                historyStore: monitor.historyStore,
                metrics: monitor.metrics,
                descriptor: HistorySeriesDescriptor(
                    metric: .networkDown,
                    title: "下载",
                    color: DashboardTheme.network,
                    formatter: .rate,
                    showsDot: false,
                    currentValue: network?.downloadBytesPerSecond
                ),
                timeRange: settingsStore.settings.historyTimeRange
            )
        )
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("历史曲线")
            LazyVGrid(columns: Self.historyColumns, alignment: .leading, spacing: 12) {
                ForEach(Self.historyMetrics, id: \.title) { metric in
                    HistoryOverviewCard(
                        historyStore: monitor.historyStore,
                        metrics: monitor.metrics,
                        metric: metric,
                        timeRange: settingsStore.settings.historyTimeRange
                    )
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    /// Splits a formatted headline ("23%", "1.24 MB/s") so the unit can be
    /// rendered smaller than the number.
    private func primaryParts(_ formatted: String?) -> (value: String, unit: String) {
        guard let formatted else { return ("--", "") }

        if let spaceIndex = formatted.lastIndex(of: " ") {
            return (
                String(formatted[..<spaceIndex]),
                String(formatted[formatted.index(after: spaceIndex)...])
            )
        }
        if formatted.hasSuffix("%"), formatted.count > 1 {
            return (String(formatted.dropLast()), "%")
        }
        return (formatted, "")
    }

    private func updatePressureBand() {
        guard let memory = monitor.metrics.memory else { return }
        pressureBand.update(
            pressure: memory.pressure,
            kernelLevel: memory.kernelPressureLevel
        )
    }
}

/// Fixed per-metric accent colors used by the dashboard cards.
private enum DashboardTheme {
    static let cpu = Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)
    static let gpu = Color(red: 191 / 255, green: 90 / 255, blue: 242 / 255)
    static let memory = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
    static let disk = Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
    static let network = Color(red: 100 / 255, green: 210 / 255, blue: 255 / 255)
}

private struct DashboardSparklineConfiguration {
    let historyStore: HistoryStore
    let metrics: SystemMetrics
    let descriptor: HistorySeriesDescriptor
    let timeRange: HistoryTimeRange
}

private struct DashboardMetricCard: View {
    struct Detail: Identifiable {
        let label: String
        let value: String

        var id: String { label }
    }

    let title: String
    let symbolName: String
    let accent: Color
    let primaryValue: String
    var primaryUnit: String = ""
    var primaryColor: Color = .primary
    var leadingSymbol: String?
    let details: [Detail]
    let sparkline: DashboardSparklineConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            primaryRow
            detailRows
            Spacer(minLength: 8)
            DashboardSparklineView(configuration: sparkline)
                .frame(height: 32)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 204, alignment: .topLeading)
        .dashboardCardBackground(accent: accent)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 15, alignment: .leading)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    private var primaryRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let leadingSymbol {
                Text(leadingSymbol)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(primaryValue)
                .font(.system(size: 32, weight: .bold).monospacedDigit())
                .foregroundStyle(primaryColor)
            if !primaryUnit.isEmpty {
                Text(primaryUnit)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var detailRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(details) { detail in
                HStack(spacing: 6) {
                    Text(detail.label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(detail.value)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
        }
    }
}

/// Mini area chart for a metric card. Reuses the shared history series loader
/// so the sparkline follows the global time range and the 1 second sampling
/// beat of the history cards; it draws a line plus gradient fill only.
private struct DashboardSparklineView: View {
    let configuration: DashboardSparklineConfiguration

    @State private var series: [HistoryChartSeries] = []

    private static let maximumPoints = 160

    var body: some View {
        Chart {
            ForEach(renderedSeries) { item in
                ForEach(item.points) { point in
                    AreaMark(
                        x: .value("时间", point.timestamp),
                        y: .value("数值", point.value),
                        series: .value(
                            "区间",
                            "\(item.metric.rawValue)-\(point.segment)"
                        )
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                item.color.opacity(0.28),
                                item.color.opacity(0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }
            }

            ForEach(renderedSeries) { item in
                ForEach(item.points) { point in
                    LineMark(
                        x: .value("时间", point.timestamp),
                        y: .value("数值", point.value),
                        series: .value(
                            "区间",
                            "\(item.metric.rawValue)-\(point.segment)"
                        )
                    )
                    .foregroundStyle(item.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .interpolationMethod(.catmullRom)
                }
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: 0...yUpperBound)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .onAppear {
            loadSeries()
        }
        .onReceive(configuration.historyStore.$revision.dropFirst()) { _ in
            appendLiveSample()
        }
        .onChange(of: configuration.timeRange) { _, _ in
            loadSeries()
        }
    }

    private var renderedSeries: [HistoryChartSeries] {
        series.map { item in
            HistoryChartSeries(
                metric: item.metric,
                title: item.title,
                color: item.color,
                formatter: item.formatter,
                showsDot: item.showsDot,
                points: HistorySeriesLoader.downsample(
                    item.points,
                    maximumPoints: Self.maximumPoints
                )
            )
        }
    }

    private var xDomain: ClosedRange<Date> {
        configuration.timeRange.startDate(from: configuration.metrics.sampledAt)
            ... configuration.metrics.sampledAt
    }

    private var yUpperBound: Double {
        switch configuration.descriptor.formatter {
        case .percentage:
            return 100
        case .rate:
            let maximum = series
                .flatMap(\.points)
                .map(\.value)
                .max() ?? 0
            return HistorySeriesLoader.niceUpperBound(
                max(maximum * 1.2, 1_024)
            )
        }
    }

    private func loadSeries() {
        series = HistorySeriesLoader.load(
            descriptors: [configuration.descriptor],
            historyStore: configuration.historyStore,
            timeRange: configuration.timeRange
        )
        appendLiveSample()
    }

    private func appendLiveSample() {
        series = HistorySeriesLoader.appendLiveSample(
            to: series,
            descriptors: [configuration.descriptor],
            metrics: configuration.metrics,
            timeRange: configuration.timeRange
        )
    }
}

private struct SystemHardwareInfo {
    let model: String
    let chip: String
    let memoryBytes: UInt64
    let macOSVersion: String

    static func current() -> SystemHardwareInfo {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return SystemHardwareInfo(
            model: sysctlString("hw.model") ?? "--",
            chip: sysctlString("machdep.cpu.brand_string") ?? "--",
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            macOSVersion: "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        )
    }

    static func uptimeText(_ uptime: TimeInterval) -> String {
        let totalMinutes = max(Int(uptime) / 60, 0)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)天 \(hours)小时"
        }
        return "\(hours)小时 \(minutes)分钟"
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }

        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let value = String(decoding: bytes, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

private struct DashboardCardBackground: ViewModifier {
    var accent: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return content
            .background {
                shape
                    .fill(Color.white.opacity(0.07))
                    .overlay(alignment: .top) {
                        if let accent {
                            LinearGradient(
                                colors: [
                                    accent.opacity(0.10),
                                    accent.opacity(0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 64)
                        }
                    }
                    .clipShape(shape)
            }
            .overlay {
                shape.stroke(Color.white.opacity(0.09), lineWidth: 0.5)
            }
    }
}

private extension View {
    func dashboardCardBackground(accent: Color? = nil) -> some View {
        modifier(DashboardCardBackground(accent: accent))
    }
}
