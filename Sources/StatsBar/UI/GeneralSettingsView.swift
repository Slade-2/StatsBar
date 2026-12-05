import AppKit
import SwiftUI

/// App-level settings ("其他 → 通用"): app identity, update check, launch at login, and global reset.
struct GeneralSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore

    @StateObject private var launchAtLogin = LaunchAtLoginModel()
    @StateObject private var updates = UpdateCheckModel()
    @State private var isConfirmingResetAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: "通用",
                subtitle: "应用版本、开机自启、更新检查与全局数据重置",
                symbolName: "gearshape",
                accent: .secondary
            )

            appHeroSection
            startupSection
            dangerZoneSection
        }
        .frame(maxWidth: GlassSpacing.readableContentMaxWidth, alignment: .leading)
        .onAppear {
            launchAtLogin.refresh()
        }
        .alert("确定恢复全部默认设置？", isPresented: $isConfirmingResetAll) {
            Button("取消", role: .cancel) {}
            Button("全部恢复默认", role: .destructive) {
                for item in store.settings.radialLauncher.pinnedItems {
                    LauncherIconStore.removeCustomIcon(for: item.id)
                }
                store.reset()
            }
        } message: {
            Text("此操作会重置全部功能设置（包括状态栏项目、弹窗卡片顺序、径向菜单条目与自定义图标、截图热键与路径、Tokens 预警及鼠标映射），且无法撤销。")
        }
    }

    private var appHeroSection: some View {
        GlassSection(
            accent: GlassPalette.cpuAccent(for: colorScheme),
            padding: 18
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    appIconBadge

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("StatsBar")
                                .font(.system(size: 18, weight: .semibold))
                            Text("v\(AppVersion.displayString)")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .recessedGlassWell(cornerRadius: GlassRadius.pill)
                        }
                        Text("原生 macOS 状态栏硬件监控、径向启动器、截图钉图与 Tokens 统计工具")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 8) {
                        if updates.isChecking {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Button("检查更新") {
                            Task { await updates.check() }
                        }
                        .glassActionButton()
                        .disabled(updates.isChecking)
                    }
                }

                if !updates.statusText.isEmpty || updates.action != nil {
                    GlassSectionDivider()
                    HStack(spacing: 10) {
                        if !updates.statusText.isEmpty {
                            GlassStatusBadge(
                                text: updates.statusText,
                                symbolName: updates.badgeSymbol,
                                tone: updates.badgeTone
                            )
                        }
                        Spacer()
                        if let action = updates.action {
                            Button(action.title) {
                                NSWorkspace.shared.open(action.url)
                            }
                            .controlSize(.small)
                            .glassActionButton(prominent: updates.isUpdateAvailable)
                        }
                    }
                }
            }
        }
    }

    private var appIconBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(GlassPalette.cpuAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.22 : 0.14))
                .blur(radius: 10)
                .frame(width: 48, height: 48)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.15), radius: 6, y: 2)
        }
    }

    private var startupSection: some View {
        GlassSection("系统集成") {
            VStack(alignment: .leading, spacing: 8) {
                GlassSettingRow(
                    "登录时自动启动 StatsBar",
                    subtitle: "开机进入桌面后自动在菜单栏驻留监控",
                    symbolName: "power.circle",
                    accent: GlassPalette.memoryAccent(for: colorScheme)
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { launchAtLogin.setEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!launchAtLogin.isSupported)
                }

                if let message = launchAtLogin.message {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(launchAtLogin.messageIsError ? .red : .secondary)
                }
            }
        }
    }

    private var dangerZoneSection: some View {
        GlassSection(
            "数据与重置",
            footer: "历史性能采样库与已扫描的 Tokens 日志聚合不会被删除，仅还原界面与功能偏好设置。"
        ) {
            GlassSettingRow(
                "恢复全部默认设置",
                subtitle: "将所有状态栏监控、径向菜单、截图、Tokens 与鼠标配置还原至初始状态",
                symbolName: "arrow.counterclockwise",
                accent: Color(red: 1, green: 69 / 255, blue: 58 / 255)
            ) {
                Button("恢复全部默认…", role: .destructive) {
                    isConfirmingResetAll = true
                }
                .glassActionButton()
            }
        }
    }
}

@MainActor
final class UpdateCheckModel: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case updateAvailable(version: String, releasePageURL: URL?)
        case unavailable
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    var isChecking: Bool { state == .checking }

    var isUpdateAvailable: Bool {
        if case .updateAvailable = state { return true }
        return false
    }

    var statusText: String {
        switch state {
        case .idle, .checking:
            return ""
        case .upToDate:
            return "已是最新版本"
        case .updateAvailable(let version, _):
            let trimmed = version.hasPrefix("v") || version.hasPrefix("V")
                ? String(version.dropFirst())
                : version
            return "发现新版本 v\(trimmed)"
        case .unavailable:
            return "暂时无法检查更新"
        case .failed(let reason):
            return "检查失败：\(reason)"
        }
    }

    var badgeSymbol: String {
        switch state {
        case .upToDate: return "checkmark.circle.fill"
        case .updateAvailable: return "arrow.down.circle.fill"
        case .unavailable: return "exclamationmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .idle, .checking: return "info.circle"
        }
    }

    var badgeTone: GlassStatusBadge.Tone {
        switch state {
        case .upToDate: return .positive
        case .updateAvailable: return .positive
        case .unavailable: return .warning
        case .failed: return .critical
        case .idle, .checking: return .neutral
        }
    }

    var action: (title: String, url: URL)? {
        switch state {
        case .updateAvailable(_, let releasePageURL):
            return ("打开下载页", releasePageURL ?? UpdateChecker.releasesPageURL)
        case .unavailable:
            return ("打开仓库", UpdateChecker.repositoryURL)
        default:
            return nil
        }
    }

    func check() async {
        guard !isChecking else { return }
        state = .checking
        let result = await UpdateChecker.checkLatestRelease(
            currentVersion: AppVersion.short
        )
        switch result {
        case .upToDate:
            state = .upToDate
        case .updateAvailable(let version, let releasePageURL):
            state = .updateAvailable(version: version, releasePageURL: releasePageURL)
        case .unavailable:
            state = .unavailable
        case .failed(let reason):
            state = .failed(reason)
        }
    }
}
