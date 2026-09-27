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
    private let batterySampler = BatterySampler()

    private var timer: DispatchSourceTimer?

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

    private func sample() {
        let snapshot = SystemMetrics(
            cpu: cpuSampler.sample(),
            memory: memorySampler.sample(),
            disk: diskSampler.sample(),
            network: networkSampler.sample(),
            battery: batterySampler.sample()
        )

        DispatchQueue.main.async { [weak self] in
            self?.metrics = snapshot
        }
    }
}
