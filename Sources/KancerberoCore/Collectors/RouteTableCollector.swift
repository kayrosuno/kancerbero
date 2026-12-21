import Darwin
import Foundation

/// Reads the kernel routing table through `sysctl {CTL_NET, PF_ROUTE, 0, 0,
/// NET_RT_DUMP, 0}`. On macOS the messages are `rt_msghdr2` records followed by
/// the sockaddr list described by `rtm_addrs`.
public enum RouteTableCollector {
    private static let messageHeaderSize = 92

    private struct ParsedSockaddr {
        var family: Int32
        var text: String
        var bytes: [UInt8]
        var scopeID: UInt32
        var linkIndex: UInt16
        var linkName: String
        var linkMAC: String = ""
        /// Raw bytes of the compact netmask sockaddr (RTA_NETMASK).
        var raw: [UInt8] = []
    }

    private static let flagDefinitions: [(bit: Int32, letter: String, name: String)] = [
        (0x1, "U", "UP"),
        (0x2, "G", "GATEWAY"),
        (0x4, "H", "HOST"),
        (0x8, "R", "REJECT"),
        (0x10, "D", "DYNAMIC"),
        (0x20, "M", "MODIFIED"),
        (0x100, "C", "CLONING"),
        (0x200, "X", "XRESOLVE"),
        (0x400, "L", "LLINFO"),
        (0x800, "S", "STATIC"),
        (0x1000, "B", "BLACKHOLE"),
        (0x10000, "c", "PRCLONING"),
        (0x20000, "W", "WASCLONED"),
        (0x400000, "b", "BROADCAST"),
        (0x800000, "m", "MULTICAST"),
        (0x1000000, "I", "IFSCOPE"),
        (0x4000000, "i", "IFREF"),
        (0x8000000, "P", "PROXY"),
        (0x10000000, "r", "ROUTER"),
        (0x40000000, "g", "GLOBAL")
    ]

