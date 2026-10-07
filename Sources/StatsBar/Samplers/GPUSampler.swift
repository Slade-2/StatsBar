import Foundation
import SoCMetrics

struct GPUSample {
    let usage: Double?
    let temperatureCelsius: Double?
    let frequencyMHz: Double?
    let cpuPClusterFrequencyMHz: Double?
}

/// GPU usage / die temperature / effective frequency via `SoCSampler`
/// (IOReport + AppleSMC), with the CPU P-cluster frequency from the same pass.
///
/// `sample()` returns the latest cached reading immediately; the actual
/// measurement runs on a private queue every 5 seconds — the temperature
/// cadence — so its one-second IOReport window never stalls the 1s metrics
/// loop. Unreadable fields stay `nil` and the UI falls back to "--".
final class GPUSampler {
    private static let samplingInterval: TimeInterval = 5
    private static let measurementWindow: TimeInterval = 1

    private let queue = DispatchQueue(
        label: "com.example.StatsBar.gpu",
        qos: .utility
    )
    private let lock = NSLock()
    private let sampler: SoCSampler?
    private var timer: DispatchSourceTimer?
    private var latest: GPUSample?
    private var isStarted = false

    init() {
        sampler = try? SoCSampler()
    }

    /// Latest reading, or `nil` until the first measurement completes.
    func sample() -> GPUSample? {
        startIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    private func startIfNeeded() {
        lock.lock()
        guard !isStarted else {
            lock.unlock()
            return
        }
        isStarted = true
        lock.unlock()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now(),
            repeating: Self.samplingInterval,
            leeway: .milliseconds(250)
        )
        timer.setEventHandler { [weak self] in
            self?.readSample()
        }
        self.timer = timer
        timer.resume()
    }

    private func readSample() {
        guard let sampler else { return }

        let soc = sampler.sample(interval: Self.measurementWindow)
        let hasValue = soc.gpuActiveResidency != nil
            || soc.gpuTemperatureC != nil
            || soc.gpuFrequencyMHz != nil
            || soc.cpuClusterFrequenciesMHz != nil
        guard hasValue else { return }

        let sample = GPUSample(
            usage: soc.gpuActiveResidency.map { min(max($0, 0), 1) },
            temperatureCelsius: soc.gpuTemperatureC,
            frequencyMHz: soc.gpuFrequencyMHz,
            cpuPClusterFrequencyMHz: Self.pClusterFrequency(
                from: soc.cpuClusterFrequenciesMHz
            )
        )

        lock.lock()
        latest = sample
        lock.unlock()
    }

    private static func pClusterFrequency(
        from clusters: [String: Double]?
    ) -> Double? {
        guard let clusters, !clusters.isEmpty else { return nil }

        var values = clusters.filter { $0.key.contains("PCPU") }.map(\.value)
        if values.isEmpty {
            values = clusters
                .filter { !$0.key.contains("ECPU") }
                .map(\.value)
        }

        let usable = values.filter { $0.isFinite && $0 > 0 }
        guard !usable.isEmpty else { return nil }
        return usable.reduce(0, +) / Double(usable.count)
    }
}
