import AppKit
import JayceMouseCore
import SwiftUI

struct MouseSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var controller: MouseController
    @State private var recording: WritableKeyPath<MouseSettings, MouseBinding>?
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("鼠标")
                .font(.system(size: 22, weight: .semibold))

            GroupBox("开关") {
                toggle("启用鼠标功能", \.enabled)
                    .padding(6)
            }

            GroupBox("辅助功能权限") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(
                            controller.status == .unauthorized ? "未授权" : "已授权",
                            systemImage: controller.status == .unauthorized ? "exclamationmark.circle" : "checkmark.circle"
                        )
                        Spacer()
                        if controller.status == .unauthorized, store.settings.mouse.enabled {
                            Button("授权辅助功能…") { controller.requestPermission() }
                        }
                    }
                    if controller.status == .unauthorized {
                        Text("启用后，在系统设置的「辅助功能」中允许 StatsBar。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else if controller.status == .tapFailed {
                        HStack {
                            Text("鼠标事件监听启动失败。")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                            Spacer()
                            Button("重试") { controller.refresh(retryTap: true) }
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("滚动") {
                VStack(spacing: 9) {
                    toggle("启用滚动处理", \.scrollEnabled)
                    toggle("反转滚动方向", \.reverseDirection)
                    HStack {
                        Text("平滑档位")
                        Spacer()
                        Picker("平滑档位", selection: binding(\.smoothness)) {
                            ForEach(ScrollSmoothness.allCases, id: \.self) { level in
                                Text(level.title).tag(level)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 160)
                    }
                    toggle("暂停滚动处理", \.scrollPaused)
                }
                .padding(6)
            }

            GroupBox("侧键") {
                VStack(alignment: .leading, spacing: 10) {
                    toggle("启用侧键", \.buttonsEnabled)
                    toggle("拖动时固定光标", \.freezeCursorDuringDrag)
                    Divider()
                    buttonSettings("后退键", \.backButton)
                    Divider()
                    buttonSettings("前进键", \.forwardButton)
                }
                .padding(6)
            }
        }
        .frame(width: 330, alignment: .leading)
        .onAppear { controller.refresh() }
        .onDisappear { stopRecording() }
    }

    private func toggle(_ title: String, _ keyPath: WritableKeyPath<MouseSettings, Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: binding(keyPath))
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func buttonSettings(
        _ title: String,
        _ keyPath: WritableKeyPath<MouseSettings, MouseButtonSettings>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            effectRow(.click, keyPath.appending(path: \.click))
            effectRow(.hold, keyPath.appending(path: \.hold))
            effectRow(.drag, keyPath.appending(path: \.drag))
        }
    }

    private func effectRow(_ gesture: ButtonGesture, _ keyPath: WritableKeyPath<MouseSettings, MouseBinding>) -> some View {
        let title = EffectCatalog.title(for: gesture)
        let configured = store.settings.mouse[keyPath: keyPath]
        return VStack(alignment: .trailing, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Picker(title, selection: binding(keyPath.appending(path: \.effect))) {
                    ForEach(EffectCatalog.choices(for: gesture), id: \.self) { effect in
                        Text(EffectCatalog.title(for: effect)).tag(effect)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if configured.effect == .shortcut {
                Button {
                    if recording == keyPath { stopRecording() }
                    else { startRecording(keyPath) }
                } label: {
                    Text(recording == keyPath ? "请按下快捷键…（Esc 取消）" : configured.shortcut.map(KeyNames.describe) ?? "录制快捷键…")
                }
            }
        }
        .onChange(of: configured.effect) { _, effect in
            if effect != .shortcut, recording == keyPath { stopRecording() }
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
                store.update { $0.mouse[keyPath: keyPath].shortcut = KeyCombo(keyCode: event.keyCode, modifiers: modifiers) }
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
