import Darwin
import Dispatch
import Foundation
import KancerberoCore

private func write(_ text: String, to handle: FileHandle = .standardOutput) {
    if let data = text.data(using: .utf8) {
        handle.write(data)
    }
}

private func fail(_ message: String) -> Never {
    write("error: \(message)\n", to: .standardError)
    exit(1)
}

private func formatBytes(_ value: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .binary)
}

private func printVersion() {
    write("kancerbero probe \(KBVersion.current) (core \(KBVersion.coreVersion), schema \(KBVersion.schema))\n")
}

private func printSymbols() {
    let availability = NStatCollector.availability()
    write("NetworkStatistics: \(availability.available ? "available" : "unavailable")\n")
    if !availability.available {
        write("  reason: \(availability.message)\n")
    }
    var privcheck: Int32 = -1
    let rc = kb_sysctl_int("net.statistics_privcheck", &privcheck)
    write("net.statistics_privcheck: \(rc == 0 ? String(privcheck) : "unreadable")\n")
    write("euid: \(geteuid()) root: \(geteuid() == 0 ? "yes" : "no")\n")
    if kb_thermal_is_available() != 0 {
        write("Thermal: available\n")
    } else {
        let reason = String(cString: kb_thermal_last_error())
        write("Thermal: unavailable — \(reason)\n")
    }
}

private func printProcesses(limit: Int) {
    do {
        let items = try ProcessCollector.snapshot()
        write("processes: \(items.count) (showing \(min(limit, items.count)))\n")
        for item in items.sorted(by: { $0.pid < $1.pid }).prefix(limit) {
            let path = item.path.isEmpty ? "-" : item.path
            let pgid = item.processGroupID.map { String($0) } ?? "-"
            write(String(format: "%7d %7d pgid=%-6@ uid=%-5u %-24@ %@\n",
                         item.pid, item.ppid, pgid as NSString, item.uid,
                         item.name as NSString, path as NSString))
        }
    } catch {
        fail(error.localizedDescription)
    }
}

private func printCounters(pid: Int32) {
    do {
        let items = try ProcessCollector.snapshot()
        guard let item = items.first(where: { $0.pid == pid }) else {
            fail("process \(pid) not found")
        }
        let usage = item.usage
        func count(_ value: UInt64?) -> String {
            value.map(String.init) ?? "—"
        }
        write("pid=\(item.pid) name=\(item.name)\n")
        write("pgid=\(item.processGroupID.map(String.init) ?? "—")\n")
        write("mach_syscalls=\(count(usage?.machSystemCalls))\n")
        write("unix_syscalls=\(count(usage?.unixSystemCalls))\n")
        write("mach_messages_sent=\(count(usage?.machMessagesSent))\n")
        write("mach_messages_received=\(count(usage?.machMessagesReceived))\n")
        write("context_switches=\(count(usage?.contextSwitches))\n")
        write("faults=\(count(usage?.faults))\n")
        write("page_ins=\(count(usage?.pageIns))\n")
        write("phys_footprint=\(usage?.physFootprintBytes.map { formatBytes($0) } ?? "—")\n")
    } catch {
        fail(error.localizedDescription)
    }
}

private func printVMInfo(pid: Int32) {
    guard let vm = ProcessVMInfoReader.current(pid: pid) else {
        fail("task_vm_info unavailable for pid \(pid)")
    }
    write("pid=\(pid)\n")
    write("private=\(formatBytes(vm.privateBytes))\n")
    write("shared=\(formatBytes(vm.sharedBytes))\n")
    write("resident=\(formatBytes(vm.privateBytes + vm.sharedBytes))\n")
    write("footprint=\(formatBytes(vm.footprintBytes))\n")
}

private func formatPercent(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%.1f%%", value)
}

private func formatDuration(_ nanoseconds: UInt64) -> String {
    let total = nanoseconds / 1_000_000_000
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let seconds = total % 60
    return String(format: "%d:%02d:%02d", hours, minutes, seconds)
}

