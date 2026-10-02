import CSMC
import Foundation

struct SensorUsage {
    let temperatureCelsius: Double?
    let fanRPM: Int?
}

final class SensorSampler {
    private var smc: OpaquePointer?
    private var isInitialized = false

    deinit {
        StatsBarSMCRelease(smc)
    }

    func sample() -> SensorUsage {
        if !isInitialized {
            smc = StatsBarSMCCreate()
            isInitialized = true
        }

        guard let smc else {
            return SensorUsage(temperatureCelsius: nil, fanRPM: nil)
        }

        var temperature = 0.0
        let value = StatsBarSMCReadMaxCPUTemperature(smc, &temperature)
            ? temperature
            : nil
        return SensorUsage(temperatureCelsius: value, fanRPM: nil)
    }
}
