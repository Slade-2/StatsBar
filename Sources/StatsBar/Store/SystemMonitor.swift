import Combine
import Foundation

final class SystemMonitor: ObservableObject {
    @Published private(set) var metrics = SystemMetrics()
    @Published private(set) var networkProcesses: [NetworkProcessUsage] = []
    @Published private(set) var networkProcessesAreLive = false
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
    private let gpuSampler = GPUSampler()
    private let networkProcessSampler = NetworkProcessSampler()
    private let networkProcessCache: NetworkProcessCache

    private var timer: DispatchSourceTimer?
    private var isProcessSamplingEnabled = false
    private var isNetworkProcessSamplingEnabled = false
    private var processSnapshot: [ProcessUsage]?
    private var sensorSnapshot: SensorUsage?
    private var gpuSnapshot: GPUSample?
    private var lastSensorSampleAt: TimeInterval = 0

    init(
        historyStore: HistoryStore = HistoryStore(),
        networkProcessCache: NetworkProcessCache = NetworkProcessCache()
    ) {
        self.historyStore = historyStore
        self.networkProcessCache = networkProcessCache
        self.networkProcesses = networkProcessCache.load()
        networkProcessSampler.onUpdate = { [weak self] processes in
            guard let self else { return }
            guard !processes.isEmpty else {
                self.networkProcessesAreLive = false
                return
            }
            self.networkProcesses = processes
            self.networkProcessesAreLive = true
            self.networkProcessCache.save(processes)
        }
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
        networkProcessSampler.stop()
        networkProcessCache.flush()
        isNetworkProcessSamplingEnabled = false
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

    func setNetworkProcessSamplingEnabled(_ enabled: Bool) {
        samplingQueue.async { [weak self] in
            guard let self, self.isNetworkProcessSamplingEnabled != enabled else { return }
            self.isNetworkProcessSamplingEnabled = enabled
            if enabled {
                DispatchQueue.main.async { [weak self] in
                    self?.networkProcessesAreLive = false
                }
                self.networkProcessSampler.start()
            } else {
                self.networkProcessSampler.stop()
                DispatchQueue.main.async { [weak self] in
                    self?.networkProcessCache.flush()
                }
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
            gpuSnapshot = gpuSampler.sample()
            lastSensorSampleAt = uptime
        }

        let snapshot = SystemMetrics(
            cpu: cpuSampler.sample(),
            memory: memorySampler.sample(),
            disk: diskSampler.sample(),
            network: networkSampler.sample(),
            sensors: sensorSnapshot,
            gpu: gpuSnapshot.map {
                GPUUsage(
                    usage: $0.usage,
                    temperatureCelsius: $0.temperatureCelsius,
                    frequencyMHz: $0.frequencyMHz
                )
            },
            cpuPClusterFrequencyMHz: gpuSnapshot?.cpuPClusterFrequencyMHz,
            processes: processes,
            sampledAt: now
        )
        historyStore.record(snapshot)

        DispatchQueue.main.async { [weak self] in
            self?.metrics = snapshot
        }
    }
}