private func printCPU(interval: Double) {
    var sampler = HostMetricsSampler()
    var energyTracker = ProcessCPUTracker()
    var before = (try? ProcessCollector.snapshot()) ?? []
    energyTracker.annotate(&before, elapsed: 0, totalMemoryBytes: 0, coreCount: 1,
                           gpuTimes: ProcessGPUUsageReader.current())
    _ = sampler.sample(processes: before)
    Thread.sleep(forTimeInterval: max(0.1, interval))
    var after = (try? ProcessCollector.snapshot()) ?? []
    guard let metrics = sampler.sample(processes: after) else {
        fail("host metrics unavailable")
    }
    energyTracker.annotate(&after,
                           elapsed: max(0.1, interval),
                           totalMemoryBytes: metrics.memory.totalBytes,
                           coreCount: metrics.cpu.coreCount,
                           gpuTimes: ProcessGPUUsageReader.current())

    write("cpu cores=\(metrics.cpu.coreCount) load=\(String(format: "%.2f", metrics.cpu.load1))/\(String(format: "%.2f", metrics.cpu.load5))/\(String(format: "%.2f", metrics.cpu.load15))\n")
    for core in metrics.cpu.cores {
        let temperature = core.temperatureCelsius
            .map { String(format: "%.1f°C", $0) } ?? "n/a"
        write(String(format: "  cpu%-3d user=%5.1f%% system=%5.1f%% nice=%5.1f%% idle=%5.1f%% usage=%5.1f%% temp=%@\n",
                     core.index + 1, core.userPercent, core.systemPercent,
                     core.nicePercent, core.idlePercent, core.usagePercent,
                     temperature as NSString))
    }
    let packageTemperature = metrics.cpu.packageTemperatureCelsius
        .map { String(format: "%.1f°C", $0) } ?? "n/a"
    write("thermal package=\(packageTemperature) source=\(metrics.cpu.temperatureSource ?? "n/a")\n")
    let cpu = metrics.cpu
    write(String(format: "aggregate user=%.1f%% system=%.1f%% nice=%.1f%% idle=%.1f%% usage=%.1f%%\n",
                 cpu.userPercent, cpu.systemPercent, cpu.nicePercent,
                 cpu.idlePercent, cpu.totalUsagePercent))
    write("tasks=\(cpu.taskCount) threads=\(cpu.threadCount) restricted=\(cpu.threadsRestricted) uptime=\(formatDuration(UInt64(cpu.uptimeSeconds * 1_000_000_000)))\n")
    let memory = metrics.memory
    write("memory used=\(formatBytes(memory.usedBytes)) active=\(formatBytes(memory.activeBytes)) wired=\(formatBytes(memory.wiredBytes)) compressed=\(formatBytes(memory.compressedBytes)) cached=\(formatBytes(memory.cachedBytes)) free=\(formatBytes(memory.barFreeBytes)) total=\(formatBytes(memory.totalBytes))\n")
    write("memoryAM app=\(formatBytes(memory.appMemoryBytes)) cachedFiles=\(formatBytes(memory.cachedFileBytes)) used=\(formatBytes(memory.activityMonitorUsedBytes)) free=\(formatBytes(memory.activityMonitorFreeBytes))\n")
    write("swap used=\(formatBytes(memory.swapUsedBytes)) total=\(formatBytes(memory.swapTotalBytes)) encrypted=\(memory.swapEncrypted ? 1 : 0)\n")
    write("pressure percent=\(memory.pressurePercent.map(String.init) ?? "n/a") level=\(memory.pressureLevel.map(String.init) ?? "n/a") band=\(memory.pressureLabel)\n")
    if let gpu = metrics.gpu {
        let utilization = gpu.utilizationPercent.map { String(format: "%.1f", $0) } ?? "n/a"
        let renderer = gpu.rendererPercent.map { String(format: "%.1f", $0) } ?? "n/a"
        let tiler = gpu.tilerPercent.map { String(format: "%.1f", $0) } ?? "n/a"
        let inUse = gpu.inUseMemoryBytes.map(formatBytes) ?? "n/a"
        let allocated = gpu.allocatedMemoryBytes.map(formatBytes) ?? "n/a"
        write("gpu name=\(gpu.name ?? "unknown") util=\(utilization)% renderer=\(renderer)% tiler=\(tiler)% inuse=\(inUse) alloc=\(allocated)\n")
    } else {
        write("gpu unavailable\n")
    }
    if let top = after.max(by: {
        ($0.usage?.energyWatts ?? 0) < ($1.usage?.energyWatts ?? 0)
    }), let watts = top.usage?.energyWatts {
        write(String(format: "energy top=%@ %.2fW wakeups=%.1f/s\n",
                     top.name, watts, top.usage?.wakeupsPerSecond ?? 0))
    }
    if let power = metrics.power {
        write("power battery=\(power.hasBattery ? 1 : 0) charge=\(power.chargePercent.map(String.init) ?? "n/a") charging=\(power.isCharging ? 1 : 0) plugged=\(power.isPluggedIn ? 1 : 0) minutes=\(power.timeRemainingMinutes.map(String.init) ?? "n/a") source=\(power.source ?? "n/a")\n")
    } else {
        write("power unavailable\n")
    }
    if let sleeping = PowerAssertionsReader.current() {
        write("preventingSleep pids=\(sleeping.sorted().map(String.init).joined(separator: ","))\n")
    }
    if let io = DiskIOReader.current() {
        write("disk read=\(formatBytes(io.bytesRead)) written=\(formatBytes(io.bytesWritten)) readOps=\(io.readOperations) writeOps=\(io.writeOperations)\n")
    }
    if let top = after.max(by: {
        (($0.usage?.diskBytesReadPerSecond ?? 0) + ($0.usage?.diskBytesWrittenPerSecond ?? 0))
            < (($1.usage?.diskBytesReadPerSecond ?? 0) + ($1.usage?.diskBytesWrittenPerSecond ?? 0))
    }), (top.usage?.diskBytesReadPerSecond ?? 0) + (top.usage?.diskBytesWrittenPerSecond ?? 0) > 0 {
        write(String(format: "diskTop %@ read=%.0fB/s write=%.0fB/s writes=%@\n",
                     top.name,
                     top.usage?.diskBytesReadPerSecond ?? 0,
                     top.usage?.diskBytesWrittenPerSecond ?? 0,
                     top.usage?.logicalWrites.map(String.init) ?? "n/a"))
    }
}

private func printThermal(seconds: Int, interval: Double, coreCount: Int) {
    let count = max(1, seconds)
    let delay = max(0.1, interval)
    for second in 0..<count {
        guard let reading = ThermalStatsReader.current(
            coreCount: coreCount, minIntervalMilliseconds: 0) else {
            write("thermal unavailable — \(String(cString: kb_thermal_last_error()))\n")
            return
        }
        let package = reading.packageCelsius
            .map { String(format: "%.1f°C", $0) } ?? "n/a"
        let cores = reading.coreCelsius.keys.sorted().compactMap { index -> String? in
            guard let value = reading.coreCelsius[index] else { return nil }
            return String(format: "cpu%d=%.1f°C", index + 1, value)
        }.joined(separator: " ")
        write("t=\(second + 1) thermal package=\(package) source=\(reading.source ?? "n/a") sensors=\(reading.sensorCount) cores=\(reading.coreCelsius.count)\n")
        if !cores.isEmpty {
            write("  \(cores)\n")
        }
        if second + 1 < count {
            Thread.sleep(forTimeInterval: delay)
        }
    }
}

