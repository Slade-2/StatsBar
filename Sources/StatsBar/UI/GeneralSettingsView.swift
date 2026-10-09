import AppKit
import SwiftUI

/// App-level settings ("其他 → 通用"): version, launch at login and update check.
struct GeneralSettingsView: View {
    @StateObject private var launchAtLogin = LaunchAtLoginModel()
    @StateObject private var updates = UpdateCheckModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("通用")
                    .font(.system(size: 22, weight: .semibold))
                Text("版本、开机自启与更新检查")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            GroupBox("版本") {
                HStack {
                    Text("版本号")
                    Spacer()
                    Text(AppVersion.displayString)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("开机自启") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("登录时自动启动 StatsBar")
                        Spacer()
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
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("更新") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Button("检查更新") {
                            Task { await updates.check() }
                        }
                        .disabled(updates.isChecking)
                        if updates.isChecking {
                            ProgressView()
                                .controlSize(.small)
                        }
                        if !updates.statusText.isEmpty {
                            Text(updates.statusText)
                                .font(.system(size: 12))
                                .foregroundStyle(updates.statusIsError ? .red : .secondary)
                        }
                    }
                    if let action = updates.action {
                        Button(action.title) {
                            NSWorkspace.shared.open(action.url)
                        }
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            launchAtLogin.refresh()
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

    var statusIsError: Bool {
        switch state {
        case .failed:
            return true
        default:
            return false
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
