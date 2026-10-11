import Charts
import SwiftUI

/// Fixed accent colors for the Tokens feature: DeepSeek yellow (#FFD60A),
/// ChatGPT teal (#10A37F), and neutral gray for other providers.
enum TokenUsageTheme {
    static let deepseek = Color(red: 255 / 255, green: 214 / 255, blue: 10 / 255)
    static let gpt = Color(red: 16 / 255, green: 163 / 255, blue: 127 / 255)
    static let other = Color(red: 142 / 255, green: 142 / 255, blue: 147 / 255)

    static func color(for group: TokenProviderGroup) -> Color {
        switch group {
        case .deepseek:
            return deepseek
        case .gpt:
            return gpt
        case .other:
            return other
        }
    }

    static let styleScale: KeyValuePairs<String, Color> = [
        TokenProviderGroup.deepseek.title: deepseek,
        TokenProviderGroup.gpt.title: gpt,
        TokenProviderGroup.other.title: other
    ]
}

/// Dashboard-card footer: the last 14 days as stacked per-provider bars with a
/// hover tooltip (date + both groups + total), mirroring the metric
/// sparklines' interaction.
struct TokensMiniBarChart: View {
    let days: [TokenDayUsage]

    @State private var hoveredDay: TokenDayUsage?

    private static let tooltipWidth: CGFloat = 128

    var body: some View {
        if days.isEmpty {
            Color.clear
        } else {
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(days) { day in
                ForEach(TokenProviderGroup.allCases, id: \.self) { group in
                    let value = day.total(for: group)
                    if value > 0 {
                        BarMark(
                            x: .value("日期", day.date, unit: .day),
                            y: .value("Tokens", value)
                        )
                        .foregroundStyle(by: .value("提供方", group.title))
                        .cornerRadius(1)
                    }
                }
            }
            if let hoveredDay {
                RuleMark(x: .value("日期", hoveredDay.date))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartForegroundStyleScale(TokenUsageTheme.styleScale)
        .chartLegend(.hidden)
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

    @ViewBuilder
    private func hoverOverlay(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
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
                                hoveredDay = nil
                                return
                            }
                            hoveredDay = nearestDay(to: date)
                        case .ended:
                            hoveredDay = nil
                        }
                    }

                if let hoveredDay {
                    tooltip(hoveredDay)
                        .frame(width: Self.tooltipWidth, alignment: .leading)
                        .allowsHitTesting(false)
                        .offset(
                            x: tooltipOffsetX(
                                for: hoveredDay,
                                proxy: proxy,
                                plotFrame: plotFrame
                            ),
                            y: 2
                        )
                }
            }
        }
    }

    private func tooltip(_ day: TokenDayUsage) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(TokenFormatting.dayLabel(day.date))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            ForEach(TokenProviderGroup.allCases, id: \.self) { group in
                let value = day.total(for: group)
                if value > 0 {
                    tooltipRow(group: group, value: value)
                }
            }
            Divider()
            HStack(spacing: 6) {
                Text("总量")
                Spacer(minLength: 6)
                Text(TokenFormatting.tokens(day.total))
                    .monospacedDigit()
            }
            .font(.system(size: 10, weight: .semibold))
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

    private func tooltipRow(group: TokenProviderGroup, value: Int) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(TokenUsageTheme.color(for: group))
                .frame(width: 6, height: 6)
            Text(group.title)
            Spacer(minLength: 6)
            Text(TokenFormatting.tokens(value))
                .monospacedDigit()
        }
        .font(.system(size: 10))
    }

    private func nearestDay(to date: Date) -> TokenDayUsage? {
        days.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
    }

    private func tooltipOffsetX(
        for day: TokenDayUsage,
        proxy: ChartProxy,
        plotFrame: CGRect
    ) -> CGFloat {
        let pointX = plotFrame.minX + (proxy.position(forX: day.date) ?? plotFrame.width / 2)
        let minimumX = plotFrame.minX
        let maximumX = max(plotFrame.maxX - Self.tooltipWidth, minimumX)
        return min(max(pointX - Self.tooltipWidth / 2, minimumX), maximumX)
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = days.first, let last = days.last else {
            let now = Date()
            return now...now.addingTimeInterval(86_400)
        }
        return first.date...last.date.addingTimeInterval(86_400)
    }

    private var yUpperBound: Double {
        let maximum = days.map(\.total).max() ?? 0
        return max(Double(maximum) * 1.1, 1)
    }
}

