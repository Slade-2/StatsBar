import AppKit
import SwiftUI

/// Settings tab of Tokens Usage: clean, low-frequency preferences and log
/// maintenance matching the readable-width layout of Screenshot and Mouse pages.
struct TokenUsagePreferencesTab: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore
    let onRequestRescan: () -> Void

    var body: some View {
        let isEnabled = store.settings.tokenUsageEnabled

        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            monitoringSection(isEnabled: isEnabled)
            antigravitySection(isEnabled: isEnabled)
            alertSection(isEnabled: isEnabled)
            sourceSection(isEnabled: isEnabled)
        }
        .frame(maxWidth: GlassSpacing.readableContentMaxWidth, alignment: .leading)
    }

    private func monitoringSection(isEnabled: Bool) -> some View {
        GlassSection(
            "监控与状态栏",
            footer: isEnabled
                ? "开启后每 60 秒增量扫描一次本地会话日志；切入仪表盘或本页时会自动补扫一次。"
                : "停用后停止后台扫描与额度轮询，并从仪表盘隐藏 Tokens 卡片（历史已聚合统计仍保留只读查看）。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                GlassSettingRow(
                    "启用 Tokens 用量监控",
                    subtitle: "增量解析本机 Codex 与 Antigravity 会话日志，汇总每日消耗与会话明细",
                    symbolName: "chart.bar.xaxis",
                    accent: GlassPalette.tokensAccent(for: colorScheme)
                ) {
                    Toggle("", isOn: binding(\.tokenUsageEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                GlassSectionDivider()

                GlassSettingRow(
                    "在状态栏显示 Tokens 图标",
                    subtitle: "顶部菜单栏常驻展示今日总量，点击查看会话与额度摘要",
                    symbolName: "menubar.rectangle",
                    accent: GlassPalette.tokensAccent(for: colorScheme)
                ) {
                    Toggle("", isOn: binding(\.showTokensStatusItem))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .glassSectionDisabled(!isEnabled)
            }
        }
    }

    private func antigravitySection(isEnabled: Bool) -> some View {
        let antigravityEnabled = store.settings.antigravityUsageEnabled
        let antigravityAccent = GlassPalette.antigravityAccent(for: colorScheme)
        let quota = tokenUsage.antigravityQuota

        return GlassSection(
            "Antigravity 监控",
            footer: "消耗量只读 ~/.gemini/antigravity-cli/brain 下的 transcript.jsonl（仅覆盖保留会话）；额度通过 agy usage 获取，每 15 分钟自动刷新，窗口重新激活且距上次成功超过 5 分钟时补刷。Antigravity 费用按 Gemini 4 API 价估算，非订阅实际账单。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                GlassSettingRow(
                    "启用 Antigravity 监控",
                    subtitle: "扫描 Antigravity CLI 消耗日志并定期查询订阅剩余额度",
                    symbolName: "sparkles",
                    accent: antigravityAccent
                ) {
                    Toggle("启用 Antigravity 监控", isOn: binding(\.antigravityUsageEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 10) {
                    GlassSectionDivider()

                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("订阅额度来源：agy usage")
                                    .font(.system(size: 12.5, weight: .medium))
                                if let quota, quota.isStale {
                                    GlassStatusBadge(
                                        text: "已过期",
                                        symbolName: "exclamationmark.triangle.fill",
                                        tone: .warning
                                    )
                                }
                            }
                            Text(antigravityQuotaStatusText(quota: quota))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 8)

                        Button {
                            tokenUsage.refreshAntigravityQuota()
                        } label: {
                            HStack(spacing: 5) {
                                if tokenUsage.isFetchingAntigravityQuota {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                Text(tokenUsage.isFetchingAntigravityQuota ? "刷新中…" : "手动刷新额度")
                            }
                        }
                        .controlSize(.small)
                        .glassActionButton()
                        .disabled(!isEnabled || !antigravityEnabled || tokenUsage.isFetchingAntigravityQuota)
                    }
                }
                .glassSectionDisabled(!antigravityEnabled)
            }
            .glassSectionDisabled(!isEnabled)
        }
    }

    private func antigravityQuotaStatusText(quota: AntigravityQuotaSnapshot?) -> String {
        if let quota {
            let timeText = TokenFormatting.dateTime(quota.fetchedAt)
            if quota.isStale {
                let reason = quota.lastError.map { "（\($0)）" } ?? ""
                return "上次成功：\(timeText) · 已过期\(reason) · 15 分钟自动重试"
            }
            return "上次刷新：\(timeText) · 每 15 分钟自动刷新"
        }
        if let error = tokenUsage.antigravityQuotaError {
            return "刷新失败：\(error) · 每 15 分钟自动重试"
        }
        return "尚未获取额度 · 每 15 分钟自动刷新"
    }

    private func alertSection(isEnabled: Bool) -> some View {
        let thresholdRange = AppSettings.tokenUsageQuotaAlertThresholdRange
        let alertsEnabled = store.settings.tokenUsageAlertsEnabled

        return GlassSection(
            "状态栏用量预警",
            footer: "满足任一条件时，菜单栏 Tokens 项会固定变红提醒；额度恢复至阈值 +2% 后自动解除。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                GlassSettingRow(
                    "开启用量预警提醒",
                    subtitle: "监测 ChatGPT 剩余额度过低或今日用量较前 7 日均值异常突增",
                    symbolName: "exclamationmark.triangle",
                    accent: GlassPalette.diskAccent(for: colorScheme)
                ) {
                    Toggle("状态栏用量预警", isOn: binding(\.tokenUsageAlertsEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 10) {
                    GlassSectionDivider()

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("ChatGPT 剩余额度预警阈值")
                                .font(.system(size: 13))
                            Spacer()
                            Text("\(store.settings.tokenUsageQuotaAlertThreshold)%")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .recessedGlassWell(cornerRadius: GlassRadius.pill)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.settings.tokenUsageQuotaAlertThreshold) },
                                set: { value in store.update { $0.tokenUsageQuotaAlertThreshold = Int(value) } }
                            ),
                            in: Double(thresholdRange.lowerBound)...Double(thresholdRange.upperBound),
                            step: 1
                        ) {
                            Text("ChatGPT 剩余额度阈值")
                        }
                        .labelsHidden()
                    }

                    GlassSectionDivider()

                    HStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("用量突增规则：今日全提供方总量严格超过前 7 个自然日有记录日均值的 2 倍（至少需 3 个有记录日）。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .glassSectionDisabled(!alertsEnabled)
            }
            .glassSectionDisabled(!isEnabled)
        }
    }

    private func sourceSection(isEnabled: Bool) -> some View {
        let stats = tokenUsage.snapshot.stats

        return GlassSection(
            "数据来源与维护",
            footer: "全程只读本地文件，不上传任何日志或会话内容；压缩归档（.jsonl.zst）不在重扫范围内。"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("~/.codex/sessions · ~/.gemini/antigravity-cli/brain")
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .recessedGlassWell(cornerRadius: GlassRadius.pill)

                    Button {
                        revealLogDirectory()
                    } label: {
                        Label("打开目录", systemImage: "arrow.up.forward.app")
                    }
                    .controlSize(.small)
                    .glassActionButton()
                    .help("在访达中打开 ~/.codex/sessions")
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 8)],
                    spacing: 8
                ) {
                    statWell(label: "会话文件数", value: "\(stats.fileCount)")
                    statWell(label: "含用量会话", value: "\(stats.filesWithUsage)")
                    statWell(label: "已解析事件", value: "\(stats.parsedEvents)")
                    statWell(
                        label: "上次扫描",
                        value: stats.lastScanAt.map(TokenFormatting.dateTime) ?? "尚未扫描"
                    )
                }

                GlassSectionDivider()

                HStack(spacing: 10) {
                    Button("立即增量扫描") {
                        tokenUsage.scanNow()
                    }
                    .controlSize(.small)
                    .glassActionButton()
                    .disabled(!isEnabled || tokenUsage.isScanning)

                    Button("重新全量扫描…", role: .destructive) {
                        onRequestRescan()
                    }
                    .controlSize(.small)
                    .glassActionButton()
                    .disabled(!isEnabled || tokenUsage.isScanning)

                    if tokenUsage.isScanning {
                        ProgressView()
                            .controlSize(.small)
                        Text("扫描中…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Spacer(minLength: 0)
                        Text("仅在统计异常时使用全量重扫")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func statWell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    private func revealLogDirectory() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sessionsDir = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        let target = FileManager.default.fileExists(atPath: sessionsDir.path)
            ? sessionsDir
            : home.appendingPathComponent(".codex", isDirectory: true)
        NSWorkspace.shared.open(target)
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