private func printBatteryGraph() {
    guard let graph = BatteryChargeGraphReader.current() else {
        write("battery-graph: unavailable or malformed\n")
        return
    }
    write("battery-graph: available charges=\(graph.chargeLevels.count) states=\(graph.onAC.count)\n")
    for (index, sample) in zip(graph.chargeTimes, graph.chargeLevels).enumerated() {
        write(String(format: "  charge[%d] ago=%.1fs level=%.1f%%\n",
                     index, sample.0, sample.1))
    }
    for (index, entry) in zip(graph.stateTimes, graph.onAC).enumerated() {
        write(String(format: "  state[%d] ago=%.1fs source=%@\n",
                     index, entry.0,
                     (entry.1 ? "AC" : "Battery") as NSString))
    }
    let states = zip(graph.stateTimes, graph.onAC).sorted { $0.0 > $1.0 }
    if let current = states.last {
        var start = current.0
        for entry in states.reversed() {
            guard entry.1 == current.1 else { break }
            start = entry.0
        }
        let total = Int(max(0, start))
        write("  time_on_source label=\(current.1 ? "Time on AC" : "Time on Battery") value=\(total / 3600)h \((total % 3600) / 60)m\n")
    }
}

private func printApps() {
    let inventory = AppInventoryCollector.snapshot()
    write("apps: \(inventory.bundles.count)\n")
    for bundle in inventory.bundles {
        write(String(format: "  %-28@ %-12@ %-8@ %-6@ %@\n",
                     bundle.name as NSString,
                     (bundle.bundleIdentifier ?? "—") as NSString,
                     bundle.kind.rawValue as NSString,
                     bundle.scope.title as NSString,
                     bundle.path as NSString))
    }
    guard let wanted = ProcessInfo.processInfo.environment["KB_APPS_LEFTOVERS"] else {
        return
    }
    guard let bundle = inventory.bundles.first(where: {
        $0.path == wanted || $0.bundleIdentifier == wanted
    }) else {
        write("leftovers: bundle not found\n")
        return
    }
    let leftovers = AppLeftoversCollector.leftovers(for: bundle)
    write("leftovers for \(bundle.name): \(leftovers.count)\n")
    for item in leftovers {
        write(String(format: "  %-18@ %10lld %@%@\n",
                     item.kind.title as NSString,
                     item.sizeBytes ?? 0,
                     item.requiresPrivilege ? "[admin] " : "",
                     item.path as NSString))
    }
}

private func printProcessesCPU(limit: Int, interval: Double) {
    var sampler = HostMetricsSampler()
    var tracker = ProcessCPUTracker()
    let started = DispatchTime.now().uptimeNanoseconds
    var processes = (try? ProcessCollector.snapshot()) ?? []
    let firstHost = sampler.sample(processes: processes)
    tracker.annotate(&processes, elapsed: 0,
                     totalMemoryBytes: firstHost?.memory.totalBytes ?? 0,
                     coreCount: firstHost?.cpu.coreCount ?? 1,
                     gpuTimes: ProcessGPUUsageReader.current())

    Thread.sleep(forTimeInterval: max(0.1, interval))
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
    processes = (try? ProcessCollector.snapshot()) ?? []
    let host = sampler.sample(processes: processes)
    tracker.annotate(&processes, elapsed: elapsed,
                     totalMemoryBytes: host?.memory.totalBytes ?? 0,
                     coreCount: host?.cpu.coreCount ?? 1,
                     gpuTimes: ProcessGPUUsageReader.current())

    write(String(format: "%7@ %-16@ %-2@ %5@ %5@ %5@ %8@ %7@ %10@ %10@ %-10@ %8@ %-10@ %@\n",
                 "PID" as NSString, "USER" as NSString, "S" as NSString,
                 "PRI" as NSString, "NI" as NSString, "THR" as NSString,
                 "CPU%" as NSString, "MEM%" as NSString,
                 "RSS" as NSString, "VSZ" as NSString, "TIME+" as NSString,
                 "GPU%" as NSString, "GPU TIME" as NSString,
                 "COMMAND" as NSString))
    let sorted = processes.sorted {
        ($0.usage?.cpuPercent ?? -1) > ($1.usage?.cpuPercent ?? -1)
    }
    for item in sorted.prefix(limit) {
        let usage = item.usage
        let state = item.state?.rawValue ?? "?"
        let priority = usage.map { String($0.priority) } ?? "—"
        let nice = item.nice.map { String($0) } ?? "—"
        let threads = usage.map { String($0.threads) } ?? "—"
        let cpuPercent = formatPercent(usage?.cpuPercent)
        let memoryPercent = formatPercent(usage?.memoryPercent)
        let resident = usage.map { formatBytes($0.residentBytes) } ?? "—"
        let virtual = usage.map { formatBytes($0.virtualBytes) } ?? "—"
        let time = usage.map { formatDuration($0.cpuTimeNanoseconds) } ?? "—"
        let gpuPercent = formatPercent(usage?.gpuPercent)
        let gpuTime = usage?.gpuTimeNanoseconds.map(formatDuration) ?? "—"
        let user = UserCollector.name(for: item.uid) ?? "\(item.uid)"
        let pgid = item.processGroupID.map { String($0) } ?? "—"
        let pageIns = usage?.pageIns.map { String($0) } ?? "—"
        let footprint = usage?.physFootprintBytes.map { formatBytes($0) } ?? "—"
        let command = "\(item.name) pgid=\(pgid) pins=\(pageIns) fp=\(footprint)"
        write(String(format: "%7d %-16@ %-2@ %5@ %5@ %5@ %8@ %7@ %10@ %10@ %-10@ %8@ %-10@ %@\n",
                     item.pid, user as NSString, state as NSString,
                     priority as NSString, nice as NSString, threads as NSString,
                     cpuPercent as NSString, memoryPercent as NSString,
                     resident as NSString, virtual as NSString, time as NSString,
                     gpuPercent as NSString, gpuTime as NSString,
                     command as NSString))
    }
}

