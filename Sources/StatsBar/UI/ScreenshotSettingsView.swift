import AppKit
import SwiftUI

/// Settings → 功能 → 截图.
struct ScreenshotSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore

    @State private var permissionGranted = ScreenCapturePermission.isGranted
    @State private var elementPermissionGranted = ElementCapturePermission.isGranted
    private enum Recorder { case capture, pin }
    @State private var recording: Recorder?
    @State private var errorTarget: Recorder?
    @State private var keyMonitor: Any?
    @State private var hotkeyError: String?

    var body: some View {
        let isEnabled = store.settings.screenshot.enabled
        let accent = GlassPalette.diskAccent(for: colorScheme)

        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: "截图",
                subtitle: "框选截图、标注、长截图与桌面钉图，一键复制或保存",
                symbolName: "viewfinder",
                accent: accent
            ) {
                Toggle(
                    "启用截图",
                    isOn: Binding(
                        get: { store.settings.screenshot.enabled },
                        set: { enabled in store.update { $0.screenshot.enabled = enabled } }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .help("开启或关闭截图与钉图功能")
            }

            VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
                hotkeysSection(accent: accent)
                permissionsSection
                saveLocationSection
            }
            .glassSectionDisabled(!isEnabled)
        }
        .frame(maxWidth: GlassSpacing.readableContentMaxWidth, alignment: .leading)
        .onAppear {
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onChange(of: store.settings.screenshot.enabled) { _, enabled in
            if !enabled {
                stopRecording()
            }
        }
        .onDisappear { stopRecording() }
    }

    private func hotkeysSection(accent: Color) -> some View {
        GlassSection(
            "快捷键",
            footer: "有选区时按钉图快捷键钉当前截图；无截图会话时钉剪贴板图片。快捷键需包含 ⌘ 或 ⌃，与径向菜单三方互斥。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                hotkeyRow(
                    title: "截图",
                    subtitle: "冻结当前显示器画面并进入框选与标注",
                    symbol: "crop",
                    accent: accent,
                    target: .capture,
                    config: store.settings.screenshot.hotkey,
                    issue: store.screenshotHotkeyIssue
                )
                GlassSectionDivider()
                hotkeyRow(
                    title: "钉图",
                    subtitle: "将当前选区或剪贴板图片置顶悬浮于桌面",
                    symbol: "pin",
                    accent: GlassPalette.cpuAccent(for: colorScheme),
                    target: .pin,
                    config: store.settings.screenshot.pinHotkey,
                    issue: store.pinHotkeyIssue
                )
            }
        }
    }

    private var permissionsSection: some View {
        GlassSection("系统权限") {
            VStack(alignment: .leading, spacing: 10) {
                GlassSettingRow(
                    "屏幕录制权限",
                    subtitle: "仅在触发截图时读取屏幕；授权后需退出并重启 StatsBar 生效",
                    symbolName: "rectangle.dashed.badge.record",
                    accent: permissionGranted
                        ? GlassPalette.memoryAccent(for: colorScheme)
                        : GlassPalette.diskAccent(for: colorScheme)
                ) {
                    HStack(spacing: 8) {
                        GlassStatusBadge(
                            text: permissionGranted ? "已授权" : "未授权",
                            symbolName: permissionGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                            tone: permissionGranted ? .positive : .warning
                        )
                        if !permissionGranted {
                            Button("打开系统设置") { ScreenCapturePermission.openSettings() }
                                .controlSize(.small)
                                .glassActionButton()
                        }
                    }
                }

                GlassSectionDivider()

                GlassSettingRow(
                    "辅助功能（元素捕捉）",
                    subtitle: "未授权仍可捕捉窗口；开启后支持 Tab / 滚轮逐级捕捉界面元素",
                    symbolName: "cursorarrow.click.2",
                    accent: elementPermissionGranted
                        ? GlassPalette.memoryAccent(for: colorScheme)
                        : .secondary
                ) {
                    HStack(spacing: 8) {
                        GlassStatusBadge(
                            text: elementPermissionGranted ? "已授权" : "未授权",
                            symbolName: elementPermissionGranted ? "checkmark.circle.fill" : "info.circle.fill",
                            tone: elementPermissionGranted ? .positive : .neutral
                        )
                        if !elementPermissionGranted {
                            Button("打开系统设置") { ElementCapturePermission.openSettings() }
                                .controlSize(.small)
                                .glassActionButton()
                        }
                    }
                }
            }
        }
    }

    private var saveLocationSection: some View {
        let isDefault = store.settings.screenshot.saveDirectory == "~/Pictures"
        return GlassSection(
            "保存位置",
            footer: "目录失效或不可写时自动回退到 ~/Pictures，保存后通过浮层提示实际目录。"
        ) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(store.settings.screenshot.saveDirectory)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(store.settings.screenshot.saveDirectory)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .recessedGlassWell(cornerRadius: GlassRadius.pill)

                Button {
                    revealSaveDirectory()
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .controlSize(.small)
                .glassActionButton()
                .help("在访达中打开目录")

                Button("更改…") {
                    chooseDirectory()
                }
                .controlSize(.small)
                .glassActionButton()

                Button("恢复默认") {
                    store.update { $0.screenshot.saveDirectory = "~/Pictures" }
                }
                .controlSize(.small)
                .glassActionButton()
                .disabled(isDefault)
            }
        }
    }

    private func hotkeyRow(
        title: String,
        subtitle: String,
        symbol: String,
        accent: Color,
        target: Recorder,
        config: HotkeyConfig,
        issue: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GlassSettingRow(
                title,
                subtitle: subtitle,
                symbolName: symbol,
                accent: accent
            ) {
                GlassHotkeyRecorderButton(
                    displayText: config.displayString,
                    isRecording: recording == target
                ) {
                    if recording == target {
                        stopRecording()
                    } else {
                        startRecording(target)
                    }
                }
            }

            if let error = (errorTarget == target ? hotkeyError : nil) ?? issue {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            } else if let warning = config.conflictWarning {
                Text(warning)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func refreshPermissions() {
        permissionGranted = ScreenCapturePermission.isGranted
        elementPermissionGranted = ElementCapturePermission.isGranted
    }

    private func revealSaveDirectory() {
        let expanded = (store.settings.screenshot.saveDirectory as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        NSWorkspace.shared.open(url)
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择保存目录"
        panel.directoryURL = URL(
            fileURLWithPath: (store.settings.screenshot.saveDirectory as NSString).expandingTildeInPath
        )
        if panel.runModal() == .OK, let url = panel.url {
            store.update { $0.screenshot.saveDirectory = url.path }
        }
    }

    private func startRecording(_ target: Recorder) {
        stopRecording()
        hotkeyError = nil
        errorTarget = target
        recording = target
        store.isRecordingHotkey = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if HotkeyConfig.isCancelKey(event.keyCode) {
                hotkeyError = nil
                stopRecording()
                return nil
            }
            let config = HotkeyConfig.from(event: event)
            let error = target == .capture ? store.setScreenshotHotkey(config) : store.setPinHotkey(config)
            if let error {
                hotkeyError = error
                return nil
            }
            hotkeyError = nil
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        recording = nil
        store.isRecordingHotkey = false
    }
}
