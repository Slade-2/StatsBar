import Darwin
import Foundation

final class MemorySampler {
    func sample() -> MemoryUsage? {
        guard let totalBytes = physicalMemory() else {
            return nil
        }

        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return nil
        }

        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(statistics.active_count) * pageSize
        let wired = UInt64(statistics.wire_count) * pageSize
        let compressed = UInt64(statistics.compressor_page_count) * pageSize
        let free = UInt64(statistics.free_count) * pageSize
        let inactive = UInt64(statistics.inactive_count) * pageSize
        let speculative = UInt64(statistics.speculative_count) * pageSize
        let used = min(active + wired + compressed + speculative, totalBytes)
        let totalPages = max(Double(totalBytes / pageSize), 1)
        let pressure = min(
            max(
                (
                    Double(statistics.wire_count)
                        + Double(statistics.compressor_page_count)
                ) / totalPages,
                0
            ),
            1
        )

        return MemoryUsage(
            totalBytes: totalBytes,
            usedBytes: used,
            activeBytes: active,
            wiredBytes: wired,
            compressedBytes: compressed,
            freeBytes: free,
            inactiveBytes: inactive,
            pressure: pressure,
            kernelPressureLevel: kernelPressureLevel()
        )
    }

    private func physicalMemory() -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            sysctlbyname("hw.memsize", pointer, &size, nil, 0)
        }
        return result == 0 ? value : nil
    }

    private func kernelPressureLevel() -> KernelMemoryPressureLevel? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            sysctlbyname(
                "kern.memorystatus_vm_pressure_level",
                pointer,
                &size,
                nil,
                0
            )
        }

        guard result == 0 else { return nil }
        switch value {
        case 4...:
            return .critical
        case 2...:
            return .warning
        default:
            return .normal
        }
    }
}
