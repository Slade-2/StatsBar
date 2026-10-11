import Charts
import Darwin
import SwiftUI

/// The settings window's dashboard tab: system information and the live
/// metric cards with their sparklines. The card views (and therefore the
/// sparkline Charts) only exist while this view is on screen.
struct DashboardView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore

    @State private var info: SystemHardwareInfo?
    @State private var pressureBand: MemoryPressureBand = .normal

    /// Fixed-size cards: the number of columns follows the available width and
    /// extra cards wrap onto the next row, cards themselves never stretch.
    private static let metricColumns = [
        GridItem(
            .adaptive(
                minimum: DashboardLayout.cardWidth,
                maximum: DashboardLayout.cardWidth
            ),
            spacing: DashboardLayout.spacing,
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            title
            systemInfoCard
            metricSection
        }
        .onAppear {
            if info == nil {
                info = SystemHardwareInfo.current()
            }
            updatePressureBand()
            if settingsStore.settings.tokenUsageEnabled {
                tokenUsage.scanNow()
            }
        }
        .onReceive(monitor.$metrics) { _ in
            updatePressureBand()
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("仪表盘")
                .font(.system(size: 22, weight: .semibold))
            Text("一屏查看硬件状态与实时指标")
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
            LazyVGrid(
                columns: Self.metricColumns,
                alignment: .leading,
                spacing: DashboardLayout.spacing
            ) {
                cpuCard
                gpuCard
                memoryCard
                diskCard
                networkCard
                if settingsStore.settings.tokenUsageEnabled {
                    DashboardTokensCard(snapshot: tokenUsage.snapshot)
                }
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
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .cpu,
                    title: "CPU",
                    color: DashboardTheme.cpu,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: cpu.map { $0.total * 100 }
                )
            )
        ) {
            VStack(alignment: .leading, spacing: 6) {
                DashboardValueText(value: primary.value, unit: primary.unit)
                DashboardDetailRow(
                    label: "温度",
                    value: ByteFormatting.temperature(
                        monitor.metrics.sensors?.temperatureCelsius
                    )
                )
            }
        }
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
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .gpu,
                    title: "GPU",
                    color: DashboardTheme.gpu,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: gpu?.usage.map { $0 * 100 }
                )
            )
        ) {
            VStack(alignment: .leading, spacing: 6) {
                DashboardValueText(value: primary.value, unit: primary.unit)
                VStack(alignment: .leading, spacing: 4) {
                    DashboardDetailRow(
                        label: "温度",
                        value: ByteFormatting.temperature(gpu?.temperatureCelsius)
                    )
                    DashboardDetailRow(
                        label: "频率",
                        value: ByteFormatting.frequency(gpu?.frequencyMHz)
                    )
                }
            }
        }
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
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .memoryPressure,
                    title: "内存压力",
                    color: DashboardTheme.memory,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: memory.map { $0.pressure * 100 }
                )
            )
        ) {
            VStack(alignment: .leading, spacing: 6) {
                DashboardValueText(
                    value: primary.value,
                    unit: primary.unit,
                    color: memory == nil ? .primary : pressureBand.color
                )
                VStack(alignment: .leading, spacing: 4) {
                    DashboardDetailRow(
                        label: "可用",
                        value: memory.map {
                            ByteFormatting.gigabytes($0.availableBytes)
                        } ?? "--"
                    )
                    DashboardDetailRow(
                        label: "已用",
                        value: memory.map {
                            ByteFormatting.gigabytes($0.usedBytes)
                        } ?? "--"
                    )
                }
            }
        }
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
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .diskRead,
                    title: "读",
                    color: DashboardTheme.disk,
                    formatter: .rate,
                    showsDot: false,
                    currentValue: disk?.readBytesPerSecond
                )
            )
        ) {
            VStack(alignment: .leading, spacing: 6) {
                DashboardValueText(value: primary.value, unit: primary.unit)
                VStack(alignment: .leading, spacing: 4) {
                    DashboardDetailRow(
                        label: "可用容量",
                        value: disk.map {
                            ByteFormatting.bytes($0.availableBytes)
                        } ?? "--"
                    )
                    DashboardDetailRow(
                        label: "读速率",
                        value: disk.map {
                            ByteFormatting.rate($0.readBytesPerSecond)
                        } ?? "--"
                    )
                    DashboardDetailRow(
                        label: "写速率",
                        value: disk.map {
                            ByteFormatting.rate($0.writtenBytesPerSecond)
                        } ?? "--"
                    )
                }
            }
        }
    }

    private var networkCard: some View {
        let network = monitor.metrics.network
        let download = primaryParts(
            network.map { ByteFormatting.rate($0.downloadBytesPerSecond) }
        )
        let upload = primaryParts(
            network.map { ByteFormatting.rate($0.uploadBytesPerSecond) }
        )

        return DashboardMetricCard(
            title: "网络",
            symbolName: "network",
            accent: DashboardTheme.network,
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .networkDown,
                    title: "下载",
                    color: DashboardTheme.network,
                    formatter: .rate,
                    showsDot: false,
                    currentValue: network?.downloadBytesPerSecond
                )
            )
        ) {
            HStack(alignment: .top, spacing: 16) {
                networkRateColumn(title: "下载 ↓", value: download)
                networkRateColumn(title: "上传 ↑", value: upload)
            }
        }
    }

    /// Download and upload share the headline styling so neither reads as a
    /// secondary row.
    private func networkRateColumn(
        title: String,
        value: (value: String, unit: String)
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            DashboardValueText(value: value.value, unit: value.unit)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    private func sparklineConfiguration(
        for descriptor: HistorySeriesDescriptor
    ) -> DashboardSparklineConfiguration {
        DashboardSparklineConfiguration(
            historyStore: monitor.historyStore,
            metrics: monitor.metrics,
            descriptor: descriptor
        )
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

/// Dashboard card for the Tokens feature: today's total across all groups
/// (DeepSeek + ChatGPT + 其他), the per-group split with the ChatGPT quota remainder,
/// the estimated cost and the 14-day stacked bars. Rendered only while
/// `tokenUsageEnabled` is on.
struct DashboardTokensCard: View {
    let snapshot: TokenUsageSnapshot

    var body: some View {
        let today = snapshot.today
        let parts = TokenFormatting.tokensParts(today.total.counts.total)
        let deepseek = today.totals(for: .deepseek).counts
        let gpt = today.totals(for: .gpt).counts
        let other = today.totals(for: .other).counts
        let gptQuotaSuffix = snapshot.rateLimit?.primary.map { primary in
            "额度剩 \(TokenFormatting.usedPercent(100 - min(max(primary.usedPercent, 0), 100)))"
        }
        let costText = today.total.estimatedCost.map { "≈ " + TokenFormatting.cost($0) } ?? "—"

        DashboardMetricCard(
            title: "Tokens",
            symbolName: "chart.bar.fill",
            accent: DashboardTheme.tokens,
            content: {
                VStack(alignment: .leading, spacing: 5) {
                    DashboardValueText(value: parts.value, unit: parts.unit)
                    VStack(alignment: .leading, spacing: 4) {
                        DashboardDetailRow(
                            label: "DeepSeek",
                            value: TokenFormatting.tokens(deepseek.total)
                        )
                        DashboardDetailRow(
                            label: "ChatGPT",
                            value: TokenFormatting.tokens(gpt.total),
                            suffix: gptQuotaSuffix
                        )
                        if other.total > 0 {
                            DashboardDetailRow(
                                label: "其他",
                                value: TokenFormatting.tokens(other.total)
                            )
                        }
                        DashboardDetailRow(label: "费用估算", value: costText)
                    }
                }
            },
            footer: {
                TokensMiniBarChart(days: snapshot.days14)
            }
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
    static let tokens = Color(red: 255 / 255, green: 214 / 255, blue: 10 / 255)
}

/// Fixed metric card geometry: across all window widths the cards keep this
/// size and only the column count changes.
private enum DashboardLayout {
    static let cardWidth: CGFloat = 290
    static let cardHeight: CGFloat = 200
    static let spacing: CGFloat = 16
}

private struct DashboardSparklineConfiguration {
    let historyStore: HistoryStore
    let metrics: SystemMetrics
    let descriptor: HistorySeriesDescriptor
}

private struct DashboardMetricCard<Content: View, Footer: View>: View {
    let title: String
    let symbolName: String
    let accent: Color
    private let content: Content
    private let footer: Footer

    init(
        title: String,
        symbolName: String,
        accent: Color,
        sparkline: DashboardSparklineConfiguration,
        @ViewBuilder content: () -> Content
    ) where Footer == DashboardSparklineView {
        self.title = title
        self.symbolName = symbolName
        self.accent = accent
        self.content = content()
        self.footer = DashboardSparklineView(configuration: sparkline)
    }

    init(
        title: String,
        symbolName: String,
        accent: Color,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.symbolName = symbolName
        self.accent = accent
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            content
            footer
                .frame(maxWidth: .infinity, maxHeight: 60)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(12)
        .frame(
            width: DashboardLayout.cardWidth,
            height: DashboardLayout.cardHeight,
            alignment: .topLeading
        )
        .dashboardCardBackground(accent: accent)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 16, alignment: .leading)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }
}

/// The card headline: 40pt bold number with a small unit. Number and unit
/// share one Text so a narrow card scales the whole headline instead of
/// truncating the digits.
private struct DashboardValueText: View {
    let value: String
    var unit: String = ""
    var color: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            headline
                .animatedNumber(value + unit)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.45)
    }

    private var headline: Text {
        var text = Text(value)
            .font(.system(size: 30, weight: .bold).monospacedDigit())
            .foregroundStyle(color)

        if !unit.isEmpty {
            text = text
                + Text(" " + unit)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.secondary)
        }

        return text
    }
}