private func printInterfaces() {
    do {
        let items = try InterfaceCollector.snapshot()
        write("interfaces: \(items.count)\n")
        for item in items.sorted(by: { $0.index < $1.index }) {
            let state = item.isUp ? (item.isRunning ? "up" : "up,not-running") : "down"
            write(String(format: "%-8@ idx=%-3u %-14@ %-16@ rx=%-12@ tx=%-12@ mtu=%u\n",
                         item.name as NSString, item.index, state as NSString,
                         item.kind.displayName as NSString,
                         formatBytes(item.counters.rxBytes) as NSString,
                         formatBytes(item.counters.txBytes) as NSString,
                         item.mtu))
        }
    } catch {
        fail(error.localizedDescription)
    }
}

private func printRoutes() {
    do {
        let entries = try RouteTableCollector.snapshot()
        write("routes: \(entries.count)\n")
        for entry in entries {
            write(String(format: "%-30@ %-30@ %-8@ %-8@ %-5@ use=%-8d refs=%-4d mtu=%-5d expire=%d\n",
                         entry.destination as NSString,
                         entry.gateway as NSString,
                         entry.flags as NSString,
                         entry.interfaceName as NSString,
                         entry.familyLabel as NSString,
                         entry.use, entry.refs, entry.mtu, entry.expire))
        }
    } catch {
        fail(error.localizedDescription)
    }
}

private struct Aggregate {
    var name: String = ""
    var rx: UInt64 = 0
    var tx: UInt64 = 0
    var connections: Int = 0
}

private func printSockets(pid: Int32) {
    do {
        let sockets = try SocketCollector.snapshot(pid: pid)
        write("sockets: \(sockets.count) (pid \(pid))\n")
        for item in sockets {
            write(String(format: "  fd=%-4d %-6@ %-22@ -> %-22@ %@\n",
                         item.fd,
                         item.protocolLabel as NSString,
                         item.local.display as NSString,
                         item.remote.display as NSString,
                         item.stateName as NSString))
        }
    } catch {
        fail(error.localizedDescription)
    }
}

private func printSocketSummary(_ inventory: KBSocketInventory) {
    write("sockets-summary: processes=\(inventory.summaries.count) scanned=\(inventory.scannedProcesses) restricted=\(inventory.restrictedProcesses) duration=\(String(format: "%.1f", inventory.durationMilliseconds))ms\n")
    for item in inventory.summaries where item.uniqueSockets > 0 || item.restricted {
        let b = item.buckets
        let t = item.types
        let protos = (item.otherProtocols ?? [])
            .map { KBIPProtocol.name(for: Int32($0)) }
            .sorted()
        let sigText: String
        if let signatures = item.signatures {
            sigText = signatures.isEmpty ? "[]" : signatures.map { signature in
                let family = KBSocketFamily.name(for: UInt32(max(signature.family, 0)))
                let type = KBSocketType.name(for: signature.type)
                let proto = signature.protocolNumber == 0
                    ? "IPPROTO_0"
                    : KBIPProtocol.name(for: signature.protocolNumber)
                return "\(family):\(type):\(proto)"
            }.joined(separator: ",")
        } else {
            sigText = "nil"
        }
        write(String(format: "  pid=%-7d sockets=%-4d tcp4=%d tcp6=%d udp4=%d udp6=%d unix=%d raw4=%d raw6=%d other=%d types=[stream=%d dgram=%d raw=%d seq=%d other=%d] inet-protos=[%@] restricted=%d truncated=%d signatures=[%@] sig-truncated=%d\n",
                     item.key.pid, item.uniqueSockets,
                     b.tcp4, b.tcp6, b.udp4, b.udp6, b.unix, b.raw4, b.raw6, b.other,
                     t.stream, t.dgram, t.raw, t.seqpacket, t.otherType,
                     (protos.isEmpty ? "-" : protos.joined(separator: ",")) as NSString,
                     item.restricted ? 1 : 0, item.truncated ? 1 : 0,
                     sigText as NSString,
                     (item.signaturesTruncated ?? false) ? 1 : 0))
    }
}

private func printFiles(pid: Int32) {
    do {
        let files = try OpenFileCollector.snapshot(pid: pid)
        write("open files: \(files.count) (pid \(pid))\n")
        for item in files.prefix(60) {
            write(String(format: "  fd=%-4d %-14@ %10llu  %@\n",
                         item.fd, item.typeName as NSString,
                         item.size, item.path as NSString))
        }
    } catch {
        fail(error.localizedDescription)
    }
}

private func printSources() {
    let collector = NStatCollector()
    do {
        try collector.start()
    } catch {
        fail(error.localizedDescription)
    }
    defer { collector.stop() }
    Thread.sleep(forTimeInterval: 1.5)
    _ = collector.poll(timeoutMilliseconds: 800)
    let sources = collector.snapshot()
    write("sources: \(sources.count)\n")
    for source in sources.sorted(by: { ($0.pid, $0.local.display) < ($1.pid, $1.local.display) }) {
        write(String(format: "id=%-5llu pid=%-7d %-12@ %-5@ %-22@ -> %-22@ %-11@ uuid=%@ if=%@\n",
                     source.sourceID,
                     source.pid,
                     (source.processName.isEmpty ? "?" : source.processName) as NSString,
                     source.provider as NSString,
                     source.local.display as NSString,
                     source.remote.display as NSString,
                     source.tcpState as NSString,
                     (source.uuid.isEmpty ? "-" : source.uuid) as NSString,
                     source.interfaceName as NSString))
    }
}

