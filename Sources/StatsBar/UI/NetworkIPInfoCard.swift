import AppKit
import Combine
import SwiftUI

struct NetworkIPInfoCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var publicIP = PublicIPStore.shared

    @State private var info = NetworkIPInfo()
    @State private var copiedRow: String?
    @State private var hoveredRow: String?
    @State private var isRefreshHovered = false
    @State private var visibilityID = UUID()
    private let refresh = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        DetailCardContainer(
            accent: GlassPalette.networkAccent(for: colorScheme),
            title: "IP 信息",
            systemImage: "network",
            summaryLabel: nil,
            summaryValue: nil
        ) {
            VStack(spacing: 2) {
                row("接口", value: info.interface)
                row("局域网 IP", value: info.localIPv4)
                row("子网掩码", value: info.subnetMask)
                row("网关", value: info.gateway)
                row("DNS", value: info.dns)
                if let ipv6 = info.localIPv6 {
                    row("IPv6", value: ipv6)
                }
                row(
                    "公网 IP",
                    value: publicIP.failed ? "获取失败" : publicIP.ipv4,
                    refreshable: true
                )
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
        let isCopyable = value != nil && displayedValue != "—" && displayedValue != "获取失败"
        let isHovered = hoveredRow == label && isCopyable
        let isCopied = copiedRow == label

        return HStack(spacing: 4) {
            Button {
                guard isCopyable else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(displayedValue, forType: .string)
                withAnimation(.easeOut(duration: 0.15)) {
                    copiedRow = label
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if copiedRow == label {
                        withAnimation(.easeOut(duration: 0.15)) {
                            copiedRow = nil
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if isCopied {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                            Text("已复制")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(GlassPalette.memoryAccent(for: colorScheme))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            GlassPalette.memoryAccent(for: colorScheme)
                                .opacity(colorScheme == .dark ? 0.18 : 0.13),
                            in: Capsule()
                        )
                    } else {
                        Text(displayedValue)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(displayedValue == "获取失败" ? .orange : .primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if isHovered {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    isHovered ? GlassPalette.zebraRowFill(for: colorScheme) : Color.clear,
                    in: RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!isCopyable)
            .help(isCopyable ? "点击复制 \(label)" : "")
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    if hovering {
                        hoveredRow = label
                    } else if hoveredRow == label {
                        hoveredRow = nil
                    }
                }
            }

            if refreshable {
                Button {
                    publicIP.refresh(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isRefreshHovered ? Color.primary : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            isRefreshHovered
                                ? GlassPalette.recessedWellFill(for: colorScheme)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("重新获取公网 IP")
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isRefreshHovered = hovering
                    }
                }
            }
        }
    }
}
