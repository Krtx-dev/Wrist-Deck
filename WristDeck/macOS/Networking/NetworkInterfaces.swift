import Foundation
import Darwin

struct LocalInterfaceAddress: Identifiable, Hashable, Sendable {
    var interface: String
    var address: String
    var isIPv6: Bool
    var id: String { "\(interface)-\(address)" }

    var displayName: String {
        switch interface {
        case "en0": return "Wi-Fi / Ethernet"
        case let n where n.hasPrefix("en"): return "Network (\(n))"
        case let n where n.hasPrefix("bridge"): return "Bridge (\(n))"
        default: return interface
        }
    }
}

/// Enumerates the Mac's reachable local addresses so the user can enter one on the Watch.
enum NetworkInterfaces {
    static func localAddresses(includeIPv6: Bool = false) -> [LocalInterfaceAddress] {
        var result: [LocalInterfaceAddress] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0, let sa = p.pointee.ifa_addr else { continue }
            let family = sa.pointee.sa_family
            guard family == UInt8(AF_INET) || (includeIPv6 && family == UInt8(AF_INET6)) else { continue }
            let name = String(cString: p.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(family == UInt8(AF_INET) ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            guard LocalAddressPolicy.isLocal(address) else { continue }
            result.append(LocalInterfaceAddress(interface: name, address: address, isIPv6: family == UInt8(AF_INET6)))
        }
        return result.sorted { ($0.interface, $0.address) < ($1.interface, $1.address) }
    }
}
