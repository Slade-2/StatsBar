import SwiftUI

/// CPU / GPU usage rings with temperature and frequency, matching the
/// detail cards' style.
struct RingGaugeCard: View {
    let cpuUsage: Double?
    let cpuTemperature: Double?
    let cpuFrequencyMHz: Double?
    let gpuUsage: Double?
    let gpuTemperature: Double?
    let gpuFrequencyMHz: Double?

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            RingGauge(
                title: "CPU",
                usage: cpuUsage,
                temperature: cpuTemperature,
                frequencyMHz: cpuFrequencyMHz
            )
            .padding(.trailing, 28)
            RingGauge(
                title: "GPU",
                usage: gpuUsage,
                temperature: gpuTemperature,
                frequencyMHz: gpuFrequencyMHz
            )
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .dashboardCardBackground(accent: DashboardTheme.cpu)
    }
}

private struct RingGauge: View {
    let title: String
    let usage: Double?
    let temperature: Double?
    let frequencyMHz: Double?

    private let diameter: CGFloat = 110
    private let lineWidth: CGFloat = 10
    private static let progressColor = Color(
        red: 10 / 255,
        green: 132 / 255,
        blue: 255 / 255
    )

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    Color.white.opacity(0.12),
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round
                    )
                )
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    Self.progressColor,
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round
                    )
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.5), value: usage)

            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(ByteFormatting.temperature(temperature))
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .animatedNumber(ByteFormatting.temperature(temperature))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(ByteFormatting.frequency(frequencyMHz))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(ByteFormatting.frequency(frequencyMHz))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, lineWidth)
        }
        .frame(width: diameter, height: diameter)
    }

    private var progress: CGFloat {
        CGFloat(min(max(usage ?? 0, 0), 1))
    }
}
