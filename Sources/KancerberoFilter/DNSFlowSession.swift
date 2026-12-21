import Foundation
import Network
import NetworkExtension
import os
import KancerberoFilterContract

/// Relays one DNS flow to the resolver it was originally addressed to and
/// records the queries and responses. Every method that mutates state runs on
/// the engine's serial DNS queue.
///
/// The relay forwards bytes *before* parsing them: a malformed DNS packet, a
/// parser bug or a capture-store failure can never break name resolution.
final class DNSFlowSession: @unchecked Sendable {
    private struct QueryKey: Hashable {
        var messageID: UInt16
        var name: String
        var type: UInt16
        var dnsClass: UInt16
    }

    private struct PendingQuery {
        var id: UUID
        var record: DNSQueryRecord
    }

    private struct UpstreamKey: Hashable {
        var resolver: DNSResolver
        var clientEndpoint: NWEndpoint?
    }

    private enum RelayError: Error {
        case noResolver
        case noConnection
    }

    private let id: UUID
    private let flow: NEAppProxyFlow
    private let resolvers: [DNSResolver]
    private let queue: DispatchQueue
    private weak var engine: DNSProxyEngine?
    private let identity: FilterProcessIdentity
    private let isUDP: Bool
    private let tcpResolver: DNSResolver?
    private let tcpRemoteEndpoint: NWEndpoint?
    private let log = Logger(subsystem: "uno.kayros.kancerbero.filter", category: "dns")

    private var upstreams: [UpstreamKey: NWConnection] = [:]
    private var pending: [QueryKey: PendingQuery] = [:]
    private var tcpOut = DNSTCPFramer()
    private var tcpIn = DNSTCPFramer()
    private var closed = false
    private let maxPendingQueries = 32

