import SwiftUI

struct PopoverView: View {
    @ObservedObject var monitor: SystemMonitor

    private let cardCornerRadius: CGFloat = 10
    private let cardPadding: CGFloat = 12
    private let secondaryFont = Font.system(size: 11, weight: .regular)
    private let valueFont = Font.system(size: 13, weight: .semibold).monospacedDigit()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            cpuCard
            memoryCard
            diskCard
            networkCard
            batteryCard
            footer
        }
        .padding(14)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { monitor.start() }
    }

    private var header: some View {
        HStack {
            Label("StatsBar", systemImage: "chart.bar.xaxis")
                .font(.system(size: 14, weight: .semibold))
            Spacer()
            Text(monitor.metrics.sampledAt, style: .time)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 2)
    }

    private var cpuCard: some View {
        card(
            title: "CPU",
            systemImage: "cpu",
            detailLabel: "总负载",
            detailValue: monitor.metrics.cpu.map {
                ByteFormatting.percentage($0.total)
            } ?? "--"
        ) {
            cpuCoreGrid
        }
    }

    private var memoryCard: some View {
        card(
            title: "内存",
            systemImage: "memorychip",
            detailLabel: "已用",
            detailValue: memorySummary
        ) {
            memoryContent
        }
    }

    private var diskCard: some View {
        card(
            title: "磁盘",
            systemImage: "internaldrive",
            detailLabel: "可用",
            detailValue: diskSummary
        ) {
            diskContent
        }
    }

    private var networkCard: some View {
        card(
            title: "网络",
            systemImage: "network",
            detailLabel: "实时",
            detailValue: nil
        ) {
            networkContent
        }
    }

    private var batteryCard: some View {
        card(
            title: "电池",
            systemImage: batterySymbol,
            detailLabel: batteryStatus,
            detailValue: monitor.metrics.battery.isPresent
                ? ByteFormatting.percentage(monitor.metrics.battery.percentage)
                : nil
        ) {
            batteryContent
        }
    }

    private var footer: some View {
        HStack {
            Label("每秒刷新", systemImage: "clock.arrow.circlepath")
                .font(secondaryFont)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("退出", systemImage: "power")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    private var cpuCoreGrid: some View {
        Group {
            if let cores = monitor.metrics.cpu?.cores, !cores.isEmpty {
                LazyVGrid(columns: coreColumns, alignment: .leading, spacing: 8) {
                    ForEach(cores) { core in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 3) {
                                Text("C\(core.id)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 1)
                                Text(ByteFormatting.percentage(core.usage))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                            }
                            ProgressView(value: core.usage)
                                .progressViewStyle(.linear)
                                .tint(coreColor(core.usage))
                        }
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private var memoryContent: some View {
        Group {
            if let memory = monitor.metrics.memory {
                VStack(alignment: .leading, spacing: 10) {
                    segmentedMemoryBar(memory)
                    LazyVGrid(columns: fourColumns, spacing: 6) {
                        ForEach(memorySegments(memory)) { segment in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(segment.color)
                                        .frame(width: 6, height: 6)
                                    Text(segment.title)
                                        .font(secondaryFont)
                                        .foregroundStyle(.secondary)
                                }
                                Text(ByteFormatting.bytes(segment.bytes))
                                    .font(valueFont)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .background(
                                Color.white.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        }
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private var diskContent: some View {
        Group {
            if let disk = monitor.metrics.disk {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView(value: disk.usage)
                        .progressViewStyle(.linear)
                        .tint(.blue)
                    HStack(spacing: 8) {
                        speedMetric(
                            title: "读 R:",
                            systemImage: "arrow.down",
                            value: ByteFormatting.rate(disk.readBytesPerSecond)
                        )
                        speedMetric(
                            title: "写 W:",
                            systemImage: "arrow.up",
                            value: ByteFormatting.rate(disk.writtenBytesPerSecond)
                        )
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private var networkContent: some View {
        Group {
            if let network = monitor.metrics.network {
                HStack(spacing: 8) {
                    speedMetric(
                        title: "下载 D:",
                        systemImage: "arrow.down",
                        value: ByteFormatting.rate(network.downloadBytesPerSecond)
                    )
                    speedMetric(
                        title: "上传 U:",
                        systemImage: "arrow.up",
                        value: ByteFormatting.rate(network.uploadBytesPerSecond)
                    )
                }
            } else {
                placeholder
            }
        }
    }

    private var batteryContent: some View {
        Group {
            if monitor.metrics.battery.isPresent {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: monitor.metrics.battery.percentage)
                        .progressViewStyle(.linear)
                        .tint(monitor.metrics.battery.isCharging ? .green : .blue)
                    HStack(spacing: 14) {
                        if let health = monitor.metrics.battery.health {
                            batteryDetail(title: "健康度", value: health)
                        }
                        if let minutes = monitor.metrics.battery.timeRemainingMinutes {
                            batteryDetail(title: "剩余", value: timeText(minutes))
                        }
                        if let watts = monitor.metrics.battery.powerWatts {
                            batteryDetail(
                                title: "功率",
                                value: String(format: "%.1f W", watts)
                            )
                        }
                    }
                }
            } else {
                Text("当前设备未检测到电池")
                    .font(secondaryFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var memorySummary: String {
        guard let memory = monitor.metrics.memory else { return "--" }
        return "\(ByteFormatting.bytes(memory.usedBytes)) / \(ByteFormatting.bytes(memory.totalBytes))"
    }

    private var diskSummary: String {
        guard let disk = monitor.metrics.disk else { return "--" }
        return "\(ByteFormatting.bytes(disk.availableBytes)) / \(ByteFormatting.bytes(disk.totalBytes))"
    }

    private var batteryStatus: String {
        let battery = monitor.metrics.battery
        if !battery.isPresent { return "无电池" }
        if battery.isCharging { return "充电中" }
        if battery.isPluggedIn { return "已接通电源" }
        return "使用电池"
    }

    private var batterySymbol: String {
        let battery = monitor.metrics.battery
        if battery.isCharging { return "battery.100.bolt" }
        if !battery.isPresent { return "battery.0" }
        return "battery.\(Int(battery.percentage * 4) * 25)"
    }

    private var coreColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 6, alignment: .leading),
            count: 5
        )
    }

    private var fourColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 6, alignment: .leading),
            count: 4
        )
    }

    private var placeholder: some View {
        Text("正在采样")
            .font(secondaryFont)
            .foregroundStyle(.secondary)
    }

    private func card<Content: View>(
        title: String,
        systemImage: String,
        detailLabel: String?,
        detailValue: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let detailLabel {
                    Text(detailLabel)
                        .font(secondaryFont)
                        .foregroundStyle(.secondary)
                }
                if let detailValue {
                    Text(detailValue)
                        .font(valueFont)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            content()
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.white.opacity(0.06),
            in: RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
        }
    }

    private func segmentedMemoryBar(_ memory: MemoryUsage) -> some View {
        let segments = memorySegments(memory)
        let total = max(segments.reduce(0) { $0 + $1.bytes }, 1)

        return GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(segments) { segment in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(segment.color)
                        .frame(
                            width: max(
                                proxy.size.width * CGFloat(segment.bytes) / CGFloat(total) - 2,
                                2
                            ),
                            height: 10
                        )
                }
            }
        }
        .frame(height: 10)
        .background(Color.white.opacity(0.08), in: Capsule())
        .clipShape(Capsule())
    }

    private func memorySegments(_ memory: MemoryUsage) -> [MemorySegment] {
        [
            MemorySegment(title: "活跃", bytes: memory.activeBytes, color: .blue),
            MemorySegment(title: "联动", bytes: memory.wiredBytes, color: .orange),
            MemorySegment(title: "压缩", bytes: memory.compressedBytes, color: .purple),
            MemorySegment(title: "空闲", bytes: memory.freeBytes, color: .secondary.opacity(0.45))
        ]
    }

    private func speedMetric(
        title: String,
        systemImage: String,
        value: String
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(secondaryFont)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(valueFont)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.white.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private func batteryDetail(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(secondaryFont)
                .foregroundStyle(.secondary)
            Text(value)
                .font(valueFont)
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func timeText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        return hours > 0 ? "\(hours) 小时 \(remainder) 分" : "\(remainder) 分"
    }

    private func coreColor(_ usage: Double) -> Color {
        switch usage {
        case 0.75...:
            return .red
        case 0.45...:
            return .orange
        default:
            return .blue
        }
    }
}

private struct MemorySegment: Identifiable {
    let title: String
    let bytes: UInt64
    let color: Color

    var id: String { title }
}
