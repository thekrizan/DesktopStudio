import Foundation
import IOKit.ps
import Darwin
import Combine
import Dispatch

enum DesktopPerformanceProfile: String, CaseIterable, Sendable, Identifiable {
    case automatic, efficient, maximum
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .efficient: "Efficient"
        case .maximum: "Maximum"
        }
    }
}

enum DesktopMemoryPressureLevel: Equatable, Sendable {
    case normal, warning, critical
}

struct DesktopSystemSnapshot: Equatable, Sendable {
    var sampledAt: Date
    var systemCPUPercent: Double?
    var activeMemoryBytes: UInt64?
    var physicalMemoryBytes: UInt64
    var receiveBytesPerSecond: Double?
    var sendBytesPerSecond: Double?
    var volumeFreeBytes: UInt64?
    var volumeTotalBytes: UInt64?
    var batteryPercent: Double?
    var isCharging: Bool?
    var isLowPowerMode: Bool
    var thermalState: ProcessInfo.ThermalState
    var memoryPressure: DesktopMemoryPressureLevel
    var samplingInterval: TimeInterval
}

struct DesktopSystemHistoryPoint: Equatable, Sendable {
    var sampledAt: Date
    var cpuPercent: Double?
    var memoryPercent: Double?
    var receiveBytesPerSecond: Double?
    var sendBytesPerSecond: Double?
}

/// One shared sampler is started only while one of the system widgets is visible.
@MainActor
final class DesktopSystemMetricsSampler: ObservableObject {
    @Published private(set) var snapshot = DesktopSystemSnapshot(
        sampledAt: .now,
        systemCPUPercent: nil,
        activeMemoryBytes: nil,
        physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
        receiveBytesPerSecond: nil,
        sendBytesPerSecond: nil,
        volumeFreeBytes: nil,
        volumeTotalBytes: nil,
        batteryPercent: nil,
        isCharging: nil,
        isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
        thermalState: ProcessInfo.processInfo.thermalState,
        memoryPressure: .normal,
        samplingInterval: 5
    )
    @Published private(set) var history: [DesktopSystemHistoryPoint] = []

    private var clients = Set<UUID>()
    private var task: Task<Void, Never>?
    private var taskID: UUID?
    private var previousCPU: [UInt64]?
    private var previousNetwork: (received: UInt64, sent: UInt64, date: Date)?
    private var lastSlowSample = Date.distantPast
    private(set) var performanceProfile: DesktopPerformanceProfile = .automatic
    private var memoryPressure: DesktopMemoryPressureLevel = .normal
    private var memoryPressureSource: (any DispatchSourceMemoryPressure)?

    var isMonitoringMemoryPressure: Bool { memoryPressureSource != nil }

