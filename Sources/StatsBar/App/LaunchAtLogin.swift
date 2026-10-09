import Combine
import Foundation
import ServiceManagement

/// Launch-at-login state backed by `SMAppService.mainApp`; nothing is stored
/// in `AppSettings` — the service status is the single source of truth.
@MainActor
final class LaunchAtLoginModel: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var isSupported: Bool
    @Published private(set) var message: String?
    @Published private(set) var messageIsError = false

    init() {
        isSupported = Bundle.main.bundleURL.pathExtension == "app"
        refresh()
    }

    /// Re-reads `SMAppService.mainApp.status` — e.g. after the user approves
    /// the login item in System Settings.
    func refresh() {
        messageIsError = false
        guard isSupported else {
            isEnabled = false
            message = "当前未以 .app 形式运行，无法设置开机自启"
            return
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            isEnabled = true
            message = nil
        case .requiresApproval:
            isEnabled = true
            message = "已在系统设置中等待允许（通用 → 登录项）"
        case .notRegistered, .notFound:
            isEnabled = false
            message = nil
        @unknown default:
            isEnabled = false
            message = nil
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard isSupported else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
        } catch {
            refresh()
            message = "设置失败：\(error.localizedDescription)"
            messageIsError = true
        }
    }
}