private func printDaemons(domain: KBDaemonDomain) {
    let snapshot = DaemonsCollector(domain: domain).snapshot()
    write("daemons domain=\(domain.rawValue) source=\(snapshot.source) count=\(snapshot.services.count) error=\(snapshot.error ?? "-")\n")
    for service in snapshot.services.prefix(25) {
        write(String(format: "  %-52@ pid=%-7@ state=%-9@ program=%-46@ plist=%@\n",
                     service.label as NSString,
                     (service.pid.map { String($0) } ?? "—") as NSString,
                     service.state.rawValue as NSString,
                     (service.program.isEmpty ? "—" : service.program) as NSString,
                     (service.plistPath.isEmpty ? "—" : (service.plistPath as NSString).lastPathComponent) as NSString))
    }
}

private func printFilesystems() {
    let snapshot = FilesystemCollector.snapshot()
    if let error = snapshot.error { fail(error) }
    write("Filesystem\tType\tSize(bytes)\tUsed(bytes)\tAvailable(bytes)\tCapacity\tiused\tifree\t%iused\tMounted on\tStatus\n")
    for row in snapshot.filesystems {
        let inodePercent = row.inodePercent < 0 ? "—" : "\(Int(row.inodePercent))%"
        let status = row.warning ?? (row.isCached ? "cached" : "live")
        write("\(row.filesystem)\t\(row.type)\t\(row.sizeBytes)\t\(row.usedBytes)\t\(row.availableBytes)\t\(Int(row.capacityPercent))%\t\(row.usedInodes)\t\(row.freeInodes)\t\(inodePercent)\t\(row.mountPoint)\t\(status)\n")
    }
}

private func printDiskVolumes() {
    let snapshot = DiskInventoryCollector().snapshot()
    write("disk inventory source=\(snapshot.source) roots=\(snapshot.items.count) error=\(snapshot.error ?? "-")\n")

    func visit(_ item: KBDiskItem, depth: Int) {
        let indent = String(repeating: "  ", count: depth)
        let used = item.usedBytes.map(formatBytes) ?? "-"
        let free = item.freeBytes.map(formatBytes) ?? "-"
        let available = item.availableBytes.map(formatBytes) ?? "-"
        write("\(indent)\(item.deviceIdentifier) \(item.kind.rawValue) \"\(item.name)\" fs=\(item.fileSystem ?? "-") size=\(formatBytes(item.sizeBytes)) used=\(used) free=\(free) available=\(available) mount=\(item.mountPoint ?? "-") roles=\(item.roles.joined(separator: ","))\n")
        for child in item.children {
            visit(child, depth: depth + 1)
        }
    }

    for item in snapshot.items {
        visit(item, depth: 0)
    }
}

private func printDiskUsage(_ identifier: String?) {
    let snapshot = DiskInventoryCollector().snapshot()
    let targets: [KBDiskItem]
    if let identifier {
        guard let item = snapshot.allItems.first(where: {
            $0.deviceIdentifier == identifier
        }) else {
            fail("disk not found: \(identifier)")
        }
        targets = [item]
    } else {
        targets = snapshot.allItems
    }

    for item in targets {
        let usage = item.spaceUsage
        let fraction = item.volumeUsedFraction
        write("usage \(item.deviceIdentifier) kind=\(item.kind.rawValue) "
              + "size=\(formatBytes(item.sizeBytes)) "
              + "rawUsed=\(item.usedBytes.map(formatBytes) ?? "-") "
              + "rawFree=\(item.freeBytes.map(formatBytes) ?? "-") "
              + "used=\(usage.usedBytes.map(formatBytes) ?? "-") "
              + "free=\(usage.freeBytes.map(formatBytes) ?? "-") "
              + "fraction=\(fraction.map { String(format: "%.4f", $0) } ?? "-") "
              + "partial=\(usage.isPartial ? "yes" : "no")\n")
    }
}

private func printDiskInfo(_ identifier: String) {
    let snapshot = DiskInventoryCollector().snapshot()
    guard let item = snapshot.allItems.first(where: { $0.deviceIdentifier == identifier }) else {
        fail("disk not found: \(identifier)")
    }

    write("identifier: \(item.deviceIdentifier)\n")
    write("kind: \(item.kind.rawValue)\n")
    write("name: \(item.name)\n")
    write("filesystem: \(item.fileSystem ?? "-")\n")
    write("content: \(item.content ?? "-")\n")
    write("mount: \(item.mountPoint ?? "-")\n")
    write("size: \(formatBytes(item.sizeBytes))\n")
    write("used: \(item.usedBytes.map(formatBytes) ?? "-")\n")
    write("free: \(item.freeBytes.map(formatBytes) ?? "-")\n")
    write("available: \(item.availableBytes.map(formatBytes) ?? "-")\n")
    write("volume-uuid: \(item.volumeUUID ?? "-")\n")
    write("media-uuid: \(item.mediaUUID ?? "-")\n")
    write("group-uuid: \(item.volumeGroupUUID ?? "-")\n")
    write("roles: \(item.roles.joined(separator: ","))\n")
    write("internal: \(item.isInternal.map { $0 ? "yes" : "no" } ?? "-")\n")
    write("removable: \(item.isRemovable.map { $0 ? "yes" : "no" } ?? "-")\n")
    write("writable: \(item.isWritable.map { $0 ? "yes" : "no" } ?? "-")\n")
    write("encrypted: \(item.isEncrypted.map { $0 ? "yes" : "no" } ?? "-")\n")
    write("locked: \(item.isLocked.map { $0 ? "yes" : "no" } ?? "-")\n")
    write("model: \(item.deviceModel ?? "-")\n")
    write("protocol: \(item.deviceProtocol ?? "-")\n")
    write("bus: \(item.busName ?? "-")\n")
    write("parent: \(item.parentID ?? "-")\n")
}

