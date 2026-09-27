import Foundation
import IOKit.ps

final class BatterySampler {
    func sample() -> BatteryUsage {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return .unavailable
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                let currentCapacity = description[kIOPSCurrentCapacityKey as String] as? NSNumber,
                let maxCapacity = description[kIOPSMaxCapacityKey as String] as? NSNumber,
                maxCapacity.doubleValue > 0 else {
                continue
            }

            let percentage = currentCapacity.doubleValue / maxCapacity.doubleValue
            let isCharging = description[kIOPSIsChargingKey as String] as? Bool ?? false
            let powerState = description[kIOPSPowerSourceStateKey as String] as? String
            let isPluggedIn = powerState == (kIOPSACPowerValue as String)
            let health = description[kIOPSBatteryHealthKey as String] as? String

            let timeKey = isCharging
                ? kIOPSTimeToFullChargeKey as String
                : kIOPSTimeToEmptyKey as String
            let rawMinutes = description[timeKey] as? NSNumber
            let minutes = rawMinutes.map(\.intValue).flatMap { $0 > 0 ? $0 : nil }

            let current = description[kIOPSCurrentKey as String] as? NSNumber
            let voltage = description[kIOPSVoltageKey as String] as? NSNumber
            let watts: Double?
            if let current, let voltage {
                watts = abs(current.doubleValue * voltage.doubleValue) / 1_000_000
            } else {
                watts = nil
            }

            return BatteryUsage(
                isPresent: true,
                percentage: min(max(percentage, 0), 1),
                isCharging: isCharging,
                isPluggedIn: isPluggedIn,
                health: health,
                timeRemainingMinutes: minutes,
                powerWatts: watts
            )
        }

        return .unavailable
    }
}