    private func startMemoryPressureMonitoringIfNeeded() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        memoryPressureSource = source
        source.setEventHandler { [weak self, weak source] in
            guard let event = source?.data else { return }
            Task { @MainActor [weak self] in self?.memoryPressureChanged(event) }
        }
        source.resume()
    }

    static func effectiveSampleInterval(profile: DesktopPerformanceProfile,
                                         lowPowerMode: Bool,
                                         thermalState: ProcessInfo.ThermalState,
                                         memoryPressure: DesktopMemoryPressureLevel) -> TimeInterval {
        var interval: TimeInterval = switch profile {
        case .automatic: 5
        case .efficient: 15
        case .maximum: 2
        }
        if lowPowerMode { interval = max(interval, 15) }
        switch thermalState {
        case .nominal: break
        case .fair: interval = max(interval, 10)
        case .serious: interval = max(interval, 30)
        case .critical: interval = max(interval, 30)
        @unknown default: interval = max(interval, 15)
        }
        switch memoryPressure {
        case .normal: break
        case .warning: interval = max(interval, 20)
        case .critical: interval = max(interval, 60)
        }
        return interval
    }

    func setPerformanceProfile(_ profile: DesktopPerformanceProfile) {
        guard performanceProfile != profile else { return }
        performanceProfile = profile
        publishPolicyState()
        restartSampler()
    }

    func acquire(_ id: UUID) {
        clients.insert(id)
        startMemoryPressureMonitoringIfNeeded()
        startSamplerIfNeeded()
    }

    private func startSamplerIfNeeded() {
        guard task == nil, !clients.isEmpty else { return }
        let id = UUID()
        taskID = id
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let interval = Self.effectiveSampleInterval(profile: self.performanceProfile,
                                                            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                            thermalState: ProcessInfo.processInfo.thermalState,
                                                            memoryPressure: self.memoryPressure)
                do { try await Task.sleep(for: .seconds(interval)) } catch { break }
                guard !Task.isCancelled else { break }
                self.sample()
                if self.clients.isEmpty { break }
            }
            guard let self, self.taskID == id else { return }
            self.taskID = nil
            self.task = nil
        }
    }

    private func restartSampler() {
        task?.cancel()
        task = nil
        taskID = nil
        startSamplerIfNeeded()
    }

    private func memoryPressureChanged(_ event: DispatchSource.MemoryPressureEvent) {
        let updated: DesktopMemoryPressureLevel
        if event.contains(.critical) { updated = .critical }
        else if event.contains(.warning) { updated = .warning }
        else { updated = .normal }
        guard updated != memoryPressure else { return }
        memoryPressure = updated
        publishPolicyState()
        restartSampler()
    }

    private func publishPolicyState() {
        var updated = snapshot
        updated.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        updated.thermalState = ProcessInfo.processInfo.thermalState
        updated.memoryPressure = memoryPressure
        updated.samplingInterval = Self.effectiveSampleInterval(profile: performanceProfile,
                                                                lowPowerMode: updated.isLowPowerMode,
                                                                thermalState: updated.thermalState,
                                                                memoryPressure: memoryPressure)
        snapshot = updated
    }

    func release(_ id: UUID) {
        clients.remove(id)
        if clients.isEmpty {
            task?.cancel()
            task = nil
            taskID = nil
            memoryPressureSource?.cancel()
            memoryPressureSource = nil
            memoryPressure = .normal
        }
    }

    func stop() {
        clients.removeAll()
        task?.cancel()
        task = nil
        taskID = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
    }

    private func sample() {
        let date = Date.now
        let cpu = Self.readProcessorTicks()
        let cpuPercent = cpu.flatMap { current -> Double? in
            defer { previousCPU = current }
            guard let previousCPU else { return nil }
            return Self.utilization(previous: previousCPU, current: current)
        }
        let memory = Self.readActiveMemory()

        var receiveRate: Double?
        var sendRate: Double?
        let counters = Self.readNetworkCounters()
        if let counters, let previousNetwork {
            let seconds = date.timeIntervalSince(previousNetwork.date)
            if seconds > 0 {
                receiveRate = Self.byteRate(previous: previousNetwork.received, current: counters.received, seconds: seconds)
                sendRate = Self.byteRate(previous: previousNetwork.sent, current: counters.sent, seconds: seconds)
            }
        }
        if let counters {
            previousNetwork = (counters.received, counters.sent, date)
        }

        var free: UInt64?
        var total: UInt64?
        var battery: Double?
        var charging: Bool?
        if date.timeIntervalSince(lastSlowSample) >= 60 {
            lastSlowSample = date
            (free, total) = Self.readVolumeCapacity()
            (battery, charging) = Self.readBattery()
        } else {
            free = snapshot.volumeFreeBytes
            total = snapshot.volumeTotalBytes
            battery = snapshot.batteryPercent
            charging = snapshot.isCharging
        }

        snapshot = DesktopSystemSnapshot(sampledAt: date,
                                         systemCPUPercent: cpuPercent,
                                         activeMemoryBytes: memory,
                                         physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
                                         receiveBytesPerSecond: receiveRate,
                                         sendBytesPerSecond: sendRate,
                                         volumeFreeBytes: free,
                                         volumeTotalBytes: total,
                                         batteryPercent: battery,
                                         isCharging: charging,
                                         isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                         thermalState: ProcessInfo.processInfo.thermalState,
                                         memoryPressure: memoryPressure,
                                         samplingInterval: Self.effectiveSampleInterval(profile: performanceProfile,
                                                                                       lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                                                       thermalState: ProcessInfo.processInfo.thermalState,
                                                                                       memoryPressure: memoryPressure))
        let point = DesktopSystemHistoryPoint(sampledAt: date,
                                              cpuPercent: cpuPercent,
                                              memoryPercent: memory.map { Double($0) / Double(max(1, ProcessInfo.processInfo.physicalMemory)) * 100 },
                                              receiveBytesPerSecond: receiveRate,
                                              sendBytesPerSecond: sendRate)
        history.append(point)
        if history.count > 60 { history.removeFirst(history.count - 60) }
    }

    static func utilization(previous: [UInt64], current: [UInt64]) -> Double? {
        guard previous.count == current.count, current.count >= 4 else { return nil }
        var total: UInt64 = 0
        var idle: UInt64 = 0
        for cpu in stride(from: 0, to: current.count, by: 4) {
            let old = previous[cpu..<(cpu + 4)]
            let new = current[cpu..<(cpu + 4)]
            guard zip(old, new).allSatisfy({ $1 >= $0 }) else { return nil }
            let deltas = zip(old, new).map { $1 - $0 }
            total += deltas.reduce(0, +)
            idle += deltas[Int(CPU_STATE_IDLE)]
        }
        guard total > 0 else { return nil }
        return min(max(Double(total - idle) / Double(total) * 100, 0), 100)
    }

    static func byteRate(previous: UInt64, current: UInt64, seconds: TimeInterval) -> Double? {
        guard current >= previous, seconds > 0 else { return nil }
        return Double(current - previous) / seconds
    }

    private static func readProcessorTicks() -> [UInt64]? {
        var processorCount: natural_t = 0
        var infoCount: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &processorCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            let bytes = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), bytes)
        }
        return UnsafeBufferPointer(start: info, count: Int(infoCount)).map { UInt64(max(0, $0)) }
    }

    private static func readActiveMemory() -> UInt64? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        let residentPages = UInt64(statistics.active_count + statistics.wire_count + statistics.compressor_page_count)
        return residentPages * UInt64(pageSize)
    }

    private static func readNetworkCounters() -> (received: UInt64, sent: UInt64)? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var item: UnsafeMutablePointer<ifaddrs>? = first
        while let current = item {
            let interface = current.pointee
            if let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
               let rawData = interface.ifa_data {
                let data = rawData.assumingMemoryBound(to: if_data.self).pointee
                if data.ifi_type == UInt8(IFT_ETHER) {
                    received += UInt64(data.ifi_ibytes)
                    sent += UInt64(data.ifi_obytes)
                }
            }
            item = interface.ifa_next
        }
        return (received, sent)
    }

    private static func readVolumeCapacity() -> (UInt64?, UInt64?) {
        let support = StudioStorageRoots.applicationSupport
        guard let values = try? support.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) else {
            return (nil, nil)
        }
        let free = values.volumeAvailableCapacityForImportantUsage.map { UInt64(max(0, $0)) }
        let total = values.volumeTotalCapacity.map { UInt64(max(0, $0)) }
        return (free, total)
    }

    private static func readBattery() -> (Double?, Bool?) {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let unmanaged = IOPSGetPowerSourceDescription(info, source),
                  let description = unmanaged.takeUnretainedValue() as? [String: Any] else { continue }
            let current = description[kIOPSCurrentCapacityKey] as? Double ?? (description[kIOPSCurrentCapacityKey] as? Int).map(Double.init)
            let maximum = description[kIOPSMaxCapacityKey] as? Double ?? (description[kIOPSMaxCapacityKey] as? Int).map(Double.init)
            let percent = current.flatMap { current in maximum.flatMap { $0 > 0 ? min(max(current / $0 * 100, 0), 100) : nil } }
            return (percent, description[kIOPSIsChargingKey] as? Bool)
        }
        return (nil, nil)
    }
}
