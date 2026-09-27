import Foundation

struct SensorUsage {
    let temperatureCelsius: Double?
    let fanRPM: Int?
}

final class SensorSampler {
    func sample() -> SensorUsage {
        // Apple Silicon sensor access depends on private IOReport/SPU interfaces.
        // Keep this sampler in the pipeline so a supported backend can be added later.
        SensorUsage(temperatureCelsius: nil, fanRPM: nil)
    }
}
