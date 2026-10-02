import Darwin
import Foundation

final class CPUSampler {
    private struct TickState {
        let user: UInt32
        let system: UInt32
        let idle: UInt32
        let nice: UInt32
    }

    private var previousTicks: [TickState]?

    func sample() -> CPUUsage? {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var cpuInfoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &cpuInfoCount
        )

        guard result == KERN_SUCCESS, let cpuInfo else {
            return nil
        }

        defer {
            let size = vm_size_t(cpuInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        let states = cpuInfo.withMemoryRebound(
            to: processor_cpu_load_info_data_t.self,
            capacity: Int(cpuCount)
        ) { pointer -> [TickState] in
            (0..<Int(cpuCount)).map { index in
                let ticks = pointer[index].cpu_ticks
                return TickState(
                    user: ticks.0,
                    system: ticks.1,
                    idle: ticks.2,
                    nice: ticks.3
                )
            }
        }

        defer { previousTicks = states }

        guard let previousTicks, previousTicks.count == states.count else {
            return CPUUsage(
                total: 0,
                user: 0,
                system: 0,
                cores: states.indices.map { CPUCoreUsage(id: $0, usage: 0) }
            )
        }

        let coreUsages = zip(previousTicks, states).enumerated().map { index, pair in
            CPUCoreUsage(id: index, usage: usage(previous: pair.0, current: pair.1))
        }

        let totalDelta = zip(previousTicks, states).reduce(0.0) { partial, pair in
            partial + Double(delta(previous: pair.0, current: pair.1).total)
        }
        let activeDelta = zip(previousTicks, states).reduce(0.0) { partial, pair in
            let delta = delta(previous: pair.0, current: pair.1)
            return partial + Double(delta.user + delta.system + delta.nice)
        }
        let userDelta = zip(previousTicks, states).reduce(0.0) { partial, pair in
            let delta = delta(previous: pair.0, current: pair.1)
            return partial + Double(delta.user + delta.nice)
        }
        let systemDelta = zip(previousTicks, states).reduce(0.0) { partial, pair in
            partial + Double(delta(previous: pair.0, current: pair.1).system)
        }
        let totalUsage = totalDelta > 0 ? activeDelta / totalDelta : 0
        let userUsage = totalDelta > 0 ? userDelta / totalDelta : 0
        let systemUsage = totalDelta > 0 ? systemDelta / totalDelta : 0

        return CPUUsage(
            total: totalUsage,
            user: min(max(userUsage, 0), 1),
            system: min(max(systemUsage, 0), 1),
            cores: coreUsages
        )
    }

    private func usage(previous: TickState, current: TickState) -> Double {
        let delta = delta(previous: previous, current: current)
        guard delta.total > 0 else { return 0 }
        return min(max(Double(delta.user + delta.system + delta.nice) / Double(delta.total), 0), 1)
    }

    private func delta(
        previous: TickState,
        current: TickState
    ) -> (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32, total: UInt32) {
        let user = current.user &- previous.user
        let system = current.system &- previous.system
        let idle = current.idle &- previous.idle
        let nice = current.nice &- previous.nice
        return (user, system, idle, nice, user + system + idle + nice)
    }
}
