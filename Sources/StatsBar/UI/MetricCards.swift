import Charts
import SwiftUI

enum HistoryCardMetric: Equatable {
    case cpu
    case gpu
    case memory
    case disk
    case network

    var title: String {
        switch self {
        case .cpu:
            return "CPU"
        case .gpu:
            return "GPU"
        case .memory:
            return "内存"
        case .disk:
            return "硬盘"
        case .network:
            return "网络"
        }
    }

    var symbolName: String {
        switch self {
        case .cpu:
            return "cpu"
        case .gpu:
            return "cpu.fill"
        case .memory:
            return "memorychip"
        case .disk:
            return "internaldrive"
        case .network:
            return "network"
        }
    }
}

/// The same live cards in the dashboard and detail popovers; nil width fills the parent.
struct HardwareMetricCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var monitor: SystemMonitor
    let metric: HistoryCardMetric
    var width: CGFloat? = DashboardLayout.cardWidth
    var isHovered: Bool = false
    var showsNavigationHint: Bool = false
    @State private var pressureBand: MemoryPressureBand = .normal

    var body: some View {
        Group {
            switch metric {
            case .cpu: cpuCard
            case .gpu: gpuCard
            case .memory: memoryCard
            case .disk: diskCard
            case .network: networkCard
            }
        }
        .onAppear { updatePressureBand() }
        .onReceive(monitor.$metrics) { _ in
            if metric == .memory { updatePressureBand() }
        }
    }

    private var cpuCard: some View {
        let cpu = monitor.metrics.cpu
        let primary = primaryParts(
            cpu.map { ByteFormatting.percentage($0.total) }
        )

        let accent = GlassPalette.cpuAccent(for: colorScheme)
        return DashboardMetricCard(
            title: "CPU",
            symbolName: "cpu",
            accent: accent,
            width: width,
            isHovered: isHovered,
            showsNavigationHint: showsNavigationHint,
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .cpu,
                    title: "CPU",
                    color: accent,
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

        let accent = GlassPalette.gpuAccent(for: colorScheme)
        return DashboardMetricCard(
            title: "GPU",
            symbolName: "cpu.fill",
            accent: accent,
            width: width,
            isHovered: isHovered,
            showsNavigationHint: showsNavigationHint,
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .gpu,
                    title: "GPU",
                    color: accent,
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

        let accent = GlassPalette.memoryAccent(for: colorScheme)
        return DashboardMetricCard(
            title: "内存",
            symbolName: "memorychip",
            accent: accent,
            width: width,
            isHovered: isHovered,
            showsNavigationHint: showsNavigationHint,
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .memoryPressure,
                    title: "内存压力",
                    color: accent,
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

        let accent = GlassPalette.diskAccent(for: colorScheme)
        return DashboardMetricCard(
            title: "硬盘",
            symbolName: "internaldrive",
            accent: accent,
            width: width,
            isHovered: isHovered,
            showsNavigationHint: showsNavigationHint,
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .diskRead,
                    title: "读",
                    color: accent,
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

        let accent = GlassPalette.networkAccent(for: colorScheme)
        return DashboardMetricCard(
            title: "网络",
            symbolName: "network",
            accent: accent,
            width: width,
            isHovered: isHovered,
            showsNavigationHint: showsNavigationHint,
            sparkline: sparklineConfiguration(
                for: HistorySeriesDescriptor(
                    metric: .networkDown,
                    title: "下载",
                    color: accent,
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

/// Fixed per-metric accent colors used by the dashboard cards.
enum DashboardTheme {
    static let cpu = Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)
    static let gpu = Color(red: 191 / 255, green: 90 / 255, blue: 242 / 255)
    static let memory = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
    static let disk = Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
    static let network = Color(red: 100 / 255, green: 210 / 255, blue: 255 / 255)
    static let tokens = Color(red: 255 / 255, green: 214 / 255, blue: 10 / 255)
}

/// Fixed metric card geometry: across all window widths the cards keep this
/// size and only the column count changes.
enum DashboardLayout {
    static let cardWidth: CGFloat = 290
    static let cardHeight: CGFloat = 200
    static let spacing: CGFloat = 16
}

struct DashboardSparklineConfiguration {
    let historyStore: HistoryStore
    let metrics: SystemMetrics
    let descriptor: HistorySeriesDescriptor
}

struct DashboardMetricCard<Content: View, Footer: View>: View {
    let title: String
    let symbolName: String
    let accent: Color
    let width: CGFloat?
    let isHovered: Bool
    let showsNavigationHint: Bool
    private let content: Content
    private let footer: Footer

    init(
        title: String,
        symbolName: String,
        accent: Color,
        width: CGFloat? = DashboardLayout.cardWidth,
        isHovered: Bool = false,
        showsNavigationHint: Bool = false,
        sparkline: DashboardSparklineConfiguration,
        @ViewBuilder content: () -> Content
    ) where Footer == DashboardSparklineView {
        self.title = title
        self.symbolName = symbolName
        self.accent = accent
        self.width = width
        self.isHovered = isHovered
        self.showsNavigationHint = showsNavigationHint
        self.content = content()
        self.footer = DashboardSparklineView(configuration: sparkline)
    }

    init(
        title: String,
        symbolName: String,
        accent: Color,
        width: CGFloat? = DashboardLayout.cardWidth,
        isHovered: Bool = false,
        showsNavigationHint: Bool = false,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.symbolName = symbolName
        self.accent = accent
        self.width = width
        self.isHovered = isHovered
        self.showsNavigationHint = showsNavigationHint
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            content
                .fixedSize(horizontal: false, vertical: true)
            footer
                .frame(maxWidth: .infinity, maxHeight: 60)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(13)
        .frame(
            width: width,
            height: DashboardLayout.cardHeight,
            alignment: .topLeading
        )
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .crystallineCard(
            accent: accent,
            cornerRadius: GlassRadius.card,
            showsTopGlow: true,
            isHovered: isHovered
        )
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
            if showsNavigationHint {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? accent : Color.secondary.opacity(0.45))
                    .offset(x: isHovered ? 1 : 0)
                    .animation(.easeOut(duration: 0.16), value: isHovered)
            }
        }
        .lineLimit(1)
    }
}

/// The card headline: 30pt bold number with a small unit. Number and unit
/// share one Text so a narrow card scales the whole headline instead of
/// truncating the digits.
struct DashboardValueText: View {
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

struct DashboardDetailRow: View {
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
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .animatedNumber(value)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let suffix {
                Text(suffix)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .animatedNumber(suffix)
                    .lineLimit(1)
            }
        }
    }
}

/// Mini area chart for a metric card. Always shows the last ten minutes of the
/// metric in both surfaces, and reuses
/// the shared history series loader, including the 1 second sampling beat.
/// Hovering shows a vertical rule plus a floating tooltip, mirroring the
/// popover history cards.
struct DashboardSparklineView: View {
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
        .padding(7)
        .liquidGlassTooltip()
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


extension View {
    func dashboardCardBackground(accent: Color? = nil) -> some View {
        crystallineCard(
            accent: accent,
            cornerRadius: GlassRadius.card,
            showsTopGlow: accent != nil
        )
    }
}
