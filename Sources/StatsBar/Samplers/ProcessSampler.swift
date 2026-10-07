import Darwin
import Foundation

struct ProcessSample {
    let usages: [ProcessUsage]
    let hasCPUUsage: Bool
}

final class ProcessSampler {
    private struct CPUState {
        let userTime: UInt64
        let systemTime: UInt64
        let diskReadBytes: UInt64
        let diskWriteBytes: UInt64
        let processStartTime: UInt64
        let sampledAt: TimeInterval
    }

    private var previousStates: [pid_t: CPUState] = [:]
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    func sample() -> ProcessSample {
        let pids = allProcessIDs()
        let now = ProcessInfo.processInfo.systemUptime
        var nextStates: [pid_t: CPUState] = [:]
        var usages: [ProcessUsage] = []

        for pid in pids where pid > 0 {
            guard let usage = resourceUsage(for: pid) else { continue }

            let state = CPUState(
                userTime: usage.ri_user_time,
                systemTime: usage.ri_system_time,
                diskReadBytes: usage.ri_diskio_bytesread,
                diskWriteBytes: usage.ri_diskio_byteswritten,
                processStartTime: usage.ri_proc_start_abstime,
                sampledAt: now
            )
            nextStates[pid] = state

            let cpuUsage: Double
            let diskReadRate: Double
            let diskWriteRate: Double
            if let previous = previousStates[pid],
               previous.processStartTime == state.processStartTime {
                let elapsed = now - previous.sampledAt
                let userDelta = state.userTime &- previous.userTime
                let systemDelta = state.systemTime &- previous.systemTime
                let cpuSeconds = seconds(from: userDelta + systemDelta)
                cpuUsage = elapsed > 0 ? max(cpuSeconds / elapsed, 0) : 0

                if elapsed > 0 {
                    let readDelta = state.diskReadBytes >= previous.diskReadBytes
                        ? state.diskReadBytes - previous.diskReadBytes
                        : 0
                    let writeDelta = state.diskWriteBytes >= previous.diskWriteBytes
                        ? state.diskWriteBytes - previous.diskWriteBytes
                        : 0
                    diskReadRate = Double(readDelta) / elapsed
                    diskWriteRate = Double(writeDelta) / elapsed
                } else {
                    diskReadRate = 0
                    diskWriteRate = 0
                }
            } else {
                cpuUsage = 0
                diskReadRate = 0
                diskWriteRate = 0
            }

            usages.append(
                ProcessUsage(
                    pid: pid,
                    name: processName(for: pid),
                    cpuUsage: cpuUsage,
                    memoryBytes: usage.ri_phys_footprint,
                    diskReadBytesPerSecond: diskReadRate,
                    diskWriteBytesPerSecond: diskWriteRate
                )
            )
        }

        let hadPreviousSample = !previousStates.isEmpty
        previousStates = nextStates
        return ProcessSample(
            usages: usages,
            hasCPUUsage: hadPreviousSample
        )
    }

    func reset() {
        previousStates.removeAll()
    }

    private func seconds(from ticks: UInt64) -> Double {
        Double(ticks)
            * Double(timebase.numer)
            / Double(timebase.denom)
            / 1_000_000_000
    }

    private func allProcessIDs() -> [pid_t] {
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }

        var pids = [pid_t](repeating: 0, count: Int(estimatedCount))
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count)))
    }

    private func resourceUsage(for pid: pid_t) -> rusage_info_v4? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? usage : nil
    }

    private func processName(for pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes { rawBuffer in
            proc_name(pid, rawBuffer.baseAddress, UInt32(rawBuffer.count))
        }
        guard length > 0 else { return "PID \(pid)" }
        return String(cString: buffer)
    }
}