    public static func snapshot() throws -> [KBRouteEntry] {
        let buffer = try routeBuffer()
        var entries: [KBRouteEntry] = []

        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + 4 <= raw.count {
                let messageLength = Int(raw.loadUnaligned(fromByteOffset: offset,
                                                         as: UInt16.self))
                guard messageLength >= messageHeaderSize,
                      offset + messageLength <= raw.count else { break }
                defer { offset += messageLength }

                let version = raw[offset + 2]
                guard Int(version) == RTM_VERSION else { continue }

                let type = raw[offset + 3]
                guard Int32(type) == RTM_GET || Int32(type) == RTM_ADD else { continue }

                let index = raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt16.self)
                let flags = raw.loadUnaligned(fromByteOffset: offset + 8, as: Int32.self)
                let addrsMask = raw.loadUnaligned(fromByteOffset: offset + 12, as: Int32.self)
                let refs = raw.loadUnaligned(fromByteOffset: offset + 16, as: Int32.self)
                let use = raw.loadUnaligned(fromByteOffset: offset + 28, as: Int32.self)
                let mtu = raw.loadUnaligned(fromByteOffset: offset + 40, as: UInt32.self)
                let expire = raw.loadUnaligned(fromByteOffset: offset + 48, as: Int32.self)

                let messageEnd = offset + messageLength
                let sockaddrs = parseSockaddrs(raw, start: offset + messageHeaderSize,
                                                end: messageEnd, mask: addrsMask)

                guard let destination = sockaddrs[0],
                      destination.family == AF_INET || destination.family == AF_INET6 else {
                    continue
                }

                let isIPv6 = destination.family == AF_INET6
                let prefix: Int
                if let maskRaw = sockaddrs[2]?.raw, !maskRaw.isEmpty {
                    // Compact RTA_NETMASK sockaddr: mask bits are right-aligned
                    // after a 4-byte (IPv4) or 8-byte (IPv6) header.
                    let headerSize = isIPv6 ? 8 : 4
                    let maskBytes = maskRaw.count > headerSize
                        ? Array(maskRaw[headerSize...])
                        : []
                    prefix = maskBytes.isEmpty ? 0 : leadingOnes(maskBytes)
                } else if destination.bytes.allSatisfy({ $0 == 0 }) {
                    prefix = 0
                } else {
                    prefix = isIPv6 ? 128 : 32
                }
                let isDefault = prefix == 0 && destination.bytes.allSatisfy { $0 == 0 }
                let interfaceName = interfaceName(index: index)
                    ?? sockaddrs[4]?.linkName
                    ?? ""
                let destinationScope = addressScope(destination,
                                                    interfaceName: interfaceName)
                let destinationText: String
                if isDefault {
                    destinationText = "default"
                } else {
                    let scoped = destinationScope.isEmpty
                        ? destination.text
                        : "\(destination.text)%\(destinationScope)"
                    destinationText = "\(scoped)/\(prefix)"
                }

                let gatewayText: String
                if let gateway = sockaddrs[1] {
                    switch gateway.family {
                    case AF_LINK:
                        gatewayText = gateway.linkMAC.isEmpty
                            ? "link#\(gateway.linkIndex)"
                            : gateway.linkMAC
                    case AF_INET6:
                        let scope = addressScope(gateway, interfaceName: interfaceName)
                        gatewayText = scope.isEmpty
                            ? gateway.text
                            : "\(gateway.text)%\(scope)"
                    default:
                        gatewayText = gateway.text
                    }
                } else {
                    gatewayText = ""
                }

                let flagInfo = flagsText(flags)
                entries.append(KBRouteEntry(
                    family: isIPv6 ? 6 : 4,
                    destination: destinationText,
                    gateway: gatewayText,
                    flags: flagInfo.compact,
                    flagDescription: flagInfo.names,
                    interfaceName: interfaceName,
                    use: max(0, Int(use)),
                    refs: max(0, Int(refs)),
                    mtu: mtu > 0 ? Int(mtu) : 0,
                    expire: expire != 0 ? Int(expire) : 0
                ))
            }
        }

        let sorted = entries.sorted { lhs, rhs in
            if lhs.familyRank != rhs.familyRank { return lhs.familyRank < rhs.familyRank }
            let lhsDefault = lhs.destination == "default"
            let rhsDefault = rhs.destination == "default"
            if lhsDefault != rhsDefault { return lhsDefault }
            return lhs.destination < rhs.destination
        }
        return sorted.enumerated().map { index, entry in
            var entry = entry
            entry.id = index
            return entry
        }
    }

    private static func routeBuffer() throws -> [UInt8] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_DUMP, 0]
        var size = 0
        let first = mib.withUnsafeMutableBufferPointer { name in
            sysctl(name.baseAddress, u_int(name.count), nil, &size, nil, 0)
        }
        guard first == 0, size > 0 else {
            throw KBCollectionError.unavailable("sysctl NET_RT_DUMP failed")
        }
        var buffer = [UInt8](repeating: 0, count: size)
        let second = buffer.withUnsafeMutableBytes { raw in
            mib.withUnsafeMutableBufferPointer { name in
                sysctl(name.baseAddress, u_int(name.count),
                       raw.baseAddress, &size, nil, 0)
            }
        }
        guard second == 0 else {
            throw KBCollectionError.unavailable("sysctl NET_RT_DUMP read failed")
        }
        if size < buffer.count {
            buffer.removeLast(buffer.count - size)
        }
        return buffer
    }

    private static func parseSockaddrs(_ raw: UnsafeRawBufferPointer,
                                       start: Int, end: Int,
                                       mask: Int32) -> [ParsedSockaddr?] {
        var result = [ParsedSockaddr?](repeating: nil, count: 8)
        let bits = UInt32(bitPattern: mask)
        var cursor = start
        for bit in 0..<8 where bits & (1 << UInt32(bit)) != 0 {
            guard cursor + 2 <= end else { break }
            let saLength = Int(raw[cursor])
            let consumed = max(4, (saLength + 3) & ~3)
            guard cursor + consumed <= end else { break }
            if bit == 2 {
                if saLength > 0, cursor + saLength <= end {
                    result[bit] = ParsedSockaddr(
                        family: 0, text: "", bytes: [], scopeID: 0,
                        linkIndex: 0, linkName: "",
                        raw: Array(raw[cursor..<(cursor + saLength)]))
                }
            } else if saLength >= 2, cursor + saLength <= end {
                result[bit] = parseSockaddr(raw, offset: cursor, length: saLength)
            }
            cursor += consumed
        }
        return result
    }

    private static func parseSockaddr(_ raw: UnsafeRawBufferPointer,
                                      offset: Int,
                                      length: Int) -> ParsedSockaddr? {
        let family = Int32(raw[offset + 1])
        switch family {
        case AF_INET:
            guard length >= 8 else { return nil }
            let bytes = Array(raw[(offset + 4)..<(offset + 8)])
            return ParsedSockaddr(family: family,
                                  text: KBInterop.formatAddress(family: 4, bytes: bytes),
                                  bytes: bytes, scopeID: 0,
                                  linkIndex: 0, linkName: "")
        case AF_INET6:
            guard length >= 24 else { return nil }
            var bytes = Array(raw[(offset + 8)..<(offset + 24)])
            var scope = length >= 28
                ? raw.loadUnaligned(fromByteOffset: offset + 24, as: UInt32.self)
                : 0
            if hasEmbeddedScope(bytes) {
                let embedded = UInt32(bytes[2]) << 8 | UInt32(bytes[3])
                if scope == 0 { scope = embedded }
                bytes[2] = 0
                bytes[3] = 0
            }
            return ParsedSockaddr(family: family,
                                  text: KBInterop.formatAddress(family: 6, bytes: bytes),
                                  bytes: bytes, scopeID: scope,
                                  linkIndex: 0, linkName: "")
        case AF_LINK:
            guard length >= 8 else { return nil }
            let index = raw.loadUnaligned(fromByteOffset: offset + 2, as: UInt16.self)
            let nameLength = Int(raw[offset + 5])
            let addressLength = Int(raw[offset + 6])
            let name: String
            if nameLength > 0, offset + 8 + nameLength <= offset + length {
                name = String(decoding: raw[(offset + 8)..<(offset + 8 + nameLength)],
                              as: UTF8.self)
            } else {
                name = ""
            }
            var mac = ""
            let macStart = offset + 8 + nameLength
            if addressLength == 6, macStart + 6 <= offset + length {
                mac = raw[macStart..<(macStart + 6)]
                    .map { String(format: "%02x", $0) }
                    .joined(separator: ":")
            }
            return ParsedSockaddr(family: family, text: name, bytes: [],
                                  scopeID: 0, linkIndex: index, linkName: name,
                                  linkMAC: mac)
        default:
            return nil
        }
    }

    private static func leadingOnes(_ bytes: [UInt8]) -> Int {
        var count = 0
        for byte in bytes {
            if byte == 0xFF {
                count += 8
                continue
            }
            var value = byte
            while value & 0x80 != 0 {
                count += 1
                value <<= 1
            }
            break
        }
        return count
    }

    private static func interfaceName(index: UInt16) -> String? {
        guard index > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 32)
        guard if_indextoname(UInt32(index), &buffer) != nil else { return nil }
        return String(cString: buffer)
    }

    private static func hasEmbeddedScope(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { return true }
        if bytes[0] == 0xFF, bytes[1] & 0x0F <= 0x02 { return true }
        return false
    }

    private static func addressScope(_ address: ParsedSockaddr,
                                     interfaceName: String) -> String {
        guard address.family == AF_INET6 else { return "" }
        if address.scopeID != 0 {
            var buffer = [CChar](repeating: 0, count: 32)
            if if_indextoname(address.scopeID, &buffer) != nil {
                return String(cString: buffer)
            }
        }
        if address.text.lowercased().hasPrefix("fe80") {
            return interfaceName
        }
        return ""
    }

    private static func flagsText(_ flags: Int32) -> (compact: String, names: String) {
        var compact = ""
        var names: [String] = []
        for definition in flagDefinitions where flags & definition.bit != 0 {
            compact += definition.letter
            names.append(definition.name)
        }
        return (compact, names.joined(separator: ", "))
    }
}
