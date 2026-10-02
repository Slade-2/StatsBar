import Combine
import Foundation

final class SystemMonitor: ObservableObject {
    @Published private(set) var metrics = SystemMetrics()
    let historyStore: HistoryStore

    private let samplingQueue = DispatchQueue(
        label: "com.example.StatsBar.sampling",
        qos: .utility
    )
    private let cpuSampler = CPUSampler()
    private let memorySampler = MemorySampler()
    private let diskSampler = DiskSampler()
    private let networkSampler = NetworkSampler()
    private let processSampler = ProcessSampler()
    private let sensorSampler = SensorSampler()

    private var timer: DispatchSourceTimer?
    private var isProcessSamplingEnabled = false
    private var processSnapshot: [ProcessUsage]?
    private var sensorSnapshot: SensorUsage?
    private var lastSensorSampleAt: TimeInterval = 0

    init(historyStore: HistoryStore = HistoryStore()) {
        self.historyStore = historyStore
    }

    func start() {
        guard timer == nil else { return }

        historyStore.start()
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
        historyStore.stop()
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
        let now = Date()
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

        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastSensorSampleAt >= 5 {
            sensorSnapshot = sensorSampler.sample()
            lastSensorSampleAt = uptime
        }

        let snapshot = SystemMetrics(
            cpu: cpuSampler.sample(),
            memory: memorySampler.sample(),
            disk: diskSampler.sample(),
            network: networkSampler.sample(),
            sensors: sensorSnapshot,
            processes: processes,
            sampledAt: now
        )
        historyStore.record(snapshot)

        DispatchQueue.main.async { [weak self] in
            self?.metrics = snapshot
        }
    }
}
