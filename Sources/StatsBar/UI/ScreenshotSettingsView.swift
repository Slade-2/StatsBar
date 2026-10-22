import AppKit
import SwiftUI

struct ScreenshotSettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var permissionGranted = ScreenCapturePermission.isGranted
    @State private var elementPermissionGranted = ElementCapturePermission.isGranted
    private enum Recorder { case capture, pin }
    @State private var recording: Recorder?
    @State private var errorTarget: Recorder?
    @State private var keyMonitor: Any?
    @State private var hotkeyError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("截图")
                    .font(.system(size: 22, weight: .semibold))
                Text("拖拽选区截图，复制、保存或钉在桌面上")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            GroupBox("开关") {
                HStack {
                    Text("启用截图")
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.settings.screenshot.enabled },
                        set: { enabled in store.update { $0.screenshot.enabled = enabled } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(6)
            }
            GroupBox("快捷键") {
                VStack(alignment: .leading, spacing: 12) {
                    hotkeyRow("截图", target: .capture, config: store.settings.screenshot.hotkey, issue: store.screenshotHotkeyIssue)
                    hotkeyRow("钉图", target: .pin, config: store.settings.screenshot.pinHotkey, issue: store.pinHotkeyIssue)
                    Text("有选区时钉当前截图；没有截图会话时钉剪贴板图片。需包含 ⌘ 或 ⌃，三个功能的快捷键不能重复。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.padding(6)
            }
            GroupBox("屏幕录制权限") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(permissionGranted ? "已授权" : "未授权", systemImage: permissionGranted ? "checkmark.circle" : "exclamationmark.circle")
                        Spacer()
                        if !permissionGranted {
                            Button("打开系统设置") { ScreenCapturePermission.openSettings() }
                        }
                    }
                    Text("仅在截图时读取屏幕。授权后需退出并重新启动 StatsBar，权限才能生效。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(6)
            }
            GroupBox("元素捕捉") {
                HStack {
                    Text(elementPermissionGranted ? "辅助功能已授权" : "辅助功能未授权")
                    Spacer()
                    if !elementPermissionGranted {
                        Button("在系统设置中开启") { ElementCapturePermission.openSettings() }
                    }
                }.padding(6)
                Text("未授权时仍可捕捉窗口；元素层级仅在授权后可用。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            GroupBox("保存位置") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(store.settings.screenshot.saveDirectory)
                            .font(.system(size: 12)).textSelection(.enabled).lineLimit(2)
                        Spacer()
                        Button("更改…") { chooseDirectory() }
                        Button("恢复默认") { store.update { $0.screenshot.saveDirectory = "~/Pictures" } }
                    }
                    Text("目录失效或不可写时回退到 ~/Pictures，保存后提示实际目录。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.padding(6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            permissionGranted = ScreenCapturePermission.isGranted
            elementPermissionGranted = ElementCapturePermission.isGranted
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionGranted = ScreenCapturePermission.isGranted
            elementPermissionGranted = ElementCapturePermission.isGranted
        }
        .onDisappear { stopRecording() }
    }

    private func hotkeyRow(_ title: String, target: Recorder, config: HotkeyConfig, issue: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Button {
                    if recording == target { stopRecording() }
                    else { startRecording(target) }
                } label: {
                    Text(recording == target ? "请按下快捷键…（Esc 取消）" : config.displayString)
                        .frame(minWidth: 120)
                }
            }
            if let error = (errorTarget == target ? hotkeyError : nil) ?? issue {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            } else if let warning = config.conflictWarning {
                Text(warning).font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.prompt = "选择保存目录"
        panel.directoryURL = URL(fileURLWithPath: (store.settings.screenshot.saveDirectory as NSString).expandingTildeInPath)
        if panel.runModal() == .OK, let url = panel.url { store.update { $0.screenshot.saveDirectory = url.path } }
    }

    private func startRecording(_ target: Recorder) {
        stopRecording()
        hotkeyError = nil; errorTarget = target
        recording = target; store.isRecordingHotkey = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if HotkeyConfig.isCancelKey(event.keyCode) {
                hotkeyError = nil; stopRecording(); return nil
            }
            let config = HotkeyConfig.from(event: event)
            let error = target == .capture ? store.setScreenshotHotkey(config) : store.setPinHotkey(config)
            if let error { hotkeyError = error; return nil }
            hotkeyError = nil; stopRecording(); return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil; recording = nil; store.isRecordingHotkey = false
    }
}
