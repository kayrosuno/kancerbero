import Darwin
import Foundation

public struct KBCollectionSnapshot: Codable, Sendable {
    public var processes: [KBProcessInfo]
    public var interfaces: [KBInterfaceInfo]
    public var sources: [KBNStatSource]
    public var mode: KBMode
    public var privcheck: Int32
    public var isRoot: Bool
    public var error: String?
    public var generatedAt: Date
    public var monotonicNanoseconds: UInt64
    public var socketInventory: KBSocketInventory?
    public var hostMetrics: KBHostMetrics?

    public init(processes: [KBProcessInfo], interfaces: [KBInterfaceInfo],
                sources: [KBNStatSource], mode: KBMode, privcheck: Int32,
                isRoot: Bool, error: String?, generatedAt: Date,
                monotonicNanoseconds: UInt64,
                socketInventory: KBSocketInventory? = nil,
                hostMetrics: KBHostMetrics? = nil) {
        self.processes = processes
        self.interfaces = interfaces
        self.sources = sources
        self.mode = mode
        self.privcheck = privcheck
        self.isRoot = isRoot
        self.error = error
        self.generatedAt = generatedAt
        self.monotonicNanoseconds = monotonicNanoseconds
        self.socketInventory = socketInventory
        self.hostMetrics = hostMetrics
    }
}

