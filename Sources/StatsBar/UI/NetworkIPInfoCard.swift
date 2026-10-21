import Combine
import AppKit
import SwiftUI

struct NetworkIPInfoCard: View {
    @ObservedObject private var publicIP = PublicIPStore.shared
    @State private var info = NetworkIPInfo()
    @State private var copiedRow: String?
    @State private var visibilityID = UUID()
    private let refresh = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        DetailCardContainer(
            accent: DashboardTheme.network,
            title: "IP 信息",
            systemImage: "network",
            summaryLabel: nil,
            summaryValue: nil
        ) {
            VStack(spacing: 3) {
                row("接口", value: info.interface)
                row("局域网 IP", value: info.localIPv4)
                row("子网掩码", value: info.subnetMask)
                row("网关", value: info.gateway)
                row("DNS", value: info.dns)
                if let ipv6 = info.localIPv6 {
                    row("IPv6", value: ipv6)
                }
                row("公网 IP", value: publicIP.failed ? "获取失败" : publicIP.ipv4,
                    refreshable: true)
                if let ipv6 = publicIP.ipv6 {
                    row("公网 IPv6", value: ipv6)
                }
            }
        }
        .onAppear {
            updateLocalInfo()
            publicIP.show(visibilityID)
        }
        .onDisappear { publicIP.hide(visibilityID) }
        .onReceive(refresh) { _ in updateLocalInfo() }
    }

    private func updateLocalInfo() {
        info = NetworkIPInfo.read()
        publicIP.setNetworkAvailable(info.interface != nil)
    }

    private func row(_ label: String, value: String?, refreshable: Bool = false) -> some View {
        let displayedValue = value ?? "—"
        return HStack(spacing: 3) {
            Button {
                guard value != nil, displayedValue != "—", displayedValue != "获取失败" else {
                    return
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(displayedValue, forType: .string)
                copiedRow = label
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if copiedRow == label { copiedRow = nil }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(displayedValue)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if copiedRow == label {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.green)
                    }
                }
                .padding(.leading, 7)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(value == nil || displayedValue == "—" || displayedValue == "获取失败")
            if refreshable {
                Button { publicIP.refresh(force: true) } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("重新获取公网 IP")
            } else {
                Color.clear.frame(width: 7, height: 1)
            }
        }
    }
}