private func printDiskAPFS(_ identifier: String?) {
    let snapshot = DiskInventoryCollector().snapshot()
    let targets: [KBDiskItem]
    if let identifier {
        guard let item = snapshot.allItems.first(where: {
            $0.deviceIdentifier == identifier
        }) else {
            fail("disk not found: \(identifier)")
        }
        targets = [item]
    } else {
        targets = snapshot.allItems.filter {
            $0.kind == .apfsContainer || $0.kind == .physicalDisk
        }
    }

    for item in targets {
        guard let context = snapshot.apfsSpaceContext(for: item) else {
            write("\(item.deviceIdentifier): not APFS\n")
            continue
        }
        write("apfs \(item.deviceIdentifier) subject=\(context.subject.rawValue) "
              + "availability=\(context.availability.rawValue) "
              + "total=\(formatBytes(context.totalBytes)) "
              + "used=\(context.usedBytes.map(formatBytes) ?? "-") "
              + "free=\(context.freeBytes.map(formatBytes) ?? "-") "
              + "caption=\(context.caption ?? "-")\n")
        for segment in context.segments {
            write("  segment \"\(segment.label)\" role=\(segment.role.rawValue) "
                  + "bytes=\(formatBytes(segment.bytes)) "
                  + "fraction=\(String(format: "%.4f", segment.fraction))\n")
        }
        for row in context.legend {
            write("  legend \"\(row.label)\" role=\(row.role.rawValue) "
                  + "bytes=\(row.bytes.map(formatBytes) ?? "-") "
                  + "capacity=\(row.capacityBytes.map(formatBytes) ?? "-") "
                  + "percent=\(row.percent.map { String(format: "%.2f", $0) } ?? "-") "
                  + "detail=\(row.detail ?? "-")\n")
        }
        if let note = context.note {
            write("  note: \(note)\n")
        }
    }
}

private func printDiskScan(path: String, top: Int, includeHidden: Bool,
                           maxNodes: Int, maxDepth: Int,
                           includeCloud: Bool, includeNAS: Bool, includeUSB: Bool,
                           cloudTimeout: Double, cloudBudget: Double) {
    var options = KBDiskScanOptions()
    options.largestFilesLimit = max(top, 10)
    options.includeHiddenInLargestFiles = includeHidden
    options.maxNodes = maxNodes
    options.maxDepth = maxDepth
    options.includeCloudStorage = includeCloud
    options.includeNetworkMounts = includeNAS
    options.includeExternalMounts = includeUSB
    options.cloudDirectoryTimeout = max(0, cloudTimeout)
    options.cloudTimeBudget = max(0, cloudBudget)

    let snapshot = DiskScanner.scan(rootPath: path, options: options) { _ in }
    write("scan root=\(snapshot.root.path) bytes=\(formatBytes(snapshot.root.allocatedBytes)) logical=\(formatBytes(snapshot.root.logicalBytes)) files=\(snapshot.root.fileCount) folders=\(snapshot.root.folderCount) denied=\(snapshot.deniedPaths.count) duration=\(String(format: "%.2f", snapshot.duration))s cancelled=\(snapshot.cancelled) error=\(snapshot.error ?? "-")\n")
    let truncation = snapshot.truncation
    write("truncated=\(truncation.treeTruncated) reasons=[\(truncation.reasons.map(\.rawValue).sorted().joined(separator: ","))] omittedSubtrees=\(truncation.omittedSubtreeCount) truncatedNodes=\(truncation.truncatedNodeCount)\n")
    let cloud = snapshot.cloud
    write("cloud skippedRoots=\(cloud.skippedRootCount) datalessFiles=\(cloud.datalessFileCount) datalessDirs=\(cloud.datalessDirectoryCount) unexpandedDirs=\(cloud.skippedDirectoryCount) timedOutDirs=\(cloud.timedOutDirectoryCount) frozen=\(cloud.frozen) budgetExhausted=\(cloud.budgetExhausted) listingTime=\(String(format: "%.3f", cloud.listingTime))s\n")
    let mounts = snapshot.mounts
    write("mounts network=\(mounts.skippedNetworkCount) external=\(mounts.skippedExternalCount) types=[\(mounts.networkFileSystemTypes.sorted().joined(separator: ","))] root=\(mounts.rootCategory?.rawValue ?? "-")\n")

    write("folders:\n")
    for child in snapshot.root.children.prefix(max(top, 1)) {
        let percent = snapshot.root.allocatedBytes > 0
            ? Double(child.allocatedBytes) / Double(snapshot.root.allocatedBytes) * 100
            : 0
        write(String(format: "  %6.1f%% %12@ files=%-8d folders=%-8d %@\n",
                     percent,
                     formatBytes(child.allocatedBytes) as NSString,
                     child.fileCount,
                     child.folderCount,
                     child.path as NSString))
    }

    write("largest files:\n")
    for file in snapshot.largestFiles.prefix(max(top, 1)) {
        write(String(format: "  %12@ logical=%-12@ %@\n",
                     formatBytes(file.allocatedBytes) as NSString,
                     formatBytes(file.logicalBytes) as NSString,
                     file.path as NSString))
    }

    if !snapshot.deniedPaths.isEmpty {
        write("denied:\n")
        for denied in snapshot.deniedPaths.prefix(20) {
            write("  \(denied)\n")
        }
    }
}