/// Owns the collectors off the main actor. One instance is shared by the app
/// (local mode) and, later, by the daemon.
public actor CollectionActor {
    private let nstat = NStatCollector()
    private var nstatStarted = false
    private var lastSourceCounters: [String: KBCounters] = [:]
    private var lastInterfaceCounters: [UInt32: KBCounters] = [:]
    private var lastInterfaceRates: [UInt32: KBRates] = [:]
    private var lastProcessSampleNanoseconds: UInt64 = 0
    private var lastCounterSampleNanoseconds: UInt64 = 0
    private var privcheck: Int32 = -1
    private var socketInventory: KBSocketInventory?
    private var socketScanTask: Task<Void, Never>?
    private var lastSocketScanNanoseconds: UInt64 = 0
    private var hostSampler = HostMetricsSampler()
    private var processCPUTracker = ProcessCPUTracker()

    /// Per-process GPU time is an IOKit registry traversal and power assertions
    /// copy every assertion on the system. Both are heavier than the rest of
    /// the tick, so they are sampled less often and the last reading is held in
    /// between. The socket inventory is an even heavier scan.
    private static let gpuSampleIntervalNanoseconds: UInt64 = 5_000_000_000
    private static let powerAssertionSampleIntervalNanoseconds: UInt64 = 10_000_000_000
    private static let socketScanIntervalNanoseconds: UInt64 = 30_000_000_000
    private var lastGPUSampleNanoseconds: UInt64 = 0
    private var gpuAvailable = false
    private var lastPowerAssertionSampleNanoseconds: UInt64 = 0
    private var cachedPreventingSleepPIDs: Set<Int32>?

    public init() {}

    /// - Parameters:
    ///   - needs: work the caller is going to display. Anything left out is
    ///     skipped this tick; the default keeps the full collection.
    public func refresh(timeoutMilliseconds: Int32 = 50,
                        cadence: Double? = nil,
                        needs: KBCollectionNeeds = .all) -> KBCollectionSnapshot {
        let start = KBInterop.monotonicNanoseconds()
        // Read the GPU counters alongside the timestamp that defines the sample
        // window, so their delta and the divisor share an origin.
        let gpuDue = needs.contains(.processGPU)
            && (lastGPUSampleNanoseconds == 0
                || start &- lastGPUSampleNanoseconds >= Self.gpuSampleIntervalNanoseconds)
        var gpuTimes: [Int32: UInt64]?
        var gpuElapsed: Double?
        var gpuHold = false
        if gpuDue {
            gpuTimes = ProcessGPUUsageReader.current()
            gpuAvailable = gpuTimes != nil
            if lastGPUSampleNanoseconds != 0, start > lastGPUSampleNanoseconds {
                gpuElapsed = Double(start - lastGPUSampleNanoseconds) / 1_000_000_000.0
            }
            lastGPUSampleNanoseconds = start
        } else if needs.contains(.processGPU), gpuAvailable {
            gpuHold = true
        }
        var errorMessage: String?

        var statisticsPrivcheck: Int32 = -1
        if kb_sysctl_int("net.statistics_privcheck", &statisticsPrivcheck) == 0 {
            privcheck = statisticsPrivcheck
        }

        if !nstatStarted {
            do {
                try nstat.start()
                nstatStarted = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }

        var sources: [KBNStatSource] = []
        if nstatStarted {
            _ = nstat.poll(timeoutMilliseconds: timeoutMilliseconds)
            sources = nstat.snapshot()
        }

        var processes: [KBProcessInfo] = []
        do {
            processes = try ProcessCollector.snapshot()
        } catch {
            if errorMessage == nil { errorMessage = error.localizedDescription }
        }

        var interfaces: [KBInterfaceInfo] = []
        do {
            interfaces = try InterfaceCollector.snapshot()
        } catch {
            if errorMessage == nil { errorMessage = error.localizedDescription }
        }

        // Interface/flow counters were just read; timestamp that moment so the
        // rate divisor matches the counter interval even when the earlier
        // nstat/process collection takes a variable amount of time.
        let counterNow = KBInterop.monotonicNanoseconds()

        maybeStartSocketScan(processes: processes, sources: sources, now: counterNow,
                             enabled: needs.contains(.socketInventory))

        let processElapsed = lastProcessSampleNanoseconds == 0
            ? 0
            : start > lastProcessSampleNanoseconds
                ? Double(start - lastProcessSampleNanoseconds) / 1_000_000_000.0
                : 0
        let validProcessInterval = RateTiming.isValidGap(processElapsed,
                                                         cadence: cadence)

        let rateElapsed = lastCounterSampleNanoseconds == 0
            ? 0
            : counterNow > lastCounterSampleNanoseconds
                ? Double(counterNow - lastCounterSampleNanoseconds) / 1_000_000_000.0
                : 0
        let validRateInterval = RateTiming.isValidGap(rateElapsed, cadence: cadence)

        let host = hostSampler.sample(processes: processes,
                                      includeThermal: needs.contains(.temperature))
        if let host {
            processCPUTracker.annotate(&processes,
                                       elapsed: validProcessInterval ? processElapsed : 0,
                                       totalMemoryBytes: host.memory.totalBytes,
                                       coreCount: host.cpu.coreCount,
                                       cadence: cadence,
                                       gpuTimes: gpuTimes,
                                       gpuElapsed: gpuElapsed,
                                       gpuHold: gpuHold)
        }
        // Power assertions are a full CFDictionary of every assertion on the
        // system: sampled every ~10 s and reused in between.
        if needs.contains(.powerAssertions) {
            let powerDue = lastPowerAssertionSampleNanoseconds == 0
                || start &- lastPowerAssertionSampleNanoseconds
                    >= Self.powerAssertionSampleIntervalNanoseconds
            if powerDue {
                if let sleeping = PowerAssertionsReader.current() {
                    cachedPreventingSleepPIDs = sleeping
                }
                lastPowerAssertionSampleNanoseconds = start
            }
            if let sleeping = cachedPreventingSleepPIDs {
                for index in processes.indices {
                    guard var usage = processes[index].usage else { continue }
                    let pid = processes[index].pid
                    usage.preventingSleep = sleeping.contains(pid)
                    processes[index].usage = usage
                }
            }
        }

        var interfaceRates: [UInt32: KBRates] = [:]
        if validRateInterval {
            for index in sources.indices {
                let id = sources[index].id
                if let previous = lastSourceCounters[id] {
                    let delta = sources[index].counters.positiveDelta(from: previous)
                    sources[index].rates = KBRates(
                        rxBytesPerSecond: Double(delta.rxBytes) / rateElapsed,
                        txBytesPerSecond: Double(delta.txBytes) / rateElapsed,
                        rxPacketsPerSecond: Double(delta.rxPackets) / rateElapsed,
                        txPacketsPerSecond: Double(delta.txPackets) / rateElapsed
                    )
                }
            }
            for item in interfaces {
                if let previous = lastInterfaceCounters[item.id] {
                    let delta = item.counters.positiveDelta(from: previous)
                    interfaceRates[item.id] = KBRates(
                        rxBytesPerSecond: Double(delta.rxBytes) / rateElapsed,
                        txBytesPerSecond: Double(delta.txBytes) / rateElapsed,
                        rxPacketsPerSecond: Double(delta.rxPackets) / rateElapsed,
                        txPacketsPerSecond: Double(delta.txPackets) / rateElapsed
                    )
                }
            }
        }

        var sourceCounters: [String: KBCounters] = [:]
        for source in sources { sourceCounters[source.id] = source.counters }
        lastSourceCounters = sourceCounters

        var interfaceCounters: [UInt32: KBCounters] = [:]
        for item in interfaces { interfaceCounters[item.id] = item.counters }
        lastInterfaceCounters = interfaceCounters
        lastInterfaceRates = interfaceRates
        lastProcessSampleNanoseconds = start
        lastCounterSampleNanoseconds = counterNow

        let mode: KBMode
        if nstatStarted {
            mode = .localFullNStat
        } else {
            mode = .localDegraded
        }

        return KBCollectionSnapshot(
            processes: processes,
            interfaces: interfaces,
            sources: sources,
            mode: mode,
            privcheck: privcheck,
            isRoot: geteuid() == 0,
            error: errorMessage,
            generatedAt: Date(),
            monotonicNanoseconds: counterNow,
            socketInventory: needs.contains(.socketInventory) ? socketInventory : nil,
            hostMetrics: host
        )
    }

    /// Socket enumeration is expensive compared to the regular tick, so it runs
    /// in the background at most every 30 seconds and only when the caller is
    /// showing the socket inventory. Without root only processes of the current
    /// uid are readable. NStat PIDs missing from the process inventory are
    /// included as synthetic entries: libproc will report them as restricted
    /// when they belong to another uid.
    private func maybeStartSocketScan(processes: [KBProcessInfo],
                                      sources: [KBNStatSource],
                                      now: UInt64,
                                      enabled: Bool) {
        guard enabled else { return }
        guard socketScanTask == nil else { return }
        guard lastSocketScanNanoseconds == 0
                || now &- lastSocketScanNanoseconds
                    >= Self.socketScanIntervalNanoseconds else { return }

        var candidates = processes
        var known = Set(processes.map(\.pid))
        for source in sources where source.pid > 0 && !known.contains(source.pid) {
            known.insert(source.pid)
            candidates.append(KBProcessInfo(pid: source.pid, name: source.processName))
        }
        guard !candidates.isEmpty else { return }

        let euid = geteuid()
        let visible = euid == 0
            ? candidates
            : candidates.filter { $0.uid == 0 || $0.uid == euid }
        guard !visible.isEmpty else { return }

        lastSocketScanNanoseconds = now
        socketScanTask = Task.detached(priority: .utility) { [weak self] in
            let inventory = SocketSummaryCollector.summaries(for: visible)
            await self?.storeSocketInventory(inventory)
        }
    }

    private func storeSocketInventory(_ inventory: KBSocketInventory) {
        socketInventory = inventory
        socketScanTask = nil
    }

    public func interfaceRates() -> [UInt32: KBRates] {
        lastInterfaceRates
    }

    public func stop() {
        socketScanTask?.cancel()
        socketScanTask = nil
        nstat.stop()
        nstatStarted = false
    }
}
