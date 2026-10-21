import AppKit
import SwiftUI

struct ScreenshotSettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var permissionGranted = ScreenCapturePermission.isGranted
    @State private var isRecording = false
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
            GroupBox("启动快捷键") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("全局快捷键")
                        Spacer()
                        Button {
                            if isRecording { stopRecording() }
                            else { startRecording() }
                        } label: {
                            Text(isRecording ? "请按下快捷键…（Esc 取消）" : store.settings.screenshot.hotkey.displayString)
                                .frame(minWidth: 120)
                        }
                    }
                    if let error = hotkeyError ?? store.screenshotHotkeyIssue {
                        Text(error).font(.system(size: 11)).foregroundStyle(.red)
                    } else if let warning = store.settings.screenshot.hotkey.conflictWarning {
                        Text(warning).font(.system(size: 11)).foregroundStyle(.orange)
                    } else if isRecording {
                        Text("需包含 ⌘ 或 ⌃；按 Esc 取消")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(6)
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
            Text("保存位置：~/Pictures")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { permissionGranted = ScreenCapturePermission.isGranted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionGranted = ScreenCapturePermission.isGranted
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        guard keyMonitor == nil else { return }
        hotkeyError = nil
        isRecording = true
        store.isRecordingHotkey = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if HotkeyConfig.isCancelKey(event.keyCode) {
                hotkeyError = nil
                stopRecording()
                return nil
            }
            let config = HotkeyConfig.from(event: event)
            if let error = store.setScreenshotHotkey(config) {
                hotkeyError = error
                return nil
            }
            hotkeyError = nil
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        isRecording = false
        store.isRecordingHotkey = false
    }
}