private func printNStat(seconds: Int) {
    let collector = NStatCollector()
    do {
        try collector.start()
    } catch {
        fail(error.localizedDescription)
    }
    defer { collector.stop() }

    write("nstat: sampling \(seconds)s (1s interval)\n")
    for second in 0..<seconds {
        Thread.sleep(forTimeInterval: 1.0)
        let pollStart = Date()
        let ok = collector.poll(timeoutMilliseconds: 400)
        let elapsed = Date().timeIntervalSince(pollStart)
        let sources = collector.snapshot()

        var byPID: [Int32: Aggregate] = [:]
        for source in sources {
            let pid = source.epid != 0 ? source.epid : source.pid
            var aggregate = byPID[pid] ?? Aggregate(name: source.processName, rx: 0, tx: 0, connections: 0)
            if aggregate.name.isEmpty && !source.processName.isEmpty {
                aggregate.name = source.processName
            }
            aggregate.rx &+= source.counters.rxBytes
            aggregate.tx &+= source.counters.txBytes
            aggregate.connections += 1
            byPID[pid] = aggregate
        }

        write(String(format: "t=%ds poll=%@ %.0fms sources=%d processes=%d\n",
                     second + 1, ok ? "ok" : "partial", elapsed * 1000, sources.count, byPID.count))
        let top = byPID.sorted { ($0.value.rx + $0.value.tx) > ($1.value.rx + $1.value.tx) }.prefix(8)
        for (pid, aggregate) in top {
            write(String(format: "  %-24@ pid=%-7d conns=%-3d rx=%-12@ tx=%-12@\n",
                         (aggregate.name.isEmpty ? "?" : aggregate.name) as NSString,
                         pid, aggregate.connections,
                         formatBytes(aggregate.rx) as NSString,
                         formatBytes(aggregate.tx) as NSString))
        }
    }
}

