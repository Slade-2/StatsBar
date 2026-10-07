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

struct HistoryOverviewCard: View {
    @ObservedObject var historyStore: HistoryStore

    let metrics: SystemMetrics
    let metric: HistoryCardMetric
    let timeRange: HistoryTimeRange

    @State private var series: [HistoryChartSeries] = []
    @State private var hoveredState: HistoryHoverState?
    @State private var pressureBand: MemoryPressureBand = .normal

    private let cardCornerRadius: CGFloat = 10
    private let cardPadding: CGFloat = 12
    private let secondaryFont = Font.system(size: 11, weight: .regular)
    private let primaryValueFont = Font.system(size: 24, weight: .bold).monospacedDigit()

    init(
        historyStore: HistoryStore,
        metrics: SystemMetrics,
        metric: HistoryCardMetric,
        timeRange: HistoryTimeRange
    ) {
        self.historyStore = historyStore
        self.metrics = metrics
        self.metric = metric
        self.timeRange = timeRange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader
            chart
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
        .onAppear {
            updatePressureBand()
            loadHistory(for: timeRange)
            appendLiveSample(for: timeRange)
        }
        .onReceive(historyStore.$revision.dropFirst()) { _ in
            updatePressureBand()
            appendLiveSample(for: timeRange)
        }
        .onChange(of: timeRange) { _, newValue in
            hoveredState = nil
            loadHistory(for: newValue)
            appendLiveSample(for: newValue)
        }
    }

    private var cardHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Label(metric.title, systemImage: metric.symbolName)
                    .font(.system(size: 13, weight: .semibold))

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(primaryValue)
                        .font(primaryValueFont)
                        .foregroundStyle(primaryValueColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    if metric == .cpu {
                        Text(cpuTemperatureText)
                            .font(secondaryFont)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            secondaryRow
        }
    }

