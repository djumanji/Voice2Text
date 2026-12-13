import Foundation
import SystemConfiguration

/// The addresses the watch can use to reach this Mac.
nonisolated enum NetworkInfo {
    /// The user-visible computer name, e.g. "Cemre's MacBook Pro".
    static var computerName: String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String? { return name }
        return Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    /// The Bonjour host name, e.g. "Cemres-MacBook-Pro.local".
    static var bonjourHostName: String {
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String? { return local + ".local" }
        let host = ProcessInfo.processInfo.hostName
        return host.hasSuffix(".local") ? host : host + ".local"
    }

    /// LAN IPv4 addresses, Wi-Fi/Ethernet (en*) first. Skips loopback and link-local.
    static var lanIPv4Addresses: [String] {
        var results: [(name: String, address: String)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(entry.ifa_flags)
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard !address.hasPrefix("169.254.") else { continue }
            results.append((String(cString: entry.ifa_name), address))
        }
        return results
            .sorted { ($0.name.hasPrefix("en") ? 0 : 1, $0.name) < ($1.name.hasPrefix("en") ? 0 : 1, $1.name) }
            .map(\.address)
    }
}
