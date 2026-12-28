import Darwin
import Foundation
import KancerberoCore
import os

private let logger = Logger(subsystem: "uno.kayros.kancerbero", category: "daemon")

/// Sendable wrapper for an XPC reply closure used from a detached task.
private final class ReplyBox: @unchecked Sendable {
    private let reply: (Data?, NSError?) -> Void

    init(_ reply: @escaping (Data?, NSError?) -> Void) {
        self.reply = reply
    }

    func send(_ data: Data?) {
        reply(data, nil)
    }
}

/// Small Sendable wrapper so the subscription task can hold the client proxy.
private final class ClientSink: @unchecked Sendable {
    private let proxy: KancerberoClientXPC

    init(proxy: KancerberoClientXPC) {
        self.proxy = proxy
    }

    func push(_ data: Data) {
        proxy.push(data)
    }
}

final class DaemonService: NSObject, KancerberoDaemonXPC, @unchecked Sendable {
    /// Shared with every service so the daemon keeps a single NStatManager
    /// for its lifetime instead of building a new source table per client.
    private let collector: CollectionActor
    private let lock = NSLock()
    private weak var connection: NSXPCConnection?
    private var task: Task<Void, Never>?
    private var sequence: UInt64 = 0
    private var subscribedAt: Date?
    private let canControl: Bool
    private let canTrash: Bool
    private let canSignal: Bool
    private let canUnlock: Bool
    private let peer: PeerIdentity
    private var actionTimestamps: [Date] = []
    private var trashTimestamps: [Date] = []
    private var trashInFlight = false
    private var signalTimestamps: [Date] = []
    private var signalInFlight = false

    init(peer: PeerIdentity, canControl: Bool, canTrash: Bool, canSignal: Bool,
         canUnlock: Bool, connection: NSXPCConnection, collector: CollectionActor) {
        self.peer = peer
        self.canControl = canControl
        self.canTrash = canTrash
        self.canSignal = canSignal
        self.canUnlock = canUnlock
        self.connection = connection
        self.collector = collector
        super.init()
    }

    func connectionInvalidated() {
        lock.lock()
        task?.cancel()
        task = nil
        connection = nil
        lock.unlock()
        logger.notice("client disconnected")
    }

    func handshake(_ message: Data, reply: @escaping (Data) -> Void) {
        let request = (try? KBWireCodec.decode(KBHelloRequest.self, from: message))
            ?? KBHelloRequest()
        let response = KBHelloResponse(capabilities: KBCapabilitiesProbe.current())
        logger.notice("handshake app=\(request.appVersion, privacy: .public) build=\(request.appBuild ?? "?", privacy: .public) schema=\(request.schemaVersion)")
        guard let data = try? KBWireCodec.encode(response) else {
            reply(Data())
            return
        }
        reply(data)
    }