/// Settings-page chart: the last 30 days as stacked bars with day and token
/// axes and the same hover inspection used by the dashboard chart.
struct TokensMonthlyBarChart: View {
    let days: [TokenDayUsage]
    @State private var hoveredDay: TokenDayUsage?

    private static let tooltipWidth: CGFloat = 148

    var body: some View {
        Chart {
            ForEach(days) { day in
                ForEach(TokenProviderGroup.allCases, id: \.self) { group in
                    let value = day.total(for: group)
                    if value > 0 {
                        BarMark(
                            x: .value("日期", day.date, unit: .day),
                            y: .value("Tokens", value)
                        )
                        .foregroundStyle(by: .value("提供方", group.title))
                        .cornerRadius(2)
                    }
                }
            }
            if let hoveredDay {
                RuleMark(x: .value("日期", hoveredDay.date))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartForegroundStyleScale(TokenUsageTheme.styleScale)
        .chartLegend(.hidden)
        .chartXScale(domain: xDomain)
        .chartYScale(domain: 0...yUpperBound)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 5)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(TokenFormatting.dayLabel(date))
                            .font(.system(size: 9))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let tokens = value.as(Double.self) {
                        Text(TokenFormatting.tokens(tokens))
                            .font(.system(size: 9))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                hoverOverlay(proxy: proxy, geometry: geometry)
            }
        }
    }

    @ViewBuilder
    private func hoverOverlay(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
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
                                hoveredDay = nil
                                return
                            }
                            hoveredDay = nearestDay(to: date)
                        case .ended:
                            hoveredDay = nil
                        }
                    }

                if let hoveredDay {
                    tooltip(hoveredDay)
                        .frame(width: Self.tooltipWidth, alignment: .leading)
                        .allowsHitTesting(false)
                        .offset(
                            x: tooltipOffsetX(for: hoveredDay, proxy: proxy, plotFrame: plotFrame),
                            y: 2
                        )
                }
            }
        }
    }

    private func tooltip(_ day: TokenDayUsage) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(TokenFormatting.dayLabel(day.date))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            ForEach(TokenProviderGroup.allCases, id: \.self) { group in
                let value = day.total(for: group)
                HStack(spacing: 6) {
                    Circle()
                        .fill(TokenUsageTheme.color(for: group))
                        .frame(width: 6, height: 6)
                    Text(group.title)
                    Spacer(minLength: 6)
                    Text(TokenFormatting.tokens(value))
                        .monospacedDigit()
                }
                .font(.system(size: 10))
            }
            Divider()
            HStack(spacing: 6) {
                Text("总量")
                Spacer(minLength: 6)
                Text(TokenFormatting.tokens(day.total))
                    .monospacedDigit()
            }
            .font(.system(size: 10, weight: .semibold))
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
    }

    private func nearestDay(to date: Date) -> TokenDayUsage? {
        days.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
    }

    private func tooltipOffsetX(
        for day: TokenDayUsage,
        proxy: ChartProxy,
        plotFrame: CGRect
    ) -> CGFloat {
        let pointX = plotFrame.minX + (proxy.position(forX: day.date) ?? plotFrame.width / 2)
        let maximumX = max(plotFrame.maxX - Self.tooltipWidth, plotFrame.minX)
        return min(max(pointX - Self.tooltipWidth / 2, plotFrame.minX), maximumX)
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = days.first, let last = days.last else {
            let now = Date()
            return now...now.addingTimeInterval(86_400)
        }
        return first.date...last.date.addingTimeInterval(86_400)
    }

    private var yUpperBound: Double {
        let maximum = days.map(\.total).max() ?? 0
        return max(Double(maximum) * 1.1, 1)
    }
}
