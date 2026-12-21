import Foundation

/// One entry of the system routing table, read from the routing socket sysctl.
public struct KBRouteEntry: Sendable, Identifiable, Hashable {
    /// 4 or 6.
    public var family: Int
    public var destination: String
    public var gateway: String
    /// Compact netstat-style flag letters (e.g. "UGScg").
    public var flags: String
    /// Full flag names for the tooltip (e.g. "UP, GATEWAY, STATIC").
    public var flagDescription: String
    public var interfaceName: String
    public var use: Int
    public var refs: Int
    public var mtu: Int
    public var expire: Int

    public var id: String {
        "\(family)|\(destination)|\(gateway)|\(interfaceName)|\(flags)|\(mtu)"
    }
    public var familyRank: Int { family }
    public var familyLabel: String { family == 6 ? "IPv6" : "IPv4" }

    public init(family: Int, destination: String, gateway: String,
                flags: String, flagDescription: String, interfaceName: String,
                use: Int, refs: Int, mtu: Int, expire: Int) {
        self.family = family
        self.destination = destination
        self.gateway = gateway
        self.flags = flags
        self.flagDescription = flagDescription
        self.interfaceName = interfaceName
        self.use = use
        self.refs = refs
        self.mtu = mtu
        self.expire = expire
    }
}
