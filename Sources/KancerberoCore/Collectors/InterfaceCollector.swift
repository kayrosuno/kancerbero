import Darwin
import Foundation

public enum InterfaceCollector {
    private struct InterfaceAddresses {
        var mac: String?
        var ipv4: [String] = []
        var ipv6: [String] = []
    }

    public static func snapshot() throws -> [KBInterfaceInfo] {
        var pointer: UnsafeMutablePointer<kb_interface>?
        var count = 0
        let result = kb_interface_list(&pointer, &count)
        guard result == 0, let base = pointer else {
            throw KBCollectionError.unavailable("sysctl NET_RT_IFLIST2 failed")
        }
        defer { kb_interface_list_free(base) }

        let addresses = interfaceAddresses()
        var items: [KBInterfaceInfo] = []
        items.reserveCapacity(count)
        for index in 0..<count {
            let raw = base[index]
            let name = KBInterop.string(raw.name)
            let entry = addresses[name]
            let ipv4 = entry?.ipv4 ?? []
            let ipv6 = entry?.ipv6 ?? []
            items.append(KBInterfaceInfo(
                index: raw.index,
                name: name,
                flags: raw.flags,
                type: raw.type,
                counters: KBCounters(rxBytes: raw.rx_bytes, txBytes: raw.tx_bytes,
                                     rxPackets: raw.rx_packets, txPackets: raw.tx_packets),
                rxErrors: raw.rx_errors,
                txErrors: raw.tx_errors,
                rxDrops: raw.rx_drops,
                collisions: raw.collisions,
                mtu: raw.mtu,
                baudrate: raw.baudrate,
                macAddress: entry?.mac,
                ipv4Addresses: ipv4.isEmpty ? nil : ipv4,
                ipv6Addresses: ipv6.isEmpty ? nil : ipv6
            ))
        }
        return items
    }

    private static func interfaceAddresses() -> [String: InterfaceAddresses] {
        var result: [String: InterfaceAddresses] = [:]
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else {
            return result
        }
        defer { freeifaddrs(pointer) }

        for ifa in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = ifa.pointee.ifa_addr else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            var entry = result[name] ?? InterfaceAddresses()
            switch Int32(address.pointee.sa_family) {
            case AF_LINK:
                if entry.mac == nil, let mac = macAddress(address) {
                    entry.mac = mac
                }
            case AF_INET:
                if let text = numericAddress(address),
                   !entry.ipv4.contains(text) {
                    entry.ipv4.append(text)
                }
            case AF_INET6:
                if let text = numericAddress(address),
                   !entry.ipv6.contains(text) {
                    entry.ipv6.append(text)
                }
            default:
                break
            }
            result[name] = entry
        }
        return result
    }

    private static func macAddress(_ address: UnsafePointer<sockaddr>) -> String? {
        let link = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_dl.self)
        let length = Int(link.pointee.sdl_alen)
        guard length == 6 else { return nil }
        let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \sockaddr_dl.sdl_data) ?? 8
        let start = UnsafeRawPointer(link)
            .advanced(by: dataOffset + Int(link.pointee.sdl_nlen))
        let bytes = UnsafeRawBufferPointer(start: start, count: length)
        let mac = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
        return mac == "00:00:00:00:00:00" ? nil : mac
    }

    private static func numericAddress(_ address: UnsafePointer<sockaddr>) -> String? {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            let socketAddress = UnsafeRawPointer(address)
                .assumingMemoryBound(to: sockaddr_in.self).pointee
            var inetAddress = socketAddress.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &inetAddress, &buffer,
                            socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        case AF_INET6:
            let socketAddress = UnsafeRawPointer(address)
                .assumingMemoryBound(to: sockaddr_in6.self).pointee
            var inetAddress = socketAddress.sin6_addr
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &inetAddress, &buffer,
                            socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        default:
            return nil
        }
    }
}
