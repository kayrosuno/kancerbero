import Foundation
import Network
import NetworkExtension
import Darwin

/// A numeric DNS resolver the proxy can forward to. Names are deliberately
/// rejected: resolving an upstream name would require the DNS system that this
/// extension is proxying.
struct DNSResolver: Sendable, Hashable {
    var address: String
    var port: UInt16

    init?(address: String, port: UInt16 = 53) {
        guard DNSResolver.isNumericAddress(address), port > 0 else { return nil }
        self.address = address
        self.port = port
    }

    /// Builds a resolver from a flow endpoint, accepting only numeric hosts.
    init?(endpoint: Network.NWEndpoint?) {
        guard let endpoint else { return nil }
        guard case .hostPort(let host, let port) = endpoint else { return nil }
        let address: String
        switch host {
        case .ipv4(let value):
            address = String(describing: value)
        case .ipv6(let value):
            address = String(describing: value)
        case .name:
            return nil
        @unknown default:
            return nil
        }
        self.init(address: address,
                  port: port.rawValue == 0 ? 53 : port.rawValue)
    }

    var isLoopback: Bool {
        address == "::1" || address.hasPrefix("127.")
    }

    var endpoint: Network.NWEndpoint {
        .hostPort(host: Network.NWEndpoint.Host(address),
                  port: Network.NWEndpoint.Port(rawValue: port)
                      ?? Network.NWEndpoint.Port(rawValue: 53)!)
    }

    static func isNumericAddress(_ address: String) -> Bool {
        var ipv4 = in_addr()
        if inet_pton(AF_INET, address, &ipv4) == 1 { return true }
        var ipv6 = in6_addr()
        return inet_pton(AF_INET6, address, &ipv6) == 1
    }
}

enum DNSResolverSelector {
    /// Extracts cleartext numeric resolvers from the system DNS settings.
    /// DoH/DoT settings usually carry no `servers`, so they are ignored.
    static func resolvers(from settings: [NEDNSSettings]?) -> [DNSResolver] {
        var seen: Set<DNSResolver> = []
        for setting in settings ?? [] where setting.dnsProtocol == .cleartext {
            for server in setting.servers {
                if let resolver = DNSResolver(address: server),
                   !resolver.isLoopback {
                    seen.insert(resolver)
                }
            }
        }
        return Array(seen)
    }
}