/// Times each step of a collection tick. Used to compare the cost of the
/// shared collector before and after a change and to see what a section-gated
/// `needs` set saves.
private func printBench(iterations: Int, interval: Double) async {
    let count = max(1, iterations)
    write("bench iterations=\(count) interval=\(String(format: "%.2f", interval))s\n")

    func measure(_ label: String, iterations: Int, _ body: () -> Int) {
        let started = DispatchTime.now().uptimeNanoseconds
        var last = 0
        for _ in 0..<max(1, iterations) {
            last = body()
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - started
        let average = Double(elapsed) / 1_000_000.0 / Double(max(1, iterations))
        write(String(format: "  %-22@ %8.2f ms  (%ld)\n",
                     label as NSString, average, last))
    }

    var processes: [KBProcessInfo] = []
    measure("process snapshot", iterations: count) {
        processes = (try? ProcessCollector.snapshot()) ?? []
        return processes.count
    }
    measure("metadata snapshot", iterations: count) {
        ProcessCollector.metadataSnapshot().count
    }
    measure("gpu process list", iterations: count) {
        ProcessGPUUsageReader.current()?.count ?? -1
    }
    measure("gpu stats", iterations: count) {
        GPUStatsReader.current() == nil ? 0 : 1
    }
    measure("power assertions", iterations: count) {
        PowerAssertionsReader.current()?.count ?? -1
    }
    measure("interfaces", iterations: count) {
        (try? InterfaceCollector.snapshot())?.count ?? -1
    }
    measure("disk io", iterations: count) {
        DiskIOReader.current() == nil ? 0 : 1
    }
    var sampler = HostMetricsSampler()
    measure("host metrics", iterations: count) {
        sampler.sample(processes: processes) == nil ? 0 : 1
    }
    // Uncached: the sampler itself caches the IOHID read for a few seconds.
    measure("thermal (uncached)", iterations: count) {
        ThermalStatsReader.current(coreCount: 10,
                                   minIntervalMilliseconds: 0) == nil ? 0 : 1
    }
    measure("power stats", iterations: count) {
        PowerStatsReader.current() == nil ? 0 : 1
    }
    let euid = geteuid()
    let visible = euid == 0
        ? processes
        : processes.filter { $0.uid == 0 || $0.uid == euid }
    measure("socket summary", iterations: max(1, count / 5)) {
        SocketSummaryCollector.summaries(for: visible).summaries.count
    }

    let sets: [(String, KBCollectionNeeds)] = [
        ("tick .all", .all),
        ("tick []", []),
    ]
    for (label, needs) in sets {
        let actor = CollectionActor()
        _ = await actor.refresh(cadence: interval, needs: needs)
        var total: UInt64 = 0
        var processCount = 0
        for _ in 0..<count {
            try? await Task.sleep(for: .seconds(max(0.1, interval)))
            let began = DispatchTime.now().uptimeNanoseconds
            let snapshot = await actor.refresh(cadence: interval, needs: needs)
            total &+= DispatchTime.now().uptimeNanoseconds - began
            processCount = snapshot.processes.count
        }
        let average = Double(total) / 1_000_000.0 / Double(count)
        write(String(format: "  %-22@ %8.2f ms  (%ld procs)\n",
                     label as NSString, average, processCount))
        await actor.stop()
    }
}


let arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.first ?? "all"
let remainder = Array(arguments.dropFirst())

func integerOption(_ name: String, default defaultValue: Int) -> Int {
    guard let index = remainder.firstIndex(of: name), index + 1 < remainder.count,
          let value = Int(remainder[index + 1]) else {
        return defaultValue
    }
    return value
}

func doubleOption(_ name: String, default defaultValue: Double) -> Double {
    guard let index = remainder.firstIndex(of: name), index + 1 < remainder.count,
          let value = Double(remainder[index + 1]) else {
        return defaultValue
    }
    return value
}

switch command {
case "version":
    printVersion()
case "symbols":
    printSymbols()
case "procs":
    if remainder.contains("--cpu") {
        printProcessesCPU(limit: integerOption("--limit", default: 20),
                          interval: doubleOption("--interval", default: 1))
    } else {
        printProcesses(limit: integerOption("--limit", default: 20))
    }
case "counters":
    guard let pid = Int32(remainder.first ?? "") else {
        fail("usage: KancerberoProbe counters <pid>")
    }
    printCounters(pid: pid)
case "vminfo":
    guard let pid = Int32(remainder.first ?? "") else {
        fail("usage: KancerberoProbe vminfo <pid>")
    }
    printVMInfo(pid: pid)
case "cpu":
    printCPU(interval: doubleOption("--interval", default: 1))
case "thermal":
    printThermal(seconds: integerOption("--seconds", default: 3),
                 interval: doubleOption("--interval", default: 1),
                 coreCount: integerOption("--core-count", default: 0))
case "battery-graph":
    printBatteryGraph()
case "apps":
    printApps()
case "fda":
    write(KBFullDiskAccessProbe.current().rawValue + "\n")
case "ifaces":
    printInterfaces()
case "routes":
    printRoutes()
case "sockets":
    guard let pid = Int32(remainder.first ?? "") else {
        fail("usage: KancerberoProbe sockets <pid>")
    }
    printSockets(pid: pid)
case "sockets-summary":
    let allProcesses: [KBProcessInfo]
    do {
        allProcesses = try ProcessCollector.snapshot()
    } catch {
        fail(error.localizedDescription)
    }
    let processes: [KBProcessInfo]
    if remainder.isEmpty {
        processes = allProcesses
    } else {
        let wanted = Set(remainder.compactMap { Int32($0) })
        let byPID = Dictionary(uniqueKeysWithValues: allProcesses.map { ($0.pid, $0) })
        processes = wanted.map { byPID[$0] ?? KBProcessInfo(pid: $0) }
    }
    printSocketSummary(SocketSummaryCollector.summaries(for: processes))
case "files":
    guard let pid = Int32(remainder.first ?? "") else {
        fail("usage: KancerberoProbe files <pid>")
    }
    printFiles(pid: pid)
case "daemons":
    let raw = remainder.first ?? "system"
    printDaemons(domain: KBDaemonDomain(rawValue: raw) ?? .system)
case "disk":
    let subcommand = remainder.first ?? "volumes"
    switch subcommand {
    case "volumes":
        printDiskVolumes()
    case "filesystems":
        printFilesystems()
    case "info":
        guard remainder.count >= 2 else {
            fail("usage: disk info <deviceIdentifier>")
        }
        printDiskInfo(remainder[1])
    case "apfs":
        printDiskAPFS(remainder.count > 1 ? remainder[1] : nil)
    case "usage":
        printDiskUsage(remainder.count > 1 ? remainder[1] : nil)
    case "scan":
        guard remainder.count >= 2 else {
            fail("usage: disk scan <path> [--top N] [--hidden] [--max-nodes N] [--max-depth N] [--include-cloud] [--include-nas] [--include-usb] [--cloud-timeout S] [--cloud-budget S]")
        }
        printDiskScan(path: remainder[1],
                      top: integerOption("--top", default: 20),
                      includeHidden: remainder.contains("--hidden"),
                      maxNodes: integerOption("--max-nodes",
                                              default: KBDiskScanOptions().maxNodes),
                      maxDepth: integerOption("--max-depth",
                                              default: KBDiskScanOptions().maxDepth),
                      includeCloud: remainder.contains("--include-cloud"),
                      includeNAS: remainder.contains("--include-nas"),
                      includeUSB: remainder.contains("--include-usb"),
                      cloudTimeout: doubleOption(
                          "--cloud-timeout",
                          default: KBDiskScanOptions().cloudDirectoryTimeout),
                      cloudBudget: doubleOption(
                          "--cloud-budget",
                          default: KBDiskScanOptions().cloudTimeBudget))
    default:
        fail("usage: disk <volumes|filesystems|info <device>|apfs [device]|usage [device]|scan <path>>")
    }
case "daemon-action":
    guard remainder.count >= 3,
          let domain = KBDaemonDomain(rawValue: remainder[0]),
          let action = KBDaemonAction(rawValue: remainder[1]) else {
        fail("usage: daemon-action <system|gui|user> <start|stop|restart|enable|disable|load|unload> <label> [plist]")
    }
    let plist = remainder.count > 3 ? remainder[3] : nil
    let result = LaunchctlRunner.action(KBDaemonActionRequest(
        label: remainder[2], domain: domain, action: action, plistPath: plist))
    write("status=\(result.status) ok=\(result.ok) timedOut=\(result.timedOut)\n")
    write("stdout: \(result.stdout)\n")
    write("stderr: \(result.stderr)\n")
case "sources":
    printSources()
case "nstat":
    printNStat(seconds: integerOption("--seconds", default: 5))
case "bench":
    await printBench(iterations: integerOption("--iterations", default: 10),
                     interval: doubleOption("--interval", default: 1.0))
case "all":
    printVersion()
    printSymbols()
    printProcesses(limit: integerOption("--limit", default: 10))
    printInterfaces()
    printNStat(seconds: integerOption("--seconds", default: 3))
default:
    fail("unknown command '\(command)'. Use: version|symbols|procs [--cpu]|cpu|thermal|battery-graph|apps|fda|ifaces|routes|sockets <pid>|sockets-summary [pid...]|files <pid>|daemons|disk|nstat|bench|all")
}
