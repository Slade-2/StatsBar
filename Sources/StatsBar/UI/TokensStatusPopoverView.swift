import SwiftUI

struct TokensStatusPopoverView: View {
    @ObservedObject var tokenUsage: TokenUsageStore
    let openTokensUsageSettings: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 14) {
                header(now: context.date)
                if let rateLimit = tokenUsage.snapshot.rateLimit, rateLimit.hasWindow {
                    rateLimitSection(rateLimit, now: context.date)
                }
                summarySection
                sessionsSection(now: context.date)
                modelSection
                Button(action: openTokensUsageSettings) {
                    Text("打开 Tokens 用量页")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
            .frame(width: 350, alignment: .leading)
        }
        .onAppear {
            let lastScan = tokenUsage.snapshot.stats.lastScanAt
            if lastScan.map({ Date().timeIntervalSince($0) > TokenUsageStore.scanInterval }) ?? true {
                tokenUsage.scanNow()
            }
        }
    }

    private func header(now: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Tokens 用量")
                .font(.system(size: 16, weight: .semibold))
            Spacer(minLength: 8)
            Text(relativeTime(tokenUsage.snapshot.stats.lastScanAt, now: now))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func rateLimitSection(_ rateLimit: RateLimitSnapshot, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let primary = rateLimit.primary {
                rateLimitRow(title: "Session", window: primary, now: now)
            }
            if let secondary = rateLimit.secondary {
                rateLimitRow(title: "Weekly", window: secondary, now: now)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func rateLimitRow(title: String, window: RateLimitWindow, now: Date) -> some View {
        let remaining = min(max(100 - window.usedPercent, 0), 100)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(TokenFormatting.usedPercent(remaining)) 剩余")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(remainingTint(remaining))
                        .frame(width: geometry.size.width * remaining / 100)
                }
            }
            .frame(height: 6)
            Text(resetText(window.resetsAt, now: now))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private var summarySection: some View {
        HStack(spacing: 0) {
            summaryColumn(title: "今日", summary: tokenUsage.snapshot.today)
            Rectangle()
                .fill(Color.primary.opacity(0.1))
                .frame(width: 1, height: 42)
                .padding(.horizontal, 14)
            summaryColumn(title: "本月", summary: tokenUsage.snapshot.monthToDate)
        }
        .padding(.vertical, 2)
    }

    private func summaryColumn(title: String, summary: TokenRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(TokenFormatting.compactStatusTokens(Int64(summary.total.counts.total)))
                .font(.system(size: 21, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("费用估算  \(TokenFormatting.cost(summary.total.estimatedCost))")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sessionsSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("最近会话")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                let running = tokenUsage.recentSessions.filter {
                    now.timeIntervalSince($0.lastEventAt) < 120
                }.count
                if running > 0 {
                    Text("\(running) 个运行中")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            if tokenUsage.recentSessions.isEmpty {
                Text(tokenUsage.isScanning ? "正在整理…" : "暂无会话记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 5)
            } else {
                ForEach(tokenUsage.recentSessions.prefix(5)) { session in
                    sessionRow(session, now: now)
                }
            }
        }
    }

    private func sessionRow(_ session: TokenSessionRow, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle()
                    .fill(now.timeIntervalSince(session.lastEventAt) < 120 ? Color.green : Color.secondary.opacity(0.55))
                    .frame(width: 6, height: 6)
                Text(session.title)
                    .font(.system(size: 11))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(TokenFormatting.compactStatusTokens(session.totalTokens))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .lineLimit(1)
            }
            Text("\(session.model.isEmpty ? "未知模型" : session.model) · \(relativeTime(session.lastEventAt, now: now))")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .lineLimit(1)
        }
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("本月模型 Top 4")
                .font(.system(size: 12, weight: .semibold))
            let total = tokenUsage.snapshot.monthToDate.total.counts.total
            if tokenUsage.snapshot.modelsMonth.isEmpty {
                Text("暂无用量")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tokenUsage.snapshot.modelsMonth.prefix(4)) { model in
                    HStack(spacing: 6) {
                        Text(model.model)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(TokenFormatting.compactStatusTokens(Int64(model.counts.total)))
                            .monospacedDigit()
                        Text(total > 0 ? "\(Int((Double(model.counts.total) / Double(total) * 100).rounded()))%" : "0%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 34, alignment: .trailing)
                    }
                    .font(.system(size: 10))
                }
            }
        }
    }

    private func remainingTint(_ remaining: Double) -> Color {
        if remaining > 50 { return Color(red: 1, green: 214.0 / 255, blue: 10.0 / 255) }
        if remaining >= 20 { return Color(red: 1, green: 159.0 / 255, blue: 10.0 / 255) }
        return Color(red: 1, green: 69.0 / 255, blue: 58.0 / 255)
    }

    private func resetText(_ date: Date?, now: Date) -> String {
        guard let date else { return "Reset 时间未知" }
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return "Reset \(hours)h \(minutes)m" }
        return "Reset \(minutes)m"
    }

    private func relativeTime(_ date: Date?, now: Date) -> String {
        guard let date else { return "尚未扫描" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
