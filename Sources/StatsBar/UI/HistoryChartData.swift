import Foundation
import SwiftUI

/// History series plumbing shared by the history overview cards and the
/// dashboard sparklines: fetch + gap segmentation, LTTB-style downsampling
/// and a nice upper bound for rate charts.
enum HistoryValueFormatter {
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

struct HistorySeriesDescriptor {
    let metric: HistoryMetric
    let title: String
    let color: Color
    let formatter: HistoryValueFormatter
    let showsDot: Bool
    let currentValue: Double?
}

struct HistoryChartSeries: Identifiable {
    let metric: HistoryMetric
    let title: String
    let color: Color
    let formatter: HistoryValueFormatter
    let showsDot: Bool
    var points: [HistoryChartPoint]

    var id: HistoryMetric { metric }
}

struct HistoryChartPoint: Identifiable {
    let timestamp: Date
    let value: Double
    let segment: Int

    var id: Int64 {
        Int64(timestamp.timeIntervalSince1970)
    }
}

enum HistorySeriesLoader {
    static func gapThreshold(for timeRange: HistoryTimeRange) -> TimeInterval {
        switch timeRange {
        case .tenMinutes, .oneHour:
            return 10
        case .sixHours, .twentyFourHours:
            return 150
        }
    }

    static func load(
        descriptors: [HistorySeriesDescriptor],
        historyStore: HistoryStore,
        timeRange: HistoryTimeRange
    ) -> [HistoryChartSeries] {
        let gapThreshold = gapThreshold(for: timeRange)

        return descriptors.map { descriptor in
            let points = historyStore.fetch(
                metric: descriptor.metric,
                timeRange: timeRange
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
                points: assignSegments(
                    to: points,
                    gapThreshold: gapThreshold
                )
            )
        }
    }

    static func appendLiveSample(
        to series: [HistoryChartSeries],
        descriptors: [HistorySeriesDescriptor],
        metrics: SystemMetrics,
        timeRange: HistoryTimeRange
    ) -> [HistoryChartSeries] {
        let gapThreshold = gapThreshold(for: timeRange)
        let timestamp = Int64(metrics.sampledAt.timeIntervalSince1970)
        let cutoff = timeRange.startDate(from: metrics.sampledAt)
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

            points = assignSegments(
                to: points,
                gapThreshold: gapThreshold
            )
            if points.count > storedLimit {
                points = downsample(
                    points,
                    maximumPoints: max(storedLimit / 2, 1)
                )
            }
            updatedSeries[index].points = points
        }

        return updatedSeries
    }

    static func assignSegments(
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

    static func downsample(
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

    static func niceUpperBound(_ value: Double) -> Double {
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
}