private struct DashboardDetailRow: View {
    let label: String
    let value: String
    var suffix: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(value)
                .animatedNumber(value)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let suffix {
                Text(suffix)
                    .animatedNumber(suffix)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Mini area chart for a metric card. Always shows the last ten minutes of the
/// metric (the popover charts keep following the global time range) and reuses
/// the shared history series loader, including the 1 second sampling beat.
/// Hovering shows a vertical rule plus a floating tooltip, mirroring the
/// popover history cards.
private struct DashboardSparklineView: View {
    let configuration: DashboardSparklineConfiguration

    @State private var series: [HistoryChartSeries] = []
    @State private var hoveredPoint: DashboardSparklineHover?

    private static let timeRange = HistoryTimeRange.tenMinutes
    private static let maximumPoints = 240
    private static let tooltipWidth: CGFloat = 104

    var body: some View {
        chart
            .onAppear {
                loadSeries()
            }
            .onReceive(configuration.historyStore.$revision.dropFirst()) { _ in
                appendLiveSample()
            }
    }

    private var chart: some View {
        Chart {
            hoverMarks
            areaMarks
            lineMarks
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: 0...yUpperBound)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                hoverOverlay(proxy: proxy, geometry: geometry)
            }
        }
    }

    @ChartContentBuilder
    private var hoverMarks: some ChartContent {
        if let hoveredPoint {
            RuleMark(x: .value("时间", hoveredPoint.timestamp))
                .foregroundStyle(Color.secondary.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

            PointMark(
                x: .value("时间", hoveredPoint.timestamp),
                y: .value("数值", hoveredPoint.value)
            )
            .foregroundStyle(configuration.descriptor.color)
            .symbolSize(30)
        }
    }

    @ChartContentBuilder
    private var areaMarks: some ChartContent {
        ForEach(renderedSeries) { item in
            ForEach(item.points) { point in
                AreaMark(
                    x: .value("时间", point.timestamp),
                    y: .value("数值", point.value),
                    series: .value("区间", seriesID(of: point, in: item))
                )
                .foregroundStyle(areaGradient(for: item))
                .interpolationMethod(.catmullRom)
            }
        }
    }

    @ChartContentBuilder
    private var lineMarks: some ChartContent {
        ForEach(renderedSeries) { item in
            ForEach(item.points) { point in
                LineMark(
                    x: .value("时间", point.timestamp),
                    y: .value("数值", point.value),
                    series: .value("区间", seriesID(of: point, in: item))
                )
                .foregroundStyle(item.color)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .interpolationMethod(.catmullRom)
            }
        }
    }

    private func seriesID(
        of point: HistoryChartPoint,
        in item: HistoryChartSeries
    ) -> String {
        "\(item.metric.rawValue)-\(point.segment)"
    }

    private func areaGradient(for item: HistoryChartSeries) -> LinearGradient {
        LinearGradient(
            colors: [
                item.color.opacity(0.28),
                item.color.opacity(0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    @ViewBuilder
    private func hoverOverlay(
        proxy: ChartProxy,
        geometry: GeometryProxy
    ) -> some View {
        if let plotFrameAnchor = proxy.plotFrame {
            let plotFrame = geometry[plotFrameAnchor]

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard plotFrame.contains(location),
                                  let date = proxy.value(
                                      atX: location.x - plotFrame.minX,
                                      as: Date.self
                                  ) else {
                                hoveredPoint = nil
                                return
                            }
                            hoveredPoint = nearestPoint(to: date)
                        case .ended:
                            hoveredPoint = nil
                        }
                    }

                if let hoveredPoint {
                    tooltip(hoveredPoint)
                        .frame(width: Self.tooltipWidth, alignment: .leading)
                        .allowsHitTesting(false)
                        .offset(
                            x: tooltipOffsetX(
                                for: hoveredPoint,
                                proxy: proxy,
                                plotFrame: plotFrame
                            ),
                            y: 4
                        )
                }
            }
        }
    }

    private func tooltip(_ point: DashboardSparklineHover) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Self.timeFormatter.string(from: point.timestamp))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            Text(configuration.descriptor.formatter.string(from: point.value))
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
        }
        .padding(6)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
    }

    private func nearestPoint(to targetDate: Date) -> DashboardSparklineHover? {
        guard let points = renderedSeries.first?.points,
              let point = points.min(by: {
                  abs($0.timestamp.timeIntervalSince(targetDate))
                      < abs($1.timestamp.timeIntervalSince(targetDate))
              }) else {
            return nil
        }

        return DashboardSparklineHover(
            timestamp: point.timestamp,
            value: point.value
        )
    }

    /// Keeps the tooltip inside the plot area, which is inside the card.
    private func tooltipOffsetX(
        for point: DashboardSparklineHover,
        proxy: ChartProxy,
        plotFrame: CGRect
    ) -> CGFloat {
        let pointX = plotFrame.minX
            + (proxy.position(forX: point.timestamp) ?? plotFrame.width / 2)
        let minimumX = plotFrame.minX
        let maximumX = max(plotFrame.maxX - Self.tooltipWidth, minimumX)
        return min(
            max(pointX - Self.tooltipWidth / 2, minimumX),
            maximumX
        )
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
        Self.timeRange.startDate(from: configuration.metrics.sampledAt)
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
        hoveredPoint = nil
        series = HistorySeriesLoader.load(
            descriptors: [configuration.descriptor],
            historyStore: configuration.historyStore,
            timeRange: Self.timeRange
        )
        appendLiveSample()
    }

    private func appendLiveSample() {
        series = HistorySeriesLoader.appendLiveSample(
            to: series,
            descriptors: [configuration.descriptor],
            metrics: configuration.metrics,
            timeRange: Self.timeRange
        )
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

private struct DashboardSparklineHover {
    let timestamp: Date
    let value: Double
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
