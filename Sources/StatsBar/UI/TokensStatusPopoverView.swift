import SwiftUI

struct TokensStatusPopoverView: View {
    @ObservedObject var tokenUsage: TokenUsageStore
    let openTokensUsageSettings: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 14) {
                header(now: context.date)
                if let rateLimit = tokenUsage.snapshot.rateLimit, rateLimit.hasWindow {
                    rateLimitCard(rateLimit, now: context.date)
                }
                summaryTiles
                sessionsSection(now: context.date)
                modelSection
                openUsageButton
            }
            .padding(14)
            .frame(width: 330, alignment: .leading)
            .background(popoverBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .onAppear {
            let lastScan = tokenUsage.snapshot.stats.lastScanAt
            if lastScan.map({ Date().timeIntervalSince($0) > TokenUsageStore.scanInterval }) ?? true {
                tokenUsage.scanNow()
            }
        }
    }

    private var popoverBackground: Color {
        colorScheme == .dark
            ? Color(red: 26.0 / 255, green: 27.0 / 255, blue: 30.0 / 255)
            : Color(red: 245.0 / 255, green: 245.0 / 255, blue: 247.0 / 255)
    }

    private var tileBackground: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
    }

    private var subtleBorder: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07)
    }

    private func header(now: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Tokens 用量")
                .font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 8)
            Text(relativeTime(tokenUsage.snapshot.stats.lastScanAt, now: now))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func rateLimitCard(_ rateLimit: RateLimitSnapshot, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let primary = rateLimit.primary {
                rateLimitRow(window: primary, now: now)
            }
            if let secondary = rateLimit.secondary {
                rateLimitRow(window: secondary, now: now)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tileBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func rateLimitRow(window: RateLimitWindow, now: Date) -> some View {
        let remaining = min(max(100 - window.usedPercent, 0), 100)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(windowTitle(window.windowMinutes))
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Text("\(TokenFormatting.usedPercent(remaining)) 剩余")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(remainingTint(remaining))
                        .frame(width: geometry.size.width * remaining / 100)
                }
            }
            .frame(height: 5)
            Text(resetText(window.resetsAt, now: now))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private func windowTitle(_ minutes: Int?) -> String {
        switch minutes {
        case 300: return "Session · 5 小时"
        case 10_080: return "Weekly · 每周"
        case 43_200: return "Monthly · 每月"
        case let value? where value > 0: return "窗口 · \(value) 分钟"
        default: return "窗口"
        }
    }

    private var summaryTiles: some View {
        HStack(spacing: 10) {
            summaryTile(title: "今日", summary: tokenUsage.snapshot.today)
            summaryTile(title: "本月", summary: tokenUsage.snapshot.monthToDate)
        }
    }

    private func summaryTile(title: String, summary: TokenRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(TokenFormatting.compactStatusTokens(Int64(summary.total.counts.total)))
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("费用估算 \(TokenFormatting.cost(summary.total.estimatedCost))")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tileBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func sessionsSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("最近会话")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let running = tokenUsage.recentSessions.filter {
                    now.timeIntervalSince($0.lastEventAt) < 5 * 60
                }.count
                if running > 0 {
                    Text("\(running) 个运行中")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 48.0 / 255, green: 209.0 / 255, blue: 88.0 / 255))
                }
            }
            if tokenUsage.recentSessions.isEmpty {
                Text(tokenUsage.isScanning ? "正在整理…" : "暂无会话记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(tokenUsage.recentSessions.prefix(5)) { session in
                        sessionRow(session, now: now)
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: TokenSessionRow, now: Date) -> some View {
        let isRunning = now.timeIntervalSince(session.lastEventAt) < 5 * 60
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Circle()
                    .fill(isRunning
                        ? Color(red: 48.0 / 255, green: 209.0 / 255, blue: 88.0 / 255)
                        : Color.secondary.opacity(0.55))
                    .frame(width: 6, height: 6)
                Text(session.title)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(TokenFormatting.compactStatusTokens(session.totalTokens))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            Text("\(session.model.isEmpty ? "未知模型" : session.model) · \(relativeTime(session.lastEventAt, now: now))")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.leading, 13)
                .lineLimit(1)
        }
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("本月模型 Top 4")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            let total = tokenUsage.snapshot.monthToDate.total.counts.total
            if tokenUsage.snapshot.modelsMonth.isEmpty {
                Text("暂无用量")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 7) {
                    ForEach(tokenUsage.snapshot.modelsMonth.prefix(4)) { model in
                        HStack(spacing: 8) {
                            Text(model.model)
                                .monospacedDigit()
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(TokenFormatting.compactStatusTokens(Int64(model.counts.total)))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                            Text(total > 0 ? "\(Int((Double(model.counts.total) / Double(total) * 100).rounded()))%" : "0%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                        .font(.system(size: 12))
                    }
                }
            }
        }
    }

    private var openUsageButton: some View {
        Button(action: openTokensUsageSettings) {
            Text("打开 Tokens 用量页")
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(tileBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(subtleBorder, lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
    }

    private func remainingTint(_ remaining: Double) -> Color {
        if remaining > 50 { return Color(red: 1, green: 214.0 / 255, blue: 10.0 / 255) }
        if remaining >= 20 { return Color(red: 1, green: 159.0 / 255, blue: 10.0 / 255) }
        return Color(red: 1, green: 69.0 / 255, blue: 58.0 / 255)
    }

    private func resetText(_ date: Date?, now: Date) -> String {
        guard let date else { return "Reset 时间未知" }
        let totalMinutes = max(0, Int(ceil(date.timeIntervalSince(now) / 60)))
        if totalMinutes < 60 { return "Reset \(totalMinutes)m" }
        let hours = totalMinutes / 60
        if hours < 24 { return "Reset \(hours)h \(totalMinutes % 60)m" }
        return "Reset \(hours / 24)d \(hours % 24)h"
    }

    private func relativeTime(_ date: Date?, now: Date) -> String {
        guard let date else { return "尚未扫描" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
