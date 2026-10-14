import Darwin
import Foundation
import SystemConfiguration

struct NetworkIPInfo {
    var interface: String?
    var localIPv4: String?
    var subnetMask: String?
    var gateway: String?
    var dns: String?
    var localIPv6: String?

    static func read() -> NetworkIPInfo {
        guard let store = SCDynamicStoreCreate(nil, "StatsBar.IPInfo" as CFString, nil, nil) else {
            return NetworkIPInfo()
        }
        let route = (SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString)
            as? [String: Any])
            ?? (SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv6" as CFString)
                as? [String: Any])
        guard let route,
              let name = route[kSCDynamicStorePropNetPrimaryInterface as String] as? String else {
            return NetworkIPInfo()
        }

        let serviceID = route[kSCDynamicStorePropNetPrimaryService as String] as? String
        var result = NetworkIPInfo()
        if let serviceID,
           let preferences = SCPreferencesCreate(nil, "StatsBar.IPInfo" as CFString, nil),
           let service = SCNetworkServiceCopy(preferences, serviceID as CFString),
           let displayName = SCNetworkServiceGetName(service) as String? {
            result.interface = "\(displayName) (\(name))"
        } else {
            result.interface = name
        }
        result.gateway = route[kSCPropNetIPv4Router as String] as? String

        if let serviceID {
            let key = "State:/Network/Service/\(serviceID)/DNS" as CFString
            let dns = SCDynamicStoreCopyValue(store, key) as? [String: Any]
            let addresses = dns?[kSCPropNetDNSServerAddresses as String] as? [String]
            result.dns = addresses?.prefix(2).joined(separator: ", ")
        }
        if result.dns?.isEmpty != false {
            let dns = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString)
                as? [String: Any]
            let addresses = dns?[kSCPropNetDNSServerAddresses as String] as? [String]
            result.dns = addresses?.prefix(2).joined(separator: ", ")
        }

        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return result }
        defer { freeifaddrs(interfaces) }
        var current = interfaces
        while let item = current {
            defer { current = item.pointee.ifa_next }
            guard String(cString: item.pointee.ifa_name) == name,
                  let address = item.pointee.ifa_addr,
                  item.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET where result.localIPv4 == nil:
                result.localIPv4 = addressString(address)
                if let mask = item.pointee.ifa_netmask {
                    result.subnetMask = addressString(mask)
                }
            case AF_INET6 where result.localIPv6 == nil:
                let ipv6 = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    $0.pointee.sin6_addr
                }
                let isGlobal = withUnsafeBytes(of: ipv6) { bytes in
                    (bytes[0] & 0xe0) == 0x20
                }
                if isGlobal { result.localIPv6 = addressString(address) }
            default:
                break
            }
        }
        return result
    }

    private static func addressString(_ address: UnsafePointer<sockaddr>) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len),
                          &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else {
            return nil
        }
        return String(cString: buffer)
    }
}
