import SwiftUI

/// CPU / GPU usage rings with usage %, temperature, and frequency, styled to
/// match the Liquid Glass detail cards.
struct RingGaugeCard: View {
    @Environment(\.colorScheme) private var colorScheme

    let cpuUsage: Double?
    let cpuTemperature: Double?
    let cpuFrequencyMHz: Double?
    let gpuUsage: Double?
    let gpuTemperature: Double?
    let gpuFrequencyMHz: Double?

    var body: some View {
        let cpuAccent = GlassPalette.cpuAccent(for: colorScheme)
        let gpuAccent = GlassPalette.gpuAccent(for: colorScheme)

        HStack(spacing: 0) {
            Spacer(minLength: 0)
            RingGauge(
                title: "CPU",
                accent: cpuAccent,
                usage: cpuUsage,
                temperature: cpuTemperature,
                frequencyMHz: cpuFrequencyMHz
            )
            .padding(.trailing, 24)
            RingGauge(
                title: "GPU",
                accent: gpuAccent,
                usage: gpuUsage,
                temperature: gpuTemperature,
                frequencyMHz: gpuFrequencyMHz
            )
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .dashboardCardBackground(accent: cpuAccent)
    }
}

private struct RingGauge: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let accent: Color
    let usage: Double?
    let temperature: Double?
    let frequencyMHz: Double?

    private let diameter: CGFloat = 112
    private let lineWidth: CGFloat = 9.5

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    GlassPalette.trackFill(for: colorScheme),
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round
                    )
                )

            // Soft luminous halo behind the active arc in Dark Mode
            if colorScheme == .dark && progress > 0.01 {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        accent.opacity(0.32),
                        style: StrokeStyle(
                            lineWidth: lineWidth + 3,
                            lineCap: .round
                        )
                    )
                    .blur(radius: 4)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.5), value: usage)
            }

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            accent.opacity(0.75),
                            accent
                        ]),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(max(360 * Double(progress), 12))
                    ),
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round
                    )
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.5), value: usage)

            VStack(spacing: 2) {
                HStack(spacing: 3) {
                    Text(title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(usage.map { ByteFormatting.percentage($0) } ?? "--")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .animatedNumber(usage.map { ByteFormatting.percentage($0) } ?? "--")
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                Text(ByteFormatting.temperature(temperature))
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .animatedNumber(ByteFormatting.temperature(temperature))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Text(ByteFormatting.frequency(frequencyMHz))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(ByteFormatting.frequency(frequencyMHz))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, lineWidth + 3)
        }
        .frame(width: diameter, height: diameter)
    }

    private var progress: CGFloat {
        CGFloat(min(max(usage ?? 0, 0), 1))
    }
}
