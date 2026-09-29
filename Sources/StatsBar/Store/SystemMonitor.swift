import Combine
import Foundation

final class SystemMonitor: ObservableObject {
    @Published private(set) var metrics = SystemMetrics()

    private let samplingQueue = DispatchQueue(
        label: "com.example.StatsBar.sampling",
        qos: .utility
    )
    private let cpuSampler = CPUSampler()
    private let memorySampler = MemorySampler()
    private let diskSampler = DiskSampler()
    private let networkSampler = NetworkSampler()
    private let processSampler = ProcessSampler()

    private var timer: DispatchSourceTimer?
    private var isProcessSamplingEnabled = false
    private var processSnapshot: [ProcessUsage]?

    func start() {
        guard timer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: samplingQueue)
        timer.schedule(deadline: .now(), repeating: 1.0, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            self?.sample()
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func setProcessSamplingEnabled(_ enabled: Bool) {
        samplingQueue.async { [weak self] in
            guard let self, self.isProcessSamplingEnabled != enabled else { return }
            self.isProcessSamplingEnabled = enabled
            if enabled {
                self.processSampler.reset()
                _ = self.processSampler.sample()
            }
        }
    }

    private func sample() {
        var processes = processSnapshot ?? []

        if isProcessSamplingEnabled {
            let sample = processSampler.sample()
            if sample.hasCPUUsage {
                processSnapshot = sample.usages
            }
            processes = processSnapshot ?? sample.usages
        } else if processSnapshot == nil {
            let sample = processSampler.sample()
            processSnapshot = sample.usages
            processes = sample.usages
        }

        let snapshot = SystemMetrics(
            cpu: cpuSampler.sample(),
            memory: memorySampler.sample(),
            disk: diskSampler.sample(),
            network: networkSampler.sample(),
            processes: processes
        )

        DispatchQueue.main.async { [weak self] in
            self?.metrics = snapshot
        }
    }
}
