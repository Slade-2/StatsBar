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
            if settingsStore.settings.tokenUsageEnabled {
                tokenUsage.scanNow()
            }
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
                HardwareMetricCard(monitor: monitor, metric: .cpu, width: DashboardLayout.cardWidth)
                HardwareMetricCard(monitor: monitor, metric: .gpu, width: DashboardLayout.cardWidth)
                HardwareMetricCard(monitor: monitor, metric: .memory, width: DashboardLayout.cardWidth)
                HardwareMetricCard(monitor: monitor, metric: .disk, width: DashboardLayout.cardWidth)
                HardwareMetricCard(monitor: monitor, metric: .network, width: DashboardLayout.cardWidth)
                if settingsStore.settings.tokenUsageEnabled {
                    DashboardTokensCard(snapshot: tokenUsage.snapshot)
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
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
