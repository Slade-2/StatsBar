import AppKit
import SwiftUI

struct NetworkIPInfoCard: View {
    @State private var info = NetworkIPInfo()
    @State private var copiedRow: String?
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
                row("公网 IP", value: nil)
            }
        }
        .onAppear { info = NetworkIPInfo.read() }
        .onReceive(refresh) { _ in info = NetworkIPInfo.read() }
    }

    private func row(_ label: String, value: String?) -> some View {
        let displayedValue = value ?? "—"
        return Button {
            guard value != nil, displayedValue != "—" else { return }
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
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(value == nil || displayedValue == "—")
    }
}
