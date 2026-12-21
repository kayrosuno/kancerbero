import Foundation
import Network
import NetworkExtension
import Darwin
import os

/// macOS DNS proxy provider. The system routes cleartext DNS flows (UDP and
/// TCP port 53) through it; each flow is relayed to its original resolver by
/// `DNSFlowSession`. It shares the process and the single XPC endpoint with
/// `FilterDataProvider`.
final class DNSProxyProvider: NEDNSProxyProvider, NEAppProxyUDPFlowHandling {
    private let core = FilterCore.shared
    private let log = Logger(subsystem: "uno.kayros.kancerbero.filter", category: "dns")

    override func startProxy(options: [String: Any]? = nil,
                             completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        core.startDNS(provider: self)
        completionHandler(nil)
    }

    override func stopProxy(with reason: NEProviderStopReason,
                            completionHandler: @escaping @Sendable () -> Void) {
        core.stopDNS()
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        accept(flow, initialRemoteEndpoint: nil)
    }

    func handleNewUDPFlow(_ flow: NEAppProxyUDPFlow,
                          initialRemoteFlowEndpoint remoteEndpoint: Network.NWEndpoint) -> Bool {
        accept(flow, initialRemoteEndpoint: remoteEndpoint)
    }

    private func accept(_ flow: NEAppProxyFlow,
                        initialRemoteEndpoint: Network.NWEndpoint?) -> Bool {
        // Defence in depth against an upstream connection being proxied back
        // into this provider. The system is expected not to route it here.
        let identity = FilterProcessIdentity.resolve(metaData: flow.metaData)
        if identity.pid == getpid() {
            log.debug("rejecting own DNS relay flow")
            return false
        }
        let resolvers = DNSResolverSelector.resolvers(from: systemDNSSettings)
        return core.acceptDNSFlow(flow,
                                  initialRemoteEndpoint: initialRemoteEndpoint,
                                  resolvers: resolvers)
    }
}