    private var secondaryRow: some View {
        HStack(spacing: 10) {
            secondaryContent
            Spacer(minLength: 0)
        }
        .font(secondaryFont)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var cpuTemperatureText: String {
        guard let temperature = metrics.sensors?.temperatureCelsius,
              temperature.isFinite else {
            return "--"
        }
        return "\(Int(temperature.rounded()))℃"
    }

    private var gpuSecondaryText: String {
        "\(ByteFormatting.temperature(metrics.gpu?.temperatureCelsius)) · "
            + ByteFormatting.frequency(metrics.gpu?.frequencyMHz)
    }

    private var chart: some View {
        ZStack {
            Chart {
                if let hoveredState {
                    RuleMark(x: .value("时间", hoveredState.timestamp))
                        .foregroundStyle(Color.secondary.opacity(0.45))
                        .lineStyle(
                            StrokeStyle(
                                lineWidth: 1,
                                dash: [3, 3]
                            )
                        )

                    ForEach(hoveredState.values) { value in
                        PointMark(
                            x: .value("时间", value.timestamp),
                            y: .value("数值", value.plotValue)
                        )
                        .foregroundStyle(value.color)
                        .symbolSize(30)
                    }
                }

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
                                    item.color.opacity(0.35),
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
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)
                    }
                }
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
            .frame(height: 120)

            if !hasChartData {
                Text("暂无数据")
                    .font(secondaryFont)
                    .foregroundStyle(.secondary)
            }
        }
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
                                hoveredState = nil
                                return
                            }
                            hoveredState = nearestHoverState(to: date)
                        case .ended:
                            hoveredState = nil
                        }
                    }

                if let hoveredState {
                    hoveredTooltip(hoveredState)
                        .frame(width: Self.tooltipWidth, alignment: .leading)
                        .allowsHitTesting(false)
                        .offset(
                            x: tooltipOffsetX(
                                for: hoveredState,
                                proxy: proxy,
                                plotFrame: plotFrame
                            ),
                            y: 6
                        )
                }
            }
        }
    }

    private func hoveredTooltip(_ state: HistoryHoverState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(formattedHoverTime(state.timestamp))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)

            ForEach(state.values) { value in
                legendItem(
                    title: value.title,
                    value: value.formattedValue,
                    color: value.color,
                    showsDot: value.showsDot
                )
            }
        }
        .padding(8)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
    }

    @ViewBuilder
    private var secondaryContent: some View {
        switch metric {
        case .cpu:
            HStack(alignment: .top, spacing: 24) {
                cpuUsageColumn(
                    title: "User",
                    value: percentage(metrics.cpu?.user)
                )
                cpuUsageColumn(
                    title: "System",
                    value: percentage(metrics.cpu?.system)
                )
            }
        case .memory:
            legendItem(
                title: "可用",
                value: metrics.memory.map {
                    ByteFormatting.gigabytes($0.availableBytes)
                } ?? "--",
                color: pressureBand.color,
                showsDot: false
            )
        case .gpu:
            Text(gpuSecondaryText)
                .foregroundStyle(.secondary)
        case .disk:
            HStack(spacing: 10) {
                legendItem(
                    title: "读",
                    value: rate(metrics.disk?.readBytesPerSecond),
                    color: .blue,
                    showsDot: true
                )
                legendItem(
                    title: "写",
                    value: rate(metrics.disk?.writtenBytesPerSecond),
                    color: .red,
                    showsDot: true
                )
            }
        case .network:
            HStack(spacing: 10) {
                legendItem(
                    title: "下载",
                    value: rate(metrics.network?.downloadBytesPerSecond),
                    color: .green,
                    showsDot: true
                )
                legendItem(
                    title: "上传",
                    value: rate(metrics.network?.uploadBytesPerSecond),
                    color: .red,
                    showsDot: true
                )
            }
        }
    }

    private func cpuUsageColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    private func legendItem(
        title: String,
        value: String,
        color: Color,
        showsDot: Bool
    ) -> some View {
        HStack(spacing: 3) {
            if showsDot {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    private var primaryValue: String {
        switch metric {
        case .cpu:
            return metrics.cpu.map { ByteFormatting.percentage($0.total) } ?? "--"
        case .gpu:
            return metrics.gpu?.usage.map {
                ByteFormatting.percentage($0)
            } ?? "--"
        case .memory:
            return metrics.memory.map {
                ByteFormatting.percentage($0.pressure)
            } ?? "--"
        case .disk:
            return metrics.disk.map { ByteFormatting.percentage($0.usage) } ?? "--"
        case .network:
            return metrics.network.map {
                ByteFormatting.rate($0.downloadBytesPerSecond)
            } ?? "--"
        }
    }

    private var primaryValueColor: Color {
        metric == .memory ? pressureBand.color : .primary
    }

    private var xDomain: ClosedRange<Date> {
        timeRange.startDate(from: metrics.sampledAt)...metrics.sampledAt
    }

    private var yUpperBound: Double {
        switch metric {
        case .cpu, .gpu, .memory:
            return 100
        case .disk, .network:
            let maximum = series
                .flatMap(\.points)
                .map(\.value)
                .max() ?? 0
            return Self.niceUpperBound(
                max(maximum * 1.2, 1_024)
            )
        }
    }

    private var renderedSeries: [HistoryChartSeries] {
        let maximumPoints = series.count > 1 ? 250 : 500
        return series.map { item in
            let currentColor = descriptors.first(where: {
                $0.metric == item.metric
            })?.color ?? item.color
            return HistoryChartSeries(
                metric: item.metric,
                title: item.title,
                color: currentColor,
                formatter: item.formatter,
                showsDot: item.showsDot,
                points: Self.downsample(item.points, maximumPoints: maximumPoints)
            )
        }
    }

    private var hasChartData: Bool {
        renderedSeries.contains { !$0.points.isEmpty }
    }

    private var gapThreshold: TimeInterval {
        switch timeRange {
        case .tenMinutes, .oneHour:
            return 10
        case .sixHours, .twentyFourHours:
            return 150
        }
    }

    private var descriptors: [HistorySeriesDescriptor] {
        switch metric {
        case .cpu:
            return [
                HistorySeriesDescriptor(
                    metric: .cpu,
                    title: "CPU",
                    color: .blue,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: metrics.cpu.map { $0.total * 100 }
                )
            ]
        case .gpu:
            return [
                HistorySeriesDescriptor(
                    metric: .gpu,
                    title: "GPU",
                    color: .blue,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: metrics.gpu?.usage.map { $0 * 100 }
                )
            ]
        case .memory:
            return [
                HistorySeriesDescriptor(
                    metric: .memoryPressure,
                    title: "内存压力",
                    color: pressureBand.color,
                    formatter: .percentage,
                    showsDot: false,
                    currentValue: metrics.memory.map { $0.pressure * 100 }
                )
            ]
        case .disk:
            return [
                HistorySeriesDescriptor(
                    metric: .diskRead,
                    title: "读",
                    color: .blue,
                    formatter: .rate,
                    showsDot: true,
                    currentValue: metrics.disk?.readBytesPerSecond
                ),
                HistorySeriesDescriptor(
                    metric: .diskWrite,
                    title: "写",
                    color: .red,
                    formatter: .rate,
                    showsDot: true,
                    currentValue: metrics.disk?.writtenBytesPerSecond
                )
            ]
        case .network:
            return [
                HistorySeriesDescriptor(
                    metric: .networkDown,
                    title: "下载",
                    color: .green,
                    formatter: .rate,
                    showsDot: true,
                    currentValue: metrics.network?.downloadBytesPerSecond
                ),
                HistorySeriesDescriptor(
                    metric: .networkUp,
                    title: "上传",
                    color: .red,
                    formatter: .rate,
                    showsDot: true,
                    currentValue: metrics.network?.uploadBytesPerSecond
                )
            ]
        }
    }

    private func loadHistory(for range: HistoryTimeRange) {
        hoveredState = nil
        series = descriptors.map { descriptor in
            let points = historyStore.fetch(
                metric: descriptor.metric,
                timeRange: range
            ).map {
                HistoryChartPoint(
                    timestamp: Date(timeIntervalSince1970: TimeInterval($0.ts)),
                    value: $0.value,
                    segment: 0
                )
            }

            return HistoryChartSeries(
                metric: descriptor.metric,
                title: descriptor.title,
                color: descriptor.color,
                formatter: descriptor.formatter,
                showsDot: descriptor.showsDot,
                points: Self.assignSegments(
                    to: points,
                    gapThreshold: gapThreshold
                )
            )
        }
    }

    private func appendLiveSample(for range: HistoryTimeRange) {
        let timestamp = Int64(metrics.sampledAt.timeIntervalSince1970)
        let cutoff = range.startDate(from: metrics.sampledAt)
        let storedLimit = series.count > 1 ? 2_000 : 4_000
        var updatedSeries = series

        for descriptor in descriptors {
            guard let index = updatedSeries.firstIndex(where: {
                $0.metric == descriptor.metric
            }) else {
                continue
            }

            var points = updatedSeries[index].points
            points.removeAll { $0.timestamp < cutoff }

            if let currentValue = descriptor.currentValue {
                let point = HistoryChartPoint(
                    timestamp: Date(timeIntervalSince1970: TimeInterval(timestamp)),
                    value: currentValue,
                    segment: 0
                )

                if let lastIndex = points.indices.last,
                   points[lastIndex].timestamp == point.timestamp {
                    points[lastIndex] = point
                } else if let lastTimestamp = points.last?.timestamp,
                          lastTimestamp < point.timestamp {
                    points.append(point)
                } else {
                    points.removeAll { $0.timestamp == point.timestamp }
                    points.append(point)
                    points.sort { $0.timestamp < $1.timestamp }
                }
            }

            points = Self.assignSegments(
                to: points,
                gapThreshold: gapThreshold
            )
            if points.count > storedLimit {
                points = Self.downsample(
                    points,
                    maximumPoints: max(storedLimit / 2, 1)
                )
            }
            updatedSeries[index].points = points
        }

        series = updatedSeries
    }

    private func nearestHoverState(to targetDate: Date) -> HistoryHoverState? {
        var nearestTimestamp: Date?
        var nearestDistance = TimeInterval.greatestFiniteMagnitude

        for item in renderedSeries {
            for point in item.points {
                let distance = abs(point.timestamp.timeIntervalSince(targetDate))
                if distance < nearestDistance {
                    nearestDistance = distance
                    nearestTimestamp = point.timestamp
                }
            }
        }

        guard let nearestTimestamp else { return nil }

        let values = renderedSeries.compactMap { item -> HistoryHoverValue? in
            guard let point = item.points.min(by: {
                abs($0.timestamp.timeIntervalSince(nearestTimestamp))
                    < abs($1.timestamp.timeIntervalSince(nearestTimestamp))
            }) else {
                return nil
            }

            return HistoryHoverValue(
                metric: item.metric,
                title: item.title,
                timestamp: point.timestamp,
                plotValue: point.value,
                formattedValue: item.formatter.string(from: point.value),
                color: item.color,
                showsDot: item.showsDot
            )
        }

        return HistoryHoverState(
            timestamp: nearestTimestamp,
            values: values
        )
    }

    private func tooltipOffsetX(
        for state: HistoryHoverState,
        proxy: ChartProxy,
        plotFrame: CGRect
    ) -> CGFloat {
        let pointX = plotFrame.minX
            + (proxy.position(forX: state.timestamp) ?? plotFrame.width / 2)
        let minimumX = plotFrame.minX
        let maximumX = max(plotFrame.maxX - Self.tooltipWidth, minimumX)
        return min(
            max(pointX - Self.tooltipWidth / 2, minimumX),
            maximumX
        )
    }

    private func formattedHoverTime(_ date: Date) -> String {
        switch timeRange {
        case .tenMinutes, .oneHour:
            return Self.secondFormatter.string(from: date)
        case .sixHours:
            return Self.minuteFormatter.string(from: date)
        case .twentyFourHours:
            return Self.dateTimeFormatter.string(from: date)
        }
    }

    private func updatePressureBand() {
        guard metric == .memory,
              let pressure = metrics.memory?.pressure else {
            return
        }

        if let kernelLevel = metrics.memory?.kernelPressureLevel {
            switch kernelLevel {
            case .critical:
                pressureBand = .critical
                return
            case .warning:
                pressureBand = .warning
                return
            case .normal:
                break
            }
        }

        let percentage = pressure * 100
        switch pressureBand {
        case .critical:
            if percentage < 77 {
                pressureBand = percentage >= 60 ? .warning : .normal
            }
        case .warning:
            if percentage >= 80 {
                pressureBand = .critical
            } else if percentage < 57 {
                pressureBand = .normal
            }
        case .normal:
            if percentage >= 80 {
                pressureBand = .critical
            } else if percentage >= 60 {
                pressureBand = .warning
            }
        }
    }

    private func percentage(_ value: Double?) -> String {
        value.map(ByteFormatting.percentage) ?? "--"
    }

    private func rate(_ value: Double?) -> String {
        value.map(ByteFormatting.rate) ?? "--"
    }

    private static func niceUpperBound(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 1 }

        let exponent = floor(log10(value))
        let magnitude = pow(10, exponent)
        let fraction = value / magnitude
        let rounded: Double

        if fraction <= 1 {
            rounded = 1
        } else if fraction <= 2 {
            rounded = 2
        } else if fraction <= 5 {
            rounded = 5
        } else {
            rounded = 10
        }

        return rounded * magnitude
    }

    private static func assignSegments(
        to points: [HistoryChartPoint],
        gapThreshold: TimeInterval
    ) -> [HistoryChartPoint] {
        guard !points.isEmpty else { return [] }

        var result: [HistoryChartPoint] = []
        result.reserveCapacity(points.count)
        var segment = 0
        var previousTimestamp: Date?

        for point in points {
            if let previousTimestamp,
               point.timestamp.timeIntervalSince(previousTimestamp) > gapThreshold {
                segment += 1
            }
            result.append(
                HistoryChartPoint(
                    timestamp: point.timestamp,
                    value: point.value,
                    segment: segment
                )
            )
            previousTimestamp = point.timestamp
        }

        return result
    }

    private static func downsample(
        _ points: [HistoryChartPoint],
        maximumPoints: Int
    ) -> [HistoryChartPoint] {
        guard maximumPoints >= 3,
              points.count > maximumPoints,
              let first = points.first,
              let last = points.last else {
            return points
        }

        var sampled = [first]
        let bucketSize = Double(points.count - 2) / Double(maximumPoints - 2)
        let baseX = first.timestamp.timeIntervalSince1970
        var previousIndex = 0

        for index in 0..<(maximumPoints - 2) {
            let averageStart = Int(floor(Double(index + 1) * bucketSize)) + 1
            let averageEnd = min(
                Int(floor(Double(index + 2) * bucketSize)) + 1,
                points.count
            )

            var averageX = 0.0
            var averageY = 0.0
            let averageCount = max(averageEnd - averageStart, 1)
            for averageIndex in averageStart..<averageEnd {
                averageX += points[averageIndex].timestamp.timeIntervalSince1970 - baseX
                averageY += points[averageIndex].value
            }
            averageX /= Double(averageCount)
            averageY /= Double(averageCount)

            let rangeStart = Int(floor(Double(index) * bucketSize)) + 1
            let rangeEnd = min(
                Int(floor(Double(index + 1) * bucketSize)) + 1,
                points.count - 1
            )
            guard rangeStart < rangeEnd else { continue }

            let anchor = points[previousIndex]
            let anchorX = anchor.timestamp.timeIntervalSince1970 - baseX
            var maximumArea = -Double.infinity
            var selectedIndex = rangeStart

            for candidateIndex in rangeStart..<rangeEnd {
                let candidate = points[candidateIndex]
                let candidateX = candidate.timestamp.timeIntervalSince1970 - baseX
                let area = abs(
                    (anchorX - averageX) * (candidate.value - anchor.value)
                        - (anchorX - candidateX) * (averageY - anchor.value)
                )

                if area > maximumArea {
                    maximumArea = area
                    selectedIndex = candidateIndex
                }
            }

            sampled.append(points[selectedIndex])
            previousIndex = selectedIndex
        }

        sampled.append(last)
        return sampled
    }

    private static let tooltipWidth: CGFloat = 172

    private static let secondFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let minuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()
}

private enum HistoryValueFormatter {
    case percentage
    case rate

    func string(from value: Double) -> String {
        switch self {
        case .percentage:
            return ByteFormatting.percentageDecimal(value / 100)
        case .rate:
            return ByteFormatting.rate(value)
        }
    }
}

private struct HistorySeriesDescriptor {
    let metric: HistoryMetric
    let title: String
    let color: Color
    let formatter: HistoryValueFormatter
    let showsDot: Bool
    let currentValue: Double?
}

private struct HistoryChartSeries: Identifiable {
    let metric: HistoryMetric
    let title: String
    let color: Color
    let formatter: HistoryValueFormatter
    let showsDot: Bool
    var points: [HistoryChartPoint]

    var id: HistoryMetric { metric }
}

private struct HistoryChartPoint: Identifiable {
    let timestamp: Date
    let value: Double
    let segment: Int

    var id: Int64 {
        Int64(timestamp.timeIntervalSince1970)
    }
}

private struct HistoryHoverState {
    let timestamp: Date
    let values: [HistoryHoverValue]
}

private struct HistoryHoverValue: Identifiable {
    let metric: HistoryMetric
    let title: String
    let timestamp: Date
    let plotValue: Double
    let formattedValue: String
    let color: Color
    let showsDot: Bool

    var id: HistoryMetric { metric }
}

private enum MemoryPressureBand {
    case normal
    case warning
    case critical

    var color: Color {
        switch self {
        case .normal:
            return .green
        case .warning:
            return .orange
        case .critical:
            return .red
        }
    }
}
