import SwiftUI

struct TokensStatusPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var tokenUsage: TokenUsageStore

    var maxPopoverHeight: CGFloat = 680
    let openTokensUsageSettings: () -> Void
    let quit: () -> Void

    @State private var isDetailButtonHovered = false

    private static let chromeReservedHeight: CGFloat = 88

    var body: some View {
        let tokensAccent = GlassPalette.tokensAccent(for: colorScheme)

        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 0) {
                PopoverHeaderBar(
                    title: "Tokens 用量",
                    symbolName: "chart.bar.xaxis",
                    accent: tokensAccent
                ) {
                    Text(relativeTime(tokenUsage.snapshot.stats.lastScanAt, now: context.date))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                PopoverScrollContainer(
                    maxHeight: max(maxPopoverHeight - Self.chromeReservedHeight, 220)
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let rateLimit = tokenUsage.snapshot.rateLimit, rateLimit.hasWindow {
                            rateLimitCard(rateLimit, now: context.date)
                        }
                        summaryTiles
                        sessionsSection(now: context.date)
                        modelSection
                    }
                    .padding(.bottom, 6)
                }

                PopoverFooterBar(
                    openSettingsHelp: "打开 Tokens 用量设置",
                    openSettings: openTokensUsageSettings,
                    quit: quit
                ) {
                    openUsagePillButton
                }
            }
            .frame(width: 330, alignment: .leading)
            .popoverBackground(accent: tokensAccent)
        }
        .onAppear {
            let lastScan = tokenUsage.snapshot.stats.lastScanAt
            if lastScan.map({ Date().timeIntervalSince($0) > TokenUsageStore.scanInterval }) ?? true {
                tokenUsage.scanNow()
            }
        }
    }

    private func rateLimitCard(_ rateLimit: RateLimitSnapshot, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let primary = rateLimit.primary {
                rateLimitRow(window: primary, now: now)
            }
            if let secondary = rateLimit.secondary {
                rateLimitRow(window: secondary, now: now)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: GlassPalette.gptAccent(for: colorScheme))
    }

    private func rateLimitRow(window: RateLimitWindow, now: Date) -> some View {
        let remaining = min(max(100 - window.usedPercent, 0), 100)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(windowTitle(window.windowMinutes))
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text(TokenFormatting.usedPercent(remaining))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .animatedNumber(TokenFormatting.usedPercent(remaining))
                    Text("剩余")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                    Capsule()
                        .fill(TokenUsageQuotaStyle.tint(forRemaining: remaining))
                        .frame(width: geometry.size.width * remaining / 100)
                        .animatedBar(remaining)
                }
            }
            .frame(height: 6)
            Text(resetText(window.resetsAt, now: now))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private func windowTitle(_ minutes: Int?) -> String {
        switch minutes {
        case 300: return "会话窗口 · 5 小时"
        case 10_080: return "每周额度"
        case 43_200: return "每月额度"
        case let value? where value > 0: return "窗口 · \(value) 分钟"
        default: return "额度窗口"
        }
    }

    private var summaryTiles: some View {
        HStack(spacing: 10) {
            summaryTile(title: "今日", summary: tokenUsage.snapshot.today)
            summaryTile(title: "本月", summary: tokenUsage.snapshot.monthToDate)
        }
    }

    private func summaryTile(title: String, summary: TokenRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(TokenFormatting.cost(summary.total.estimatedCost))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(TokenFormatting.cost(summary.total.estimatedCost))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(TokenFormatting.compactStatusTokens(Int64(summary.total.counts.total)))
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .animatedNumber(TokenFormatting.compactStatusTokens(Int64(summary.total.counts.total)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("tokens")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(12)
        .tokenUsageCard(accent: GlassPalette.tokensAccent(for: colorScheme))
    }

    private func sessionsSection(now: Date) -> some View {
        let runningColor = GlassPalette.memoryAccent(for: colorScheme)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("最近会话")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                let running = tokenUsage.recentSessions.filter {
                    now.timeIntervalSince($0.lastEventAt) < 5 * 60
                }.count
                if running > 0 {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(runningColor)
                            .frame(width: 5, height: 5)
                        Text("\(running) 个运行中")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .animatedNumber("\(running) 个运行中")
                    }
                    .foregroundStyle(runningColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        runningColor.opacity(colorScheme == .dark ? 0.16 : 0.12),
                        in: Capsule()
                    )
                }
            }
            if tokenUsage.recentSessions.isEmpty {
                Text(tokenUsage.isScanning ? "正在整理…" : "暂无会话记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(tokenUsage.recentSessions.prefix(5)) { session in
                        sessionRow(session, now: now, runningColor: runningColor)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(showsTopGradient: false)
    }

    private func sessionRow(_ session: TokenSessionRow, now: Date, runningColor: Color) -> some View {
        let isRunning = now.timeIntervalSince(session.lastEventAt) < 5 * 60
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Circle()
                    .fill(isRunning ? runningColor : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(session.title)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(TokenFormatting.compactStatusTokens(session.totalTokens))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .animatedNumber(TokenFormatting.compactStatusTokens(session.totalTokens))
                    .lineLimit(1)
            }
            Text("\(session.model.isEmpty ? "未知模型" : session.model) · \(relativeTime(session.lastEventAt, now: now))")
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.leading, 13)
                .lineLimit(1)
        }
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本月模型 Top 4")
                .font(.system(size: 13, weight: .semibold))
            let total = tokenUsage.snapshot.monthToDate.total.counts.total
            if tokenUsage.snapshot.modelsMonth.isEmpty {
                Text("暂无用量")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 7) {
                    ForEach(tokenUsage.snapshot.modelsMonth.prefix(4)) { model in
                        modelRow(model, total: total)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: GlassPalette.gptAccent(for: colorScheme))
    }

    private func modelRow(_ model: TokenModelUsage, total: Int) -> some View {
        let fraction = total > 0 ? min(Double(model.counts.total) / Double(total), 1) : 0
        let percentage = total > 0
            ? "\(Int((Double(model.counts.total) / Double(total) * 100).rounded()))%"
            : "0%"

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(model.model)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.model)
                Spacer(minLength: 4)
                Text(TokenFormatting.compactStatusTokens(Int64(model.counts.total)))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .animatedNumber(TokenFormatting.compactStatusTokens(Int64(model.counts.total)))
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                        Capsule()
                            .fill(TokenUsageTheme.color(for: model.provider))
                            .frame(width: geometry.size.width * fraction)
                            .animatedBar(fraction)
                    }
                }
                .frame(height: 4.5)
                Text(percentage)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(percentage)
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }

    private var openUsagePillButton: some View {
        Button(action: openTokensUsageSettings) {
            HStack(spacing: 5) {
                Text("查看完整统计")
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(isDetailButtonHovered ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isDetailButtonHovered
                    ? GlassPalette.recessedWellFill(for: colorScheme)
                    : Color.clear,
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isDetailButtonHovered
                            ? GlassPalette.recessedWellStroke(for: colorScheme)
                            : Color.clear,
                        lineWidth: 0.5
                    )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isDetailButtonHovered = hovering
            }
        }
    }

    private func resetText(_ date: Date?, now: Date) -> String {
        guard let date else { return "重置时间未知" }
        let totalMinutes = max(0, Int(ceil(date.timeIntervalSince(now) / 60)))
        if totalMinutes < 60 { return "\(totalMinutes) 分钟后重置" }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours < 24 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分后重置" : "\(hours) 小时后重置"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "\(days) 天 \(remHours) 小时后重置" : "\(days) 天后重置"
    }

    private func relativeTime(_ date: Date?, now: Date) -> String {
        guard let date else { return "尚未扫描" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
