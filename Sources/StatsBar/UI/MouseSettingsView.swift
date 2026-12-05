import AppKit
import JayceMouseCore
import SwiftUI

/// Settings → 功能 → 鼠标.
struct MouseSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var controller: MouseController

    @State private var recording: WritableKeyPath<MouseSettings, MouseBinding>?
    @State private var keyMonitor: Any?

    var body: some View {
        let isEnabled = store.settings.mouse.enabled
        let accent = GlassPalette.gptAccent(for: colorScheme)

        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: "鼠标",
                subtitle: "平滑滚轮处理与外接鼠标侧键手势映射",
                symbolName: "computermouse",
                accent: accent
            ) {
                Toggle("启用鼠标功能", isOn: binding(\.enabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .help("开启或关闭全局鼠标滚动与侧键接管")
            }

            permissionSection

            VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
                scrollSection(accent: accent)
                sideButtonsSection(accent: accent)
            }
            .glassSectionDisabled(!isEnabled)
        }
        .frame(maxWidth: GlassSpacing.readableContentMaxWidth, alignment: .leading)
        .onAppear { controller.refresh() }
        .onChange(of: store.settings.mouse.enabled) { _, enabled in
            if !enabled {
                stopRecording()
            }
        }
        .onDisappear { stopRecording() }
    }

    private var permissionSection: some View {
        GlassSection("辅助功能权限") {
            VStack(alignment: .leading, spacing: 8) {
                GlassSettingRow(
                    "鼠标事件接管权限",
                    subtitle: permissionSubtitle,
                    symbolName: "hand.raised",
                    accent: permissionAccent
                ) {
                    HStack(spacing: 8) {
                        GlassStatusBadge(
                            text: permissionBadgeText,
                            symbolName: permissionBadgeSymbol,
                            tone: permissionBadgeTone
                        )
                        if controller.status == .unauthorized {
                            Button("授权辅助功能…") {
                                controller.requestPermission()
                            }
                            .controlSize(.small)
                            .glassActionButton()
                        } else if controller.status == .tapFailed {
                            Button("重试") {
                                controller.refresh(retryTap: true)
                            }
                            .controlSize(.small)
                            .glassActionButton()
                        }
                    }
                }
            }
        }
    }

    private func scrollSection(accent: Color) -> some View {
        let scrollActive = store.settings.mouse.scrollEnabled && !store.settings.mouse.scrollPaused

        return GlassSection(
            "滚动处理",
            footer: "仅对外接鼠标离散滚轮生效，触控板连续滚动事件将原生透传。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                GlassSettingRow(
                    "启用平滑滚动",
                    subtitle: "模拟触控板惯性阻尼，让普通鼠标滚轮更丝滑",
                    symbolName: "arrow.up.and.down.circle",
                    accent: accent
                ) {
                    Toggle(
                        "启用平滑滚动",
                        isOn: Binding(
                            get: { store.settings.mouse.scrollEnabled && !store.settings.mouse.scrollPaused },
                            set: { enabled in
                                store.update { settings in
                                    settings.mouse.scrollEnabled = enabled
                                    settings.mouse.scrollPaused = false
                                }
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 10) {
                    GlassSectionDivider()

                    GlassSettingRow(
                        "反转滚动方向",
                        subtitle: "单独翻转鼠标滚轮方向，不影响触控板自然滚动",
                        symbolName: "arrow.up.arrow.down",
                        accent: .secondary
                    ) {
                        Toggle("反转滚动方向", isOn: binding(\.reverseDirection))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }

                    GlassSectionDivider()

                    GlassSettingRow(
                        "平滑档位",
                        subtitle: "数值越高动量滑行越柔和",
                        symbolName: "waveform.path",
                        accent: .secondary
                    ) {
                        Picker("平滑档位", selection: binding(\.smoothness)) {
                            ForEach(ScrollSmoothness.allCases, id: \.self) { level in
                                Text(level.title).tag(level)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 184)
                    }
                }
                .glassSectionDisabled(!scrollActive)
            }
        }
    }

    private func sideButtonsSection(accent: Color) -> some View {
        let buttonsEnabled = store.settings.mouse.buttonsEnabled

        return GlassSection(
            "侧键手势",
            footer: "默认拖拽支持上下调度中心 / App Exposé 与左右切换桌面空间；向下拖拽需在系统设置中开启「应用程序 Exposé」手势。"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                GlassSettingRow(
                    "启用侧键映射",
                    subtitle: "接管鼠标前进/后退侧键，支持单击、按住与按住拖动",
                    symbolName: "button.programmable",
                    accent: accent
                ) {
                    Toggle("启用侧键映射", isOn: binding(\.buttonsEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 12) {
                    GlassSectionDivider()

                    GlassSettingRow(
                        "拖动时固定光标",
                        subtitle: "按住侧键触发拖拽手势期间锁定指针位置，松手后恢复",
                        symbolName: "cursorarrow.and.square.on.square.dashed",
                        accent: .secondary
                    ) {
                        Toggle("拖动时固定光标", isOn: binding(\.freezeCursorDuringDrag))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }

                    GlassSectionDivider()

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            buttonSettingsCard(
                                title: "后退键",
                                subtitle: "侧键 4 / Back",
                                symbol: "arrow.backward.circle",
                                keyPath: \.backButton
                            )
                            buttonSettingsCard(
                                title: "前进键",
                                subtitle: "侧键 5 / Forward",
                                symbol: "arrow.forward.circle",
                                keyPath: \.forwardButton
                            )
                        }

                        VStack(spacing: 12) {
                            buttonSettingsCard(
                                title: "后退键",
                                subtitle: "侧键 4 / Back",
                                symbol: "arrow.backward.circle",
                                keyPath: \.backButton
                            )
                            buttonSettingsCard(
                                title: "前进键",
                                subtitle: "侧键 5 / Forward",
                                symbol: "arrow.forward.circle",
                                keyPath: \.forwardButton
                            )
                        }
                    }
                }
                .glassSectionDisabled(!buttonsEnabled)
            }
        }
    }

    private func buttonSettingsCard(
        title: String,
        subtitle: String,
        symbol: String,
        keyPath: WritableKeyPath<MouseSettings, MouseButtonSettings>
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GlassPalette.gptAccent(for: colorScheme))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            GlassSectionDivider()

            effectRow(.click, keyPath.appending(path: \.click))
            effectRow(.hold, keyPath.appending(path: \.hold))
            effectRow(.drag, keyPath.appending(path: \.drag))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recessedGlassWell(cornerRadius: GlassRadius.control)
    }

    private func effectRow(
        _ gesture: ButtonGesture,
        _ keyPath: WritableKeyPath<MouseSettings, MouseBinding>
    ) -> some View {
        let title = EffectCatalog.title(for: gesture)
        let configured = store.settings.mouse[keyPath: keyPath]
        return VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Picker(title, selection: binding(keyPath.appending(path: \.effect))) {
                    ForEach(EffectCatalog.choices(for: gesture), id: \.self) { effect in
                        Text(EffectCatalog.title(for: effect)).tag(effect)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if configured.effect == .shortcut {
                GlassHotkeyRecorderButton(
                    displayText: configured.shortcut.map(KeyNames.describe) ?? "点击录制快捷键…",
                    isRecording: recording == keyPath
                ) {
                    if recording == keyPath {
                        stopRecording()
                    } else {
                        startRecording(keyPath)
                    }
                }
            }
        }
        .onChange(of: configured.effect) { _, effect in
            if effect != .shortcut, recording == keyPath {
                stopRecording()
            }
        }
    }

    private var permissionSubtitle: String {
        switch controller.status {
        case .authorized:
            return "已在系统设置的「辅助功能」中授权，可正常监听鼠标事件"
        case .unauthorized:
            return "请在系统设置的「辅助功能」中允许 StatsBar，以启用平滑滚动与侧键手势"
        case .tapFailed:
            return "鼠标事件监听启动失败，可尝试点击右侧重试或重新开关辅助功能权限"
        }
    }

    private var permissionBadgeText: String {
        switch controller.status {
        case .authorized: return "已授权"
        case .unauthorized: return "未授权"
        case .tapFailed: return "启动失败"
        }
    }

    private var permissionBadgeSymbol: String {
        switch controller.status {
        case .authorized: return "checkmark.circle.fill"
        case .unauthorized: return "exclamationmark.triangle.fill"
        case .tapFailed: return "xmark.octagon.fill"
        }
    }

    private var permissionBadgeTone: GlassStatusBadge.Tone {
        switch controller.status {
        case .authorized: return .positive
        case .unauthorized: return .warning
        case .tapFailed: return .critical
        }
    }

    private var permissionAccent: Color {
        switch controller.status {
        case .authorized: return GlassPalette.memoryAccent(for: colorScheme)
        case .unauthorized: return GlassPalette.diskAccent(for: colorScheme)
        case .tapFailed: return Color(red: 1, green: 69 / 255, blue: 58 / 255)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<MouseSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings.mouse[keyPath: keyPath] },
            set: { value in store.update { $0.mouse[keyPath: keyPath] = value } }
        )
    }

    private func startRecording(_ keyPath: WritableKeyPath<MouseSettings, MouseBinding>) {
        stopRecording()
        recording = keyPath
        store.isRecordingHotkey = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if !HotkeyConfig.isCancelKey(event.keyCode) {
                let modifiers = ModifierMask(rawValue: UInt64(event.modifierFlags.rawValue)).intersection(.all)
                store.update {
                    $0.mouse[keyPath: keyPath].shortcut = KeyCombo(
                        keyCode: event.keyCode,
                        modifiers: modifiers
                    )
                }
            }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        guard let keyMonitor else { return }
        NSEvent.removeMonitor(keyMonitor)
        self.keyMonitor = nil
        recording = nil
        store.isRecordingHotkey = false
    }
}
