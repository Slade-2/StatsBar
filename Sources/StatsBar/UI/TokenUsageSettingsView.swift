import SwiftUI

/// Settings → 功能 → Tokens 用量: enable switch, range summaries, the GPT
/// rate-limit snapshot, per-model totals, the 30 day chart and the log-source
/// status block with the "重新扫描" button.
struct TokenUsageSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore

    private enum Layout {
        static let numberWidths: [CGFloat] = [84, 84, 74, 84, 80]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            title
            enableSection
            summarySection
            if let rateLimit = snapshot.rateLimit, rateLimit.hasWindow {
                rateLimitSection(rateLimit)
            }
            modelSection
            chartSection
            sourceSection
        }
        .onAppear {
            if store.settings.tokenUsageEnabled {
                tokenUsage.scanNow()
            }
        }
    }

    private var snapshot: TokenUsageSnapshot {
        tokenUsage.snapshot
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tokens 用量")
                .font(.system(size: 22, weight: .semibold))
            Text("统计本机 Codex 会话日志中的 DeepSeek / GPT token 消耗，只读本地文件")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var enableSection: some View {
        GroupBox("开关") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Tokens 用量监控")
                    Spacer()
                    Toggle("", isOn: binding(\.tokenUsageEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Text(
                    store.settings.tokenUsageEnabled
                        ? "每 60 秒增量扫描一次日志；打开本页或仪表盘时补扫一次。"
                        : "已停用：暂停扫描，仪表盘 Tokens 卡隐藏。"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                HStack {
                    Text("在状态栏显示 Tokens 图标")
                    Spacer()
                    Toggle("", isOn: binding(\.showTokensStatusItem))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summarySection: some View {
        GroupBox("用量汇总") {
            VStack(alignment: .leading, spacing: 14) {
                summaryTable(title: "今日", summary: snapshot.today)
                summaryTable(title: "近 7 天", summary: snapshot.last7Days)
                summaryTable(title: "近 30 天", summary: snapshot.last30Days)
                Text(
                    "费用为估算：按官方 API 单价（未缓存输入 / 缓存命中输入 / 输出 三档）折算；"
                        + "未知模型只统计 tokens、不估费用。GPT 若通过 ChatGPT 订阅使用，"
                        + "此费用是 API 等值估算、非实际支出。"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summaryTable(title: String, summary: TokenRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            summaryHeader
            ForEach(displayedGroups(in: summary), id: \.self) { group in
                summaryRow(
                    label: group.title,
                    totals: summary.totals(for: group),
                    emphasized: false
                )
            }
            Divider()
                .opacity(0.4)
            summaryRow(label: "合计", totals: summary.total, emphasized: true)
        }
    }

    private var summaryHeader: some View {
        HStack(spacing: 8) {
            Text("").frame(maxWidth: .infinity, alignment: .leading)
            summaryValue("总量", width: Layout.numberWidths[0])
            summaryValue("输入", width: Layout.numberWidths[1])
            summaryValue("输出", width: Layout.numberWidths[2])
            summaryValue("缓存", width: Layout.numberWidths[3])
            summaryValue("费用估算", width: Layout.numberWidths[4])
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func summaryRow(
        label: String,
        totals: TokenUsageTotals,
        emphasized: Bool
    ) -> some View {
        let counts = totals.counts
        return HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: emphasized ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
            summaryValue(
                TokenFormatting.tokens(counts.total),
                width: Layout.numberWidths[0],
                emphasized: emphasized
            )
            summaryValue(
                TokenFormatting.tokens(counts.input),
                width: Layout.numberWidths[1],
                emphasized: emphasized
            )
            summaryValue(
                TokenFormatting.tokens(counts.output),
                width: Layout.numberWidths[2],
                emphasized: emphasized
            )
            summaryValue(
                TokenFormatting.tokens(counts.cached),
                width: Layout.numberWidths[3],
                emphasized: emphasized
            )
            summaryValue(
                TokenFormatting.cost(totals.estimatedCost),
                width: Layout.numberWidths[4],
                emphasized: emphasized
            )
        }
    }

    private func summaryValue(
        _ text: String,
        width: CGFloat,
        emphasized: Bool = false
    ) -> some View {
        Text(text)
            .font(.system(size: 11, weight: emphasized ? .semibold : .regular).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: width, alignment: .trailing)
    }

    private func displayedGroups(in summary: TokenRangeSummary) -> [TokenProviderGroup] {
        var groups: [TokenProviderGroup] = [.deepseek, .gpt]
        let other = summary.totals(for: .other).counts
        if other.total > 0 || other.input > 0 || other.output > 0 || other.cached > 0 {
            groups.append(.other)
        }
        return groups
    }

    private func rateLimitSection(_ rateLimit: RateLimitSnapshot) -> some View {
        GroupBox("GPT 额度") {
            VStack(alignment: .leading, spacing: 12) {
                if let primary = rateLimit.primary {
                    rateLimitWindowRow(title: "主窗口", window: primary)
                }
                if let secondary = rateLimit.secondary {
                    rateLimitWindowRow(title: "次窗口", window: secondary)
                }
                Text(
                    "快照捕获时间：\(TokenFormatting.dateTime(rateLimit.capturedAt))"
                        + "；来自 Codex 日志中最近一次 GPT 会话的 rate_limits，只保留最新值。"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rateLimitWindowRow(title: String, window: RateLimitWindow) -> some View {
        let windowText = TokenFormatting.windowLabel(minutes: window.windowMinutes)
        let titleText = windowText.map { "\(title)（\($0)）" } ?? title
        let used = min(max(window.usedPercent, 0), 100)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(titleText)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("已用 \(TokenFormatting.usedPercent(used))")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
            rateLimitBar(used: used)
            if let resetsAt = window.resetsAt {
                Text("重置：\(TokenFormatting.dateTime(resetsAt))（本地时区）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Custom bar so the usage-level color is guaranteed on every style.
    private func rateLimitBar(used: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(rateLimitTint(used))
                    .frame(width: geometry.size.width * min(max(used / 100, 0), 1))
            }
        }
        .frame(height: 6)
    }

    private func rateLimitTint(_ usedPercent: Double) -> Color {
        if usedPercent >= 90 {
            return .red
        }
        if usedPercent >= 70 {
            return .orange
        }
        return .green
    }

    private var modelSection: some View {
        GroupBox("按模型明细（近 30 天）") {
            VStack(alignment: .leading, spacing: 5) {
                if snapshot.models30.isEmpty {
                    Text("暂无数据")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    modelHeader
                    ForEach(snapshot.models30) { model in
                        modelRow(model)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var modelHeader: some View {
        HStack(spacing: 8) {
            Text("模型").frame(maxWidth: .infinity, alignment: .leading)
            Text("组").frame(width: 56, alignment: .leading)
            Text("总量").frame(width: Layout.numberWidths[0], alignment: .trailing)
            Text("输入").frame(width: Layout.numberWidths[1], alignment: .trailing)
            Text("输出").frame(width: Layout.numberWidths[2], alignment: .trailing)
            Text("缓存").frame(width: Layout.numberWidths[3], alignment: .trailing)
            Text("费用估算").frame(width: Layout.numberWidths[4], alignment: .trailing)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func modelRow(_ model: TokenModelUsage) -> some View {
        HStack(spacing: 8) {
            Text(model.model)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(model.model)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(model.provider.title)
                .font(.system(size: 11))
                .foregroundStyle(
                    model.provider == .other ? Color.secondary : TokenUsageTheme.color(for: model.provider)
                )
                .frame(width: 56, alignment: .leading)
            modelValue(TokenFormatting.tokens(model.counts.total), width: Layout.numberWidths[0])
            modelValue(TokenFormatting.tokens(model.counts.input), width: Layout.numberWidths[1])
            modelValue(TokenFormatting.tokens(model.counts.output), width: Layout.numberWidths[2])
            modelValue(TokenFormatting.tokens(model.counts.cached), width: Layout.numberWidths[3])
            modelValue(TokenFormatting.cost(model.estimatedCost), width: Layout.numberWidths[4])
        }
    }

    private func modelValue(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 11).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: width, alignment: .trailing)
    }

    private var chartSection: some View {
        GroupBox("近 30 天每日用量") {
            ZStack {
                if snapshot.days30.allSatisfy({ $0.total == 0 }) {
                    Text("暂无数据")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    TokensMonthlyBarChart(days: snapshot.days30)
                }
            }
            .frame(height: 220)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sourceSection: some View {
        GroupBox("数据来源") {
            VStack(alignment: .leading, spacing: 8) {
                sourceRow("日志目录", "~/.codex/sessions、~/.codex/archived_sessions")
                sourceRow("会话文件数", "\(snapshot.stats.fileCount)")
                sourceRow("含 token 数据的会话", "\(snapshot.stats.filesWithUsage)")
                sourceRow("已解析事件数", "\(snapshot.stats.parsedEvents)")
                sourceRow(
                    "上次扫描",
                    snapshot.stats.lastScanAt.map(TokenFormatting.dateTime) ?? "尚未扫描"
                )

                HStack(spacing: 10) {
                    Button("重新扫描") {
                        tokenUsage.rescanAll()
                    }
                    .disabled(tokenUsage.isScanning)
                    if tokenUsage.isScanning {
                        ProgressView()
                            .controlSize(.small)
                        Text("扫描中…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("重新扫描会清空已聚合状态并全量重读日志")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 2)

                Text("全程只读本地文件，不联网、不调用任何 API。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sourceRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .textSelection(.enabled)
        }
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<AppSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                store.update { settings in
                    settings[keyPath: keyPath] = newValue
                }
            }
        )
    }
}
