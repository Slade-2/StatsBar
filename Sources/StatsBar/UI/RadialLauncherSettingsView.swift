import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings → 功能 → 径向菜单.
struct RadialLauncherSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore

    @State private var isAddingWebItem = false
    @State private var webItemName = ""
    @State private var webItemURL = ""
    @State private var isRecordingHotkey = false
    @State private var hotkeyMonitor: Any?
    @State private var hotkeyError: String?

    var body: some View {
        let isEnabled = store.settings.radialLauncher.enabled

        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: "径向菜单",
                subtitle: "按住全局快捷键在光标处唤出液态玻璃圆环启动器",
                symbolName: "circle.hexagongrid",
                accent: GlassPalette.gpuAccent(for: colorScheme)
            ) {
                Toggle(
                    "启用径向菜单",
                    isOn: Binding(
                        get: { store.settings.radialLauncher.enabled },
                        set: { enabled in
                            store.update { $0.radialLauncher.enabled = enabled }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .help("开启或关闭径向菜单")
            }

            VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
                hotkeySection

                RadialRingEditorView(
                    store: store,
                    onRequestAddApplication: addApplication,
                    onRequestAddWeb: {
                        webItemName = ""
                        webItemURL = ""
                        isAddingWebItem = true
                    }
                )
            }
            .glassSectionDisabled(!isEnabled)
        }
        .sheet(isPresented: $isAddingWebItem) {
            webItemSheet
        }
        .onDisappear {
            stopHotkeyRecording()
        }
        .onChange(of: store.settings.radialLauncher.enabled) { _, enabled in
            if !enabled {
                stopHotkeyRecording()
            }
        }
    }

    private var hotkeySection: some View {
        GlassSection(
            "启动快捷键",
            footer: isRecordingHotkey
                ? "请按下包含 ⌘ 或 ⌃ 的组合键；按 Esc 取消录制。"
                : "快捷键需包含 ⌘ 或 ⌃，并与截图、钉图快捷键保持互斥。"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                GlassSettingRow(
                    "全局呼出快捷键",
                    subtitle: "按住呼出圆环，松开即启动悬停条目",
                    symbolName: "command",
                    accent: GlassPalette.gpuAccent(for: colorScheme)
                ) {
                    GlassHotkeyRecorderButton(
                        displayText: store.settings.radialLauncher.hotkey.displayString,
                        isRecording: isRecordingHotkey
                    ) {
                        if isRecordingHotkey {
                            stopHotkeyRecording()
                        } else {
                            startHotkeyRecording()
                        }
                    }
                }

                if let hotkeyError {
                    Text(hotkeyError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                } else if let warning = store.settings.radialLauncher.hotkey.conflictWarning {
                    Text(warning)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var webItemSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.15))
                    Image(systemName: "globe")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text("添加网页")
                        .font(.system(size: 15, weight: .semibold))
                    Text("自动抓取站点图标，添加到圆环启动器")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("名称")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("例如 GitHub", text: $webItemName)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("网址")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("例如 github.com", text: $webItemURL)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if normalizedWebURL != nil && !trimmedWebItemName.isEmpty {
                                addWebItem()
                            }
                        }
                }

                if !webItemURL.isEmpty && normalizedWebURL == nil {
                    Text("请输入有效的网址（支持 http / https）")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }

            HStack {
                Spacer()
                Button("取消") {
                    isAddingWebItem = false
                }
                .keyboardShortcut(.cancelAction)
                .glassActionButton()

                Button("添加") {
                    addWebItem()
                }
                .keyboardShortcut(.defaultAction)
                .glassActionButton(prominent: true)
                .disabled(normalizedWebURL == nil || trimmedWebItemName.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 360)
    }

    private func startHotkeyRecording() {
        guard hotkeyMonitor == nil else { return }
        hotkeyError = nil
        isRecordingHotkey = true
        store.isRecordingHotkey = true
        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleHotkeyRecording(event)
            return nil
        }
    }

    private func stopHotkeyRecording() {
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
        }
        hotkeyMonitor = nil
        isRecordingHotkey = false
        store.isRecordingHotkey = false
    }

    private func handleHotkeyRecording(_ event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) {
            hotkeyError = nil
            stopHotkeyRecording()
            return
        }

        let config = HotkeyConfig.from(event: event)
        if let message = config.rejectionMessage {
            hotkeyError = message
            return
        }

        if let message = store.setRadialHotkey(config) {
            hotkeyError = message
            return
        }
        hotkeyError = nil
        stopHotkeyRecording()
    }

    private var trimmedWebItemName: String {
        webItemName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedWebURL: URL? {
        Self.normalizedWebURL(from: webItemURL)
    }

    private static func normalizedWebURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    private func addWebItem() {
        guard let url = normalizedWebURL else { return }
        let item = PinnedLaunchItem(
            name: trimmedWebItemName,
            kind: .web(url: url)
        )
        appendRadialItem(item)
        isAddingWebItem = false
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.prompt = "添加"
        panel.message = "选择一个应用"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let item = Self.makeApplicationItem(from: url) else { return }
        appendRadialItem(item)
    }

    private func appendRadialItem(_ item: PinnedLaunchItem) {
        store.update { settings in
            guard settings.radialLauncher.pinnedItems.count
                < RadialLauncherSettings.maxItemCount else { return }
            settings.radialLauncher.pinnedItems.append(item)
        }
    }

    private static func makeApplicationItem(from url: URL) -> PinnedLaunchItem? {
        var bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        if bookmark == nil {
            bookmark = try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        guard let data = bookmark else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return PinnedLaunchItem(name: name, kind: .app(bookmark: data))
    }
}
