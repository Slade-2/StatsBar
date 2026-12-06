import Darwin
import SwiftUI

/// The settings window's dashboard tab: system information and live metric
/// cards with sparklines. Clicking a card navigates directly to its settings page.
struct DashboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore
    var onSelectSection: ((SettingsSection) -> Void)? = nil

    @State private var info: SystemHardwareInfo?
    @State private var hoveredCardID: String?

    /// Elastic-bounded grid: fills available width cleanly on wide windows
    /// while capping each card at 340pt so partial rows never stretch excessively.
    private static let metricColumns = [
        GridItem(
            .adaptive(minimum: 276, maximum: 340),
            spacing: DashboardLayout.spacing,
            alignment: .top
        )
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: "仪表盘",
                subtitle: "一屏查看硬件状态与实时指标，点击卡片可快速进入对应配置",
                symbolName: "square.grid.2x2",
                accent: GlassPalette.cpuAccent(for: colorScheme)
            )
            systemInfoCard
            metricSection
        }
        .onAppear {
            if info == nil {
                info = SystemHardwareInfo.current()
            }
            if settingsStore.settings.tokenUsageEnabled {
                tokenUsage.scanNow()
            }
        }
    }

    private var systemInfoCard: some View {
        HStack(spacing: 0) {
            infoItem(
                symbol: "laptopcomputer",
                label: "设备型号",
                value: info?.model ?? "--"
            )
            infoDivider
            infoItem(
                symbol: "cpu",
                label: "芯片",
                value: info?.chip ?? "--"
            )
            infoDivider
            infoItem(
                symbol: "memorychip",
                label: "内存",
                value: info.map { ByteFormatting.bytes($0.memoryBytes) } ?? "--"
            )
            infoDivider
            infoItem(
                symbol: "macwindow",
                label: "系统版本",
                value: info?.macOSVersion ?? "--"
            )
            infoDivider
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                infoItem(
                    symbol: "clock",
                    label: "运行时长",
                    value: SystemHardwareInfo.uptimeText(
                        ProcessInfo.processInfo.systemUptime
                    )
                )
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .crystallineCard(
            accent: nil,
            cornerRadius: GlassRadius.section,
            showsTopGlow: false
        )
    }

    private var infoDivider: some View {
        Rectangle()
            .fill(GlassPalette.hairlineDivider(for: colorScheme))
            .frame(width: 0.5, height: 28)
    }

    private func infoItem(symbol: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .truncationMode(.middle)
                .help(value)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metricSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("实时指标")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("近 10 分钟趋势 · 悬停曲线查看采样点")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 2)

            LazyVGrid(
                columns: Self.metricColumns,
                alignment: .leading,
                spacing: DashboardLayout.spacing
            ) {
                interactiveMetricCard(id: "cpu", target: .cpu) { hovered in
                    HardwareMetricCard(
                        monitor: monitor,
                        metric: .cpu,
                        width: nil,
                        isHovered: hovered,
                        showsNavigationHint: onSelectSection != nil
                    )
                }
                interactiveMetricCard(id: "gpu", target: .cpu) { hovered in
                    HardwareMetricCard(
                        monitor: monitor,
                        metric: .gpu,
                        width: nil,
                        isHovered: hovered,
                        showsNavigationHint: onSelectSection != nil
                    )
                }
                interactiveMetricCard(id: "memory", target: .memory) { hovered in
                    HardwareMetricCard(
                        monitor: monitor,
                        metric: .memory,
                        width: nil,
                        isHovered: hovered,
                        showsNavigationHint: onSelectSection != nil
                    )
                }
                interactiveMetricCard(id: "disk", target: .disk) { hovered in
                    HardwareMetricCard(
                        monitor: monitor,
                        metric: .disk,
                        width: nil,
                        isHovered: hovered,
                        showsNavigationHint: onSelectSection != nil
                    )
                }
                interactiveMetricCard(id: "network", target: .network) { hovered in
                    HardwareMetricCard(
                        monitor: monitor,
                        metric: .network,
                        width: nil,
                        isHovered: hovered,
                        showsNavigationHint: onSelectSection != nil
                    )
                }
                if settingsStore.settings.tokenUsageEnabled {
                    interactiveMetricCard(id: "tokens", target: .tokens) { hovered in
                        DashboardTokensCard(
                            snapshot: tokenUsage.snapshot,
                            width: nil,
                            isHovered: hovered,
                            showsNavigationHint: onSelectSection != nil
                        )
                    }
                }
            }
        }
    }

    private func interactiveMetricCard<Content: View>(
        id: String,
        target: SettingsSection,
        @ViewBuilder content: (Bool) -> Content
    ) -> some View {
        let isHovered = hoveredCardID == id
        return content(isHovered)
            .contentShape(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous))
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.16)) {
                    if hovering {
                        hoveredCardID = id
                    } else if hoveredCardID == id {
                        hoveredCardID = nil
                    }
                }
            }
            .onTapGesture {
                onSelectSection?(target)
            }
    }
}

/// Dashboard card for the Tokens feature: today's total across all groups
/// (DeepSeek + ChatGPT + 其他), the per-group split with the ChatGPT quota remainder,
/// the estimated cost and the 14-day stacked bars. Rendered only while
/// `tokenUsageEnabled` is on.
struct DashboardTokensCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let snapshot: TokenUsageSnapshot
    var width: CGFloat? = DashboardLayout.cardWidth
    var isHovered: Bool = false
    var showsNavigationHint: Bool = false

    var body: some View {
        let today = snapshot.today
        let parts = TokenFormatting.tokensParts(today.total.counts.total)
        let deepseek = today.totals(for: .deepseek).counts
        let gpt = today.totals(for: .gpt).counts
        let antigravity = today.totals(for: .antigravity).counts
        let other = today.totals(for: .other).counts
        let gptQuotaSuffix = snapshot.rateLimit?.primaryRemainingPercent.map { remaining in
            "额度剩 \(TokenFormatting.usedPercent(remaining))"
        }
        let costText = today.total.estimatedCost.map { "≈ " + TokenFormatting.cost($0) } ?? "—"

        DashboardMetricCard(
            title: "Tokens",
            symbolName: "chart.bar.fill",
            accent: GlassPalette.tokensAccent(for: colorScheme),
            width: width,
            isHovered: isHovered,
            showsNavigationHint: showsNavigationHint,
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
                        if antigravity.total > 0 {
                            DashboardDetailRow(
                                label: "Antigravity",
                                value: TokenFormatting.tokens(antigravity.total)
                            )
                        }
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