    func subscribe(_ config: Data, reply: @escaping (Data?, NSError?) -> Void) {
        guard let subscription = try? KBWireCodec.decode(KBSubscription.self, from: config) else {
            reply(nil, NSError(domain: "kancerbero", code: 1,
                               userInfo: [NSLocalizedDescriptionKey: "invalid subscription"]))
            return
        }

        lock.lock()
        let connection = self.connection
        task?.cancel()
        task = nil
        lock.unlock()

        guard let connection else {
            reply(nil, NSError(domain: "kancerbero", code: 2,
                               userInfo: [NSLocalizedDescriptionKey: "no connection"]))
            return
        }
        guard let proxy = connection.remoteObjectProxy as? KancerberoClientXPC else {
            reply(nil, NSError(domain: "kancerbero", code: 3,
                               userInfo: [NSLocalizedDescriptionKey: "client does not export the callback interface"]))
            return
        }

        let interval = min(max(subscription.interval, 0.5), 10.0)
        let needs = subscription.needs ?? .all
        let sink = ClientSink(proxy: proxy)
        let newTask = Task { [weak self, sink] in
            var sequence: UInt64 = 0
            while !Task.isCancelled {
                guard let self else { return }
                var collection = await self.collector.refresh(cadence: interval,
                                                              needs: needs)
                collection.mode = geteuid() == 0 ? .daemonFull : .daemonRestricted
                let capabilities = KBCapabilitiesProbe.current()
                let diagnostics = KBDiagnostics(
                    sourceCount: collection.sources.count,
                    tickDurationMilliseconds: 0,
                    lastError: collection.error
                )
                let payload = KBSnapshotPayload(
                    collection: collection,
                    capabilities: capabilities,
                    diagnostics: diagnostics
                )
                if let payloadData = try? KBWireCodec.encode(payload) {
                    sequence &+= 1
                    let envelope = KBWireEnvelope(
                        kind: .snapshot,
                        sequence: sequence,
                        monotonicNanoseconds: collection.monotonicNanoseconds,
                        payload: payloadData
                    )
                    if let data = try? KBWireCodec.encode(envelope) {
                        sink.push(data)
                    }
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }

        lock.lock()
        task = newTask
        subscribedAt = Date()
        lock.unlock()

        logger.notice("subscribed interval=\(interval) topics=\(subscription.topics.count)")
        reply(Data(), nil)
    }

    func request(_ message: Data, reply: @escaping (Data?, NSError?) -> Void) {
        guard let request = try? KBWireCodec.decode(KBRequestMessage.self, from: message) else {
            reply(nil, NSError(domain: "kancerbero", code: 4,
                               userInfo: [NSLocalizedDescriptionKey: "invalid request"]))
            return
        }

        switch request.kind {
        case .snapshot:
            let box = ReplyBox(reply)
            Task { [collector] in
                var collection = await collector.refresh()
                collection.mode = geteuid() == 0 ? .daemonFull : .daemonRestricted
                let payload = KBSnapshotPayload(
                    collection: collection,
                    capabilities: KBCapabilitiesProbe.current(),
                    diagnostics: KBDiagnostics(sourceCount: collection.sources.count,
                                               lastError: collection.error)
                )
                box.send(try? KBWireCodec.encode(payload))
            }
        case .processDetail:
            guard let pid = request.pid, pid > 0 else {
                reply(nil, NSError(domain: "kancerbero", code: 5,
                                   userInfo: [NSLocalizedDescriptionKey: "missing pid"]))
                return
            }
            let box = ReplyBox(reply)
            Task {
                let detail = await Self.processDetail(pid: pid)
                let payload = KBDetailPayload(detail: detail)
                box.send(try? KBWireCodec.encode(payload))
            }
        case .daemonServices:
            let box = ReplyBox(reply)
            Task {
                let snapshot = await Task.detached(priority: .utility) {
                    DaemonsCollector(domain: .system).snapshot()
                }.value
                box.send(try? KBWireCodec.encode(KBDaemonSnapshotPayload(snapshot: snapshot)))
            }
        case .daemonAction:
            guard let actionRequest = request.daemonRequest else {
                reply(nil, NSError(domain: "kancerbero", code: 6,
                                   userInfo: [NSLocalizedDescriptionKey: "missing daemon action"]))
                return
            }
            guard actionRequest.domain == .system else {
                reply(nil, NSError(domain: "kancerbero", code: 7,
                                   userInfo: [NSLocalizedDescriptionKey: "gui/user actions run in the app"]))
                return
            }
            guard isControlAllowed() else {
                logger.warning("rejected daemon action from unauthorized client")
                reply(nil, NSError(domain: "kancerbero", code: 8,
                                   userInfo: [NSLocalizedDescriptionKey: "client is not authorized to control services"]))
                return
            }
            guard allowActionRate() else {
                reply(nil, NSError(domain: "kancerbero", code: 9,
                                   userInfo: [NSLocalizedDescriptionKey: "too many actions, wait a minute"]))
                return
            }
            let box = ReplyBox(reply)
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    let run = LaunchctlRunner.action(actionRequest)
                    let snapshot = DaemonsCollector(domain: .system).snapshot()
                    let message = run.ok
                        ? "\(actionRequest.action.rawValue) \(actionRequest.label)"
                        : (run.stderr.isEmpty ? "launchctl failed" : run.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                    return KBDaemonActionResult(ok: run.ok, message: message, snapshot: snapshot)
                }.value
                box.send(try? KBWireCodec.encode(KBDaemonActionResultPayload(result: result)))
            }
        case .trashItems:
            guard let trashRequest = request.trashRequest else {
                reply(nil, NSError(domain: "kancerbero", code: 10,
                                   userInfo: [NSLocalizedDescriptionKey: "missing trash request"]))
                return
            }
            guard isTrashAllowed() else {
                logger.warning("rejected trash request from unauthorized client")
                reply(nil, NSError(domain: "kancerbero", code: 11,
                                   userInfo: [NSLocalizedDescriptionKey: "client is not authorized to remove files"]))
                return
            }
            guard geteuid() == 0 else {
                reply(nil, NSError(domain: "kancerbero", code: 12,
                                   userInfo: [NSLocalizedDescriptionKey: "the root daemon is required"]))
                return
            }
            guard !trashRequest.items.isEmpty, trashRequest.items.count <= 256 else {
                reply(nil, NSError(domain: "kancerbero", code: 13,
                                   userInfo: [NSLocalizedDescriptionKey: "invalid number of items"]))
                return
            }
            guard allowTrashRate() else {
                reply(nil, NSError(domain: "kancerbero", code: 14,
                                   userInfo: [NSLocalizedDescriptionKey: "too many removal requests, wait a minute"]))
                return
            }
            let box = ReplyBox(reply)
            let peer = self.peer
            Task.detached(priority: .userInitiated) { [weak self] in
                let results = PrivilegedTrasher.trash(items: trashRequest.items,
                                                      peer: peer)
                self?.finishTrashRequest()
                box.send(try? KBWireCodec.encode(KBTrashResponsePayload(results: results)))
            }
        case .processSignal:
            guard let signalRequest = request.signalRequest else {
                reply(nil, NSError(domain: "kancerbero", code: 15,
                                   userInfo: [NSLocalizedDescriptionKey: "missing signal request"]))
                return
            }
            guard isSignalAllowed() else {
                logger.warning("rejected signal request from unauthorized client")
                reply(nil, NSError(domain: "kancerbero", code: 16,
                                   userInfo: [NSLocalizedDescriptionKey: "client is not authorized to signal processes"]))
                return
            }
            guard allowSignalRate() else {
                reply(nil, NSError(domain: "kancerbero", code: 17,
                                   userInfo: [NSLocalizedDescriptionKey: "too many signal requests, wait a minute"]))
                return
            }
            let box = ReplyBox(reply)
            let peer = self.peer
            Task.detached(priority: .userInitiated) { [weak self] in
                defer { self?.finishSignalRequest() }
                let result = ProcessSignalService.signal(signalRequest, peer: peer)
                box.send(try? KBWireCodec.encode(
                    KBProcessSignalResponsePayload(result: result)))
            }
        case .unlockVolume:
            guard let unlockRequest = request.unlockRequest else {
                reply(nil, NSError(domain: "kancerbero", code: 18,
                                   userInfo: [NSLocalizedDescriptionKey: "missing unlock request"]))
                return
            }
            guard isUnlockAllowed() else {
                logger.warning("rejected unlock request from unauthorized client")
                reply(nil, NSError(domain: "kancerbero", code: 19,
                                   userInfo: [NSLocalizedDescriptionKey: "client is not authorized to unlock volumes"]))
                return
            }
            guard geteuid() == 0 else {
                reply(nil, NSError(domain: "kancerbero", code: 20,
                                   userInfo: [NSLocalizedDescriptionKey: "the root daemon is required"]))
                return
            }
            guard UnlockRateLimiter.shared.allow() else {
                reply(nil, NSError(domain: "kancerbero", code: 21,
                                   userInfo: [NSLocalizedDescriptionKey: "too many unlock attempts, wait a minute"]))
                return
            }
            let box = ReplyBox(reply)
            let peer = self.peer
            Task.detached(priority: .userInitiated) {
                defer { UnlockRateLimiter.shared.finish() }
                let result = VolumeUnlockService.unlock(unlockRequest, peer: peer)
                box.send(try? KBWireCodec.encode(
                    KBUnlockVolumeResponsePayload(result: result)))
            }
        }
    }

    func unsubscribe() {
        lock.lock()
        task?.cancel()
        task = nil
        lock.unlock()
        logger.notice("unsubscribed")
    }

    private func isControlAllowed() -> Bool {
        canControl
    }

    private func isTrashAllowed() -> Bool {
        canTrash
    }

    private func isSignalAllowed() -> Bool {
        canSignal
    }

    private func isUnlockAllowed() -> Bool {
        canUnlock
    }

    private func allowActionRate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = Date().addingTimeInterval(-60)
        actionTimestamps.removeAll { $0 < cutoff }
        guard actionTimestamps.count < 10 else { return false }
        actionTimestamps.append(Date())
        return true
    }