    init(id: UUID,
         flow: NEAppProxyFlow,
         initialRemoteEndpoint: Network.NWEndpoint?,
         resolvers: [DNSResolver],
         queue: DispatchQueue,
         engine: DNSProxyEngine) {
        self.id = id
        self.flow = flow
        self.resolvers = resolvers
        self.queue = queue
        self.engine = engine
        self.identity = FilterProcessIdentity.resolve(metaData: flow.metaData)

        if let tcp = flow as? NEAppProxyTCPFlow {
            isUDP = false
            let endpoint = initialRemoteEndpoint ?? tcp.remoteFlowEndpoint
            tcpRemoteEndpoint = endpoint
            tcpResolver = DNSResolver(endpoint: endpoint) ?? resolvers.first
        } else {
            isUDP = true
            tcpResolver = nil
            tcpRemoteEndpoint = nil
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard !closed else { return }
        flow.open(withLocalFlowEndpoint: nil) { [weak self] error in
            guard let self else { return }
            self.queue.async { [self] in
                guard !self.closed else { return }
                if let error {
                    self.fail(error, message: "DNS flow open failed")
                    return
                }
                if self.isUDP {
                    self.readUDP()
                } else {
                    self.startTCP()
                }
            }
        }
    }

    func stop() {
        finish(pendingStatus: .unanswered)
    }

    private func startTCP() {
        guard let resolver = tcpResolver else {
            fail(RelayError.noResolver, message: "DNS flow has no usable resolver")
            return
        }
        guard upstream(resolver: resolver, udp: false) != nil else {
            fail(RelayError.noConnection, message: "DNS upstream connection failed")
            return
        }
        readTCP(resolver: resolver)
    }

    private func finish(pendingStatus: DNSQueryStatus? = nil,
                        closeError: Error? = nil) {
        guard !closed else { return }
        closed = true
        if let pendingStatus {
            flushPending(status: pendingStatus)
        }
        for connection in upstreams.values { connection.cancel() }
        upstreams.removeAll()
        if let closeError {
            flow.closeReadWithError(closeError)
            flow.closeWriteWithError(closeError)
        }
        engine?.sessionFinished(id)
    }

    private func fail(_ error: Error, message: String) {
        engine?.noteError(message)
        finish(pendingStatus: .failed, closeError: error)
    }

    private func flushPending(status: DNSQueryStatus) {
        let ids = pending.values.map(\.id)
        pending.removeAll()
        if !ids.isEmpty {
            if status == .failed {
                engine?.markFailed(ids)
            } else {
                engine?.markUnanswered(ids)
            }
        }
    }

    // MARK: - UDP

    private func readUDP() {
        guard !closed, let udp = flow as? NEAppProxyUDPFlow else { return }
        udp.readDatagrams { [weak self] (datagrams: [(Data, Network.NWEndpoint)]?,
                                        error: (any Error)?) in
            guard let self else { return }
            self.queue.async { [self] in
                guard !self.closed else { return }
                if let error {
                    self.fail(error, message: "DNS datagram read failed")
                    return
                }
                guard let datagrams, !datagrams.isEmpty else {
                    self.finish(pendingStatus: .unanswered)
                    return
                }
                for (data, endpoint) in datagrams {
                    self.handleUDPDatagram(data, remoteEndpoint: endpoint)
                }
                self.readUDP()
            }
        }
    }

    private func handleUDPDatagram(_ data: Data,
                                   remoteEndpoint: Network.NWEndpoint) {
        guard let resolver = DNSResolver(endpoint: remoteEndpoint) ?? resolvers.first
        else {
            fail(RelayError.noResolver, message: "DNS flow has no usable resolver")
            return
        }

        // Forward first. The serial queue guarantees the pending entry created
        // below exists before a response callback can run.
        forwardUDP(data, resolver: resolver, clientEndpoint: remoteEndpoint)

        guard let message = try? DNSMessageParser.parse(data),
              !message.isResponse else {
            return
        }
        registerQueries(message, resolver: resolver, transport: "udp")
    }

    private func forwardUDP(_ data: Data,
                            resolver: DNSResolver,
                            clientEndpoint: NWEndpoint) {
        guard let connection = upstream(resolver: resolver,
                                        udp: true,
                                        clientEndpoint: clientEndpoint) else {
            fail(RelayError.noConnection, message: "DNS upstream connection failed")
            return
        }
        let key = UpstreamKey(resolver: resolver, clientEndpoint: clientEndpoint)
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard error != nil, let self else { return }
            self.queue.async { [self] in
                self.engine?.noteError("DNS upstream send failed")
                self.cancelUpstream(key)
            }
        })
    }

    private func handleUDPResponse(_ data: Data, key: UpstreamKey) {
        guard let udp = flow as? NEAppProxyUDPFlow else { return }
        let replyEndpoint = key.clientEndpoint ?? key.resolver.endpoint
        udp.writeDatagrams([(data, replyEndpoint)]) { [weak self] error in
            guard error != nil, let self else { return }
            self.queue.async { self.engine?.noteError("DNS datagram write failed") }
        }

        guard let message = try? DNSMessageParser.parse(data),
              message.isResponse else {
            return
        }
        applyResponse(message, resolver: key.resolver, transport: "udp")
    }

    // MARK: - TCP

    private func readTCP(resolver: DNSResolver) {
        guard !closed, let tcp = flow as? NEAppProxyTCPFlow else { return }
        tcp.readData { [weak self] data, error in
            guard let self else { return }
            self.queue.async { [self] in
                guard !self.closed else { return }
                if let error {
                    self.fail(error, message: "DNS stream read failed")
                    return
                }
                guard let data else {
                    self.finish(pendingStatus: .unanswered)
                    return
                }
                if data.isEmpty {
                    self.closeUpstreamWrites()
                    return
                }

                self.forwardTCP(data, resolver: resolver)

                if let frames = try? self.tcpOut.append(data) {
                    for frame in frames {
                        guard let message = try? DNSMessageParser.parse(frame),
                              !message.isResponse else { continue }
                        self.registerQueries(message,
                                             resolver: resolver,
                                             transport: "tcp")
                    }
                }
                self.readTCP(resolver: resolver)
            }
        }
    }

    private func forwardTCP(_ data: Data, resolver: DNSResolver) {
        guard let connection = upstream(resolver: resolver, udp: false) else {
            fail(RelayError.noConnection, message: "DNS upstream connection failed")
            return
        }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard error != nil, let self else { return }
            self.queue.async { self.engine?.noteError("DNS upstream send failed") }
        })
    }

    private func closeUpstreamWrites() {
        for connection in upstreams.values {
            connection.send(content: nil,
                            contentContext: .finalMessage,
                            isComplete: true,
                            completion: .contentProcessed { _ in })
        }
    }

    // MARK: - Upstream connections

    private func upstream(resolver: DNSResolver,
                          udp: Bool,
                          clientEndpoint: NWEndpoint? = nil) -> NWConnection? {
        let key = UpstreamKey(resolver: resolver,
                              clientEndpoint: udp ? clientEndpoint : nil)
        if let existing = upstreams[key] { return existing }

        let parameters: NWParameters = udp ? .udp : .tcp
        // Do not copy the proxied flow's metadata onto the relay connection:
        // the upstream must stay attributed to this extension so the content
        // filter allows it as its own relay and the DNS proxy does not route
        // it back into itself.
        let target = upstreamTarget(resolver: resolver,
                                    udp: udp,
                                    clientEndpoint: clientEndpoint)
        let connection = NWConnection(to: target, using: parameters)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.queue.async {
                switch state {
                case .failed:
                    if self.isUDP {
                        self.cancelUpstream(key)
                    } else {
                        self.fail(RelayError.noConnection,
                                  message: "DNS upstream connection failed")
                    }
                case .cancelled:
                    self.cancelUpstream(key)
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
        upstreams[key] = connection
        if udp {
            receiveUDP(key: key)
        } else {
            receiveTCP(resolver: resolver)
        }
        return connection
    }

    /// Uses the exact endpoint supplied by the client when it is a numeric
    /// host so scope/interface metadata survives; otherwise falls back to the
    /// numeric system resolver.
    private func upstreamTarget(resolver: DNSResolver,
                                udp: Bool,
                                clientEndpoint: NWEndpoint?) -> NWEndpoint {
        if udp, let clientEndpoint, DNSResolver(endpoint: clientEndpoint) != nil {
            return clientEndpoint
        }
        if !udp, let tcpRemoteEndpoint, DNSResolver(endpoint: tcpRemoteEndpoint) != nil {
            return tcpRemoteEndpoint
        }
        return resolver.endpoint
    }

    private func cancelUpstream(_ key: UpstreamKey) {
        if let connection = upstreams.removeValue(forKey: key) {
            connection.cancel()
        }
    }

    private func receiveUDP(key: UpstreamKey) {
        guard let connection = upstreams[key] else { return }
        connection.receiveMessage { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async { [self] in
                guard !self.closed else { return }
                if error != nil {
                    self.engine?.noteError("DNS upstream receive failed")
                    self.cancelUpstream(key)
                    return
                }
                if let data, !data.isEmpty {
                    self.handleUDPResponse(data, key: key)
                }
                if isComplete {
                    self.cancelUpstream(key)
                } else {
                    self.receiveUDP(key: key)
                }
            }
        }
    }

    private func receiveTCP(resolver: DNSResolver) {
        let key = UpstreamKey(resolver: resolver, clientEndpoint: nil)
        guard let connection = upstreams[key] else { return }
        connection.receive(minimumIncompleteLength: 1,
                           maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async { [self] in
                guard !self.closed else { return }
                if let error {
                    self.fail(error, message: "DNS upstream read failed")
                    return
                }
                if let data, !data.isEmpty {
                    self.writeTCP(data)

                    if let frames = try? self.tcpIn.append(data) {
                        for frame in frames {
                            guard let message = try? DNSMessageParser.parse(frame),
                                  message.isResponse else { continue }
                            self.applyResponse(message,
                                               resolver: resolver,
                                               transport: "tcp")
                        }
                    }
                }
                if isComplete {
                    self.flow.closeWriteWithError(nil)
                    self.cancelUpstream(key)
                } else {
                    self.receiveTCP(resolver: resolver)
                }
            }
        }
    }

    private func writeTCP(_ data: Data) {
        guard let tcp = flow as? NEAppProxyTCPFlow else { return }
        tcp.write(data) { [weak self] error in
            guard error != nil, let self else { return }
            self.queue.async { [self] in
                self.engine?.noteError("DNS stream write failed")
            }
        }
    }

    // MARK: - Capture

    private func registerQueries(_ message: DNSMessage,
                                  resolver: DNSResolver,
                                  transport: String) {
        let now = Date()
        let endpoint = FilterEndpoint(address: resolver.address, port: resolver.port)

        for question in message.questions.prefix(4) {
            let name = DNSMessageParser.canonicalName(question.name)
            let key = QueryKey(messageID: message.id,
                               name: name,
                               type: question.type,
                               dnsClass: question.dnsClass)

            // A retransmission of a query still in flight reuses its record.
            if let existing = pending[key],
               now.timeIntervalSince(existing.record.startedAt) < 2 {
                continue
            }

            let record = DNSQueryRecord(name: name.isEmpty ? "." : name,
                                        type: DNSRecordType.label(for: question.type),
                                        typeCode: question.type,
                                        transport: transport,
                                        resolver: endpoint,
                                        pid: identity.pid,
                                        processName: identity.name,
                                        executablePath: identity.path,
                                        startedAt: now,
                                        status: .pending)
            makeRoomForPending(at: now)
            pending[key] = PendingQuery(id: record.id, record: record)
            engine?.enqueueQuery(record)
        }
    }

    /// Unanswered queries stay in `pending` until their record times out in the
    /// engine; bound the map so a long-lived DNS flow cannot grow without limit.
    private func makeRoomForPending(at now: Date) {
        guard pending.count >= maxPendingQueries else { return }
        pending = pending.filter {
            now.timeIntervalSince($0.value.record.startedAt) < 10
        }
        while pending.count >= maxPendingQueries,
              let oldest = pending.min(by: { $0.value.record.startedAt < $1.value.record.startedAt }) {
            pending.removeValue(forKey: oldest.key)
        }
    }

    private func applyResponse(_ message: DNSMessage,
                               resolver: DNSResolver,
                               transport: String) {
        guard let question = message.questions.first else { return }
        let name = DNSMessageParser.canonicalName(question.name)
        let key = QueryKey(messageID: message.id,
                           name: name,
                           type: question.type,
                           dnsClass: question.dnsClass)
        let now = Date()
        let answers = message.answers
            .compactMap { $0.data.displayValue }
            .prefix(8)
            .map { String($0.prefix(200)) }

        if let query = pending.removeValue(forKey: key) {
            var record = query.record
            record.answeredAt = now
            record.latencyMilliseconds = max(0,
                                             min(600_000,
                                                 Int(now.timeIntervalSince(record.startedAt) * 1000)))
            record.rcode = Int(message.rcode)
            record.answers = Array(answers)
            record.status = .answered
            engine?.upsert(record)
            log.debug("DNS response rcode \(message.rcode, privacy: .public) transport \(transport, privacy: .public)")
        } else {
            // A response whose query predates the proxy session: keep it
            // visible with no latency rather than dropping it.
            let record = DNSQueryRecord(name: name.isEmpty ? "." : name,
                                        type: DNSRecordType.label(for: question.type),
                                        typeCode: question.type,
                                        transport: transport,
                                        resolver: FilterEndpoint(address: resolver.address,
                                                                 port: resolver.port),
                                        pid: identity.pid,
                                        processName: identity.name,
                                        executablePath: identity.path,
                                        startedAt: now,
                                        answeredAt: now,
                                        latencyMilliseconds: nil,
                                        rcode: Int(message.rcode),
                                        answers: Array(answers),
                                        status: .answered)
            engine?.upsert(record)
        }
    }
}
