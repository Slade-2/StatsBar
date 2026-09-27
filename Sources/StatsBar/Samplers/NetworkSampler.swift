import Darwin
import Foundation

final class NetworkSampler {
    private struct Counters {
        let receivedBytes: UInt64
        let sentBytes: UInt64
    }

    private var previousCounters: Counters?
    private var previousSampleTime: TimeInterval?

    func sample() -> NetworkUsage? {
        guard let counters = networkCounters() else {
            return nil
        }

        let now = ProcessInfo.processInfo.systemUptime
        var downloadRate = 0.0
        var uploadRate = 0.0

        if let previousCounters,
           let previousSampleTime,
           now > previousSampleTime {
            let elapsed = now - previousSampleTime
            downloadRate = Double(counters.receivedBytes &- previousCounters.receivedBytes) / elapsed
            uploadRate = Double(counters.sentBytes &- previousCounters.sentBytes) / elapsed
        }

        previousCounters = counters
        previousSampleTime = now

        return NetworkUsage(
            downloadBytesPerSecond: max(downloadRate, 0),
            uploadBytesPerSecond: max(uploadRate, 0)
        )
    }

    private func networkCounters() -> Counters? {
        var interfacePointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfacePointer) == 0, let firstInterface = interfacePointer else {
            return nil
        }
        defer { freeifaddrs(interfacePointer) }

        var receivedBytes: UInt64 = 0
        var sentBytes: UInt64 = 0
        var interface: UnsafeMutablePointer<ifaddrs>? = firstInterface

        while let current = interface {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp,
               !isLoopback,
               let address = current.pointee.ifa_addr,
               address.pointee.sa_family == UInt8(AF_LINK),
               let data = current.pointee.ifa_data {
                let name = String(cString: current.pointee.ifa_name)
                if name.hasPrefix("en") {
                    let networkData = data.assumingMemoryBound(to: if_data.self).pointee
                    receivedBytes += UInt64(networkData.ifi_ibytes)
                    sentBytes += UInt64(networkData.ifi_obytes)
                }
            }

            interface = current.pointee.ifa_next
        }

        return Counters(receivedBytes: receivedBytes, sentBytes: sentBytes)
    }
}
