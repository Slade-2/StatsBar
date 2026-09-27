import Foundation
import IOKit

final class DiskSampler {
    private struct IOCounters {
        let readBytes: UInt64
        let writtenBytes: UInt64
    }

    private var previousCounters: IOCounters?
    private var previousSampleTime: TimeInterval?

    func sample() -> DiskUsage? {
        let capacity = storageCapacity()
        let counters = diskCounters()
        let now = ProcessInfo.processInfo.systemUptime

        var readRate = 0.0
        var writeRate = 0.0
        if let previousCounters,
           let previousSampleTime,
           now > previousSampleTime {
            let elapsed = now - previousSampleTime
            readRate = Double(counters.readBytes &- previousCounters.readBytes) / elapsed
            writeRate = Double(counters.writtenBytes &- previousCounters.writtenBytes) / elapsed
        }

        previousCounters = counters
        previousSampleTime = now

        guard let capacity else {
            return nil
        }

        return DiskUsage(
            totalBytes: capacity.total,
            availableBytes: capacity.available,
            readBytesPerSecond: max(readRate, 0),
            writtenBytesPerSecond: max(writeRate, 0)
        )
    }

    private func storageCapacity() -> (total: UInt64, available: UInt64)? {
        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]

        guard let values = try? rootURL.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage else {
            return nil
        }

        return (UInt64(max(total, 0)), UInt64(max(available, 0)))
    }

    private func diskCounters() -> IOCounters {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOBlockStorageDriver")

        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return IOCounters(readBytes: 0, writtenBytes: 0)
        }
        defer { IOObjectRelease(iterator) }

        var readBytes: UInt64 = 0
        var writtenBytes: UInt64 = 0

        while case let drive = IOIteratorNext(iterator), drive != 0 {
            defer { IOObjectRelease(drive) }

            var propertiesRef: Unmanaged<CFMutableDictionary>?
            let result = IORegistryEntryCreateCFProperties(
                drive,
                &propertiesRef,
                kCFAllocatorDefault,
                0
            )

            guard result == KERN_SUCCESS,
                  let properties = propertiesRef?.takeRetainedValue() as? [String: Any],
                  let statistics = properties["Statistics"] as? [String: Any] else {
                continue
            }

            readBytes += number(statistics["Bytes (Read)"])
            writtenBytes += number(statistics["Bytes (Write)"])
        }

        return IOCounters(readBytes: readBytes, writtenBytes: writtenBytes)
    }

    private func number(_ value: Any?) -> UInt64 {
        if let number = value as? NSNumber {
            return number.uint64Value
        }
        return 0
    }
}