    /// Destructive requests are slower and rarer: one in flight and a handful
    /// per minute, so a misbehaving client cannot thrash the disk.
    private func allowTrashRate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !trashInFlight else { return false }
        let cutoff = Date().addingTimeInterval(-60)
        trashTimestamps.removeAll { $0 < cutoff }
        guard trashTimestamps.count < 6 else { return false }
        trashTimestamps.append(Date())
        trashInFlight = true
        return true
    }

    private func finishTrashRequest() {
        lock.lock()
        trashInFlight = false
        lock.unlock()
    }

    /// Signals are destructive but cheap: one in flight and a handful per
    /// minute per connection.
    private func allowSignalRate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !signalInFlight else { return false }
        let cutoff = Date().addingTimeInterval(-60)
        signalTimestamps.removeAll { $0 < cutoff }
        guard signalTimestamps.count < 10 else { return false }
        signalTimestamps.append(Date())
        signalInFlight = true
        return true
    }

    private func finishSignalRequest() {
        lock.lock()
        signalInFlight = false
        lock.unlock()
    }

    private static func processDetail(pid: Int32) async -> KBProcessDetail {
        var process = KBProcessInfo(pid: pid)
        if let found = try? ProcessCollector.snapshot().first(where: { $0.pid == pid }) {
            process = found
        }
        let vm = ProcessVMInfoReader.current(pid: pid)
        do {
            let sockets = try SocketCollector.snapshot(pid: pid)
            let files = try OpenFileCollector.snapshot(pid: pid)
            let openFiles = files.map {
                KBOpenFileSample(fd: $0.fd, type: $0.typeName, path: $0.path,
                                 size: Int64(clamping: $0.size))
            }
            return KBProcessDetail(process: process, sockets: sockets,
                                   openFiles: openFiles,
                                   privateMemoryBytes: vm?.privateBytes,
                                   sharedMemoryBytes: vm?.sharedBytes)
        } catch {
            return KBProcessDetail(process: process, restricted: true,
                                   source: "libproc", processGone: true,
                                   privateMemoryBytes: vm?.privateBytes,
                                   sharedMemoryBytes: vm?.sharedBytes)
        }
    }
}
