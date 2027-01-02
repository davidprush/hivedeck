import Foundation
import Metal
import IOKit
import IOKit.ps
import Darwin
import HiveDeckCore

public struct GPUUserlandReading: Equatable, Sendable {
    public let deviceName: String
    public let hasUnifiedMemory: Bool
    public let recommendedMaxWorkingSetGB: Double
    public let deviceUtilizationPercent: Double
    public let rendererUtilizationPercent: Double
    public let tilerUtilizationPercent: Double
    public let allocatedSystemMemoryMB: Double
    public let inUseSystemMemoryMB: Double

    public init(
        deviceName: String,
        hasUnifiedMemory: Bool,
        recommendedMaxWorkingSetGB: Double,
        deviceUtilizationPercent: Double,
        rendererUtilizationPercent: Double,
        tilerUtilizationPercent: Double,
        allocatedSystemMemoryMB: Double,
        inUseSystemMemoryMB: Double
    ) {
        self.deviceName = deviceName
        self.hasUnifiedMemory = hasUnifiedMemory
        self.recommendedMaxWorkingSetGB = recommendedMaxWorkingSetGB
        self.deviceUtilizationPercent = deviceUtilizationPercent
        self.rendererUtilizationPercent = rendererUtilizationPercent
        self.tilerUtilizationPercent = tilerUtilizationPercent
        self.allocatedSystemMemoryMB = allocatedSystemMemoryMB
        self.inUseSystemMemoryMB = inUseSystemMemoryMB
    }
}

public struct MemoryUserlandReading: Equatable, Sendable {
    public let usedGB: Double
    public let totalGB: Double
    public let swapUsedMB: Double
    public let swapTotalMB: Double

    public init(usedGB: Double, totalGB: Double, swapUsedMB: Double, swapTotalMB: Double) {
        self.usedGB = usedGB
        self.totalGB = totalGB
        self.swapUsedMB = swapUsedMB
        self.swapTotalMB = swapTotalMB
    }
}

public struct PowerUserlandReading: Equatable, Sendable {
    public let source: String
    public let batteryPercent: Int?

    public init(source: String, batteryPercent: Int?) {
        self.source = source
        self.batteryPercent = batteryPercent
    }
}

public final class UserlandTelemetryCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let maxHistory = 60
    private var decodeHistory: [Double] = []
    private var prefillHistory: [Double] = []
    private var gpuHistory: [Double] = []
    private var latestDecodeTokPerSec: Double = 0
    private var latestPrefillTokPerSec: Double = 0
    private var latestKVCacheHitRate: Double? = nil
    private var latestKVPressurePercent: Double = 0

    public init() {}

    public func recordInferenceMetrics(
        decodeTokPerSec: Double,
        prefillTokPerSec: Double,
        kvCacheHitRate: Double?,
        kvPressurePercent: Double
    ) {
        lock.withLock {
            self.latestDecodeTokPerSec = decodeTokPerSec
            self.latestPrefillTokPerSec = prefillTokPerSec
            self.latestKVCacheHitRate = kvCacheHitRate
            self.latestKVPressurePercent = kvPressurePercent
        }
    }

    public func sample() -> NodeTelemetrySnapshot {
        let gpu = Self.readGPUUserland()
        let mem = Self.readMemoryUserland()
        let power = Self.readPowerUserland()
        let thermal = ThermalLevel(processThermalState: ProcessInfo.processInfo.thermalState)

        return lock.withLock {
            gpuHistory.append(gpu.deviceUtilizationPercent)
            if gpuHistory.count > maxHistory { gpuHistory.removeFirst(gpuHistory.count - maxHistory) }

            decodeHistory.append(latestDecodeTokPerSec)
            if decodeHistory.count > maxHistory { decodeHistory.removeFirst(decodeHistory.count - maxHistory) }

            prefillHistory.append(latestPrefillTokPerSec)
            if prefillHistory.count > maxHistory { prefillHistory.removeFirst(prefillHistory.count - maxHistory) }

            return NodeTelemetrySnapshot(
                timestamp: Date(),
                gpuUtilizationPercent: gpu.deviceUtilizationPercent,
                rendererUtilizationPercent: gpu.rendererUtilizationPercent,
                tilerUtilizationPercent: gpu.tilerUtilizationPercent,
                memoryUsedGB: mem.usedGB,
                memoryTotalGB: mem.totalGB,
                gpuAllocatedMB: gpu.inUseSystemMemoryMB > 0 ? gpu.inUseSystemMemoryMB : gpu.allocatedSystemMemoryMB,
                swapUsedMB: mem.swapUsedMB,
                swapTotalMB: mem.swapTotalMB,
                kvCacheHitRate: latestKVCacheHitRate,
                kvPressurePercent: latestKVPressurePercent,
                decodeTokPerSec: latestDecodeTokPerSec,
                prefillTokPerSec: latestPrefillTokPerSec,
                thermal: thermal,
                powerSource: power.source,
                batteryPercent: power.batteryPercent,
                decodeHistory: decodeHistory,
                prefillHistory: prefillHistory,
                gpuHistory: gpuHistory,
                metalDeviceName: gpu.deviceName,
                recommendedMaxWorkingSetGB: gpu.recommendedMaxWorkingSetGB > 0 ? gpu.recommendedMaxWorkingSetGB : nil,
                availableMemoryGB: max(0, ((mem.totalGB - mem.usedGB) * 10).rounded() / 10.0),
                freeDiskGB: Self.readFreeDiskGB(),
                memoryPressure: mem.swapUsedMB >= 2048 ? "CRITICAL" : (mem.swapUsedMB >= 1024 ? "WARN" : "NORMAL")
            )
        }
    }

    public func signedSample(using identity: NodeIdentity) throws -> SignedStatusEnvelope<NodeTelemetrySnapshot> {
        let snap = sample()
        return try identity.sign(snap)
    }

    public static func readGPUUserland() -> GPUUserlandReading {
        let metalDevice = MTLCreateSystemDefaultDevice()
        let deviceName = metalDevice?.name ?? "Apple Silicon GPU"
        let hasUnified = metalDevice?.hasUnifiedMemory ?? true
        let maxWorkingGB = Double(metalDevice?.recommendedMaxWorkingSetSize ?? 0) / 1_073_741_824.0
        let metalAllocMB = Double(metalDevice?.currentAllocatedSize ?? 0) / 1_048_576.0

        var devUtil: Double = 0
        var rendUtil: Double = 0
        var tilerUtil: Double = 0
        var allocSysMB: Double = metalAllocMB
        var inUseSysMB: Double = 0

        var iterator: io_iterator_t = 0
        if let matching = IOServiceMatching("IOAccelerator"),
           IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                defer { IOObjectRelease(service) }
                if let prop = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                    if let d = numberValue(prop["Device Utilization %"]) { devUtil = max(devUtil, d) }
                    if let r = numberValue(prop["Renderer Utilization %"]) { rendUtil = max(rendUtil, r) }
                    if let t = numberValue(prop["Tiler Utilization %"]) { tilerUtil = max(tilerUtil, t) }
                    if let a = numberValue(prop["Alloc system memory"]) { allocSysMB = max(allocSysMB, a / 1_048_576.0) }
                    if let u = numberValue(prop["In use system memory"]) { inUseSysMB = max(inUseSysMB, u / 1_048_576.0) }
                }
                service = IOIteratorNext(iterator)
            }
        }

        if allocSysMB == 0 && metalAllocMB > 0 { allocSysMB = metalAllocMB }

        return GPUUserlandReading(
            deviceName: deviceName,
            hasUnifiedMemory: hasUnified,
            recommendedMaxWorkingSetGB: (maxWorkingGB * 10).rounded() / 10.0,
            deviceUtilizationPercent: min(max(devUtil, 0), 100),
            rendererUtilizationPercent: min(max(rendUtil, 0), 100),
            tilerUtilizationPercent: min(max(tilerUtil, 0), 100),
            allocatedSystemMemoryMB: (allocSysMB * 10).rounded() / 10.0,
            inUseSystemMemoryMB: (inUseSysMB * 10).rounded() / 10.0
        )
    }

    public static func readMemoryUserland() -> MemoryUserlandReading {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824.0

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let hostPort = mach_host_self()
        var usedGB: Double = 0

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let pageSize = Double(sysconf(_SC_PAGESIZE))
            let active = Double(vmStats.active_count) * pageSize
            let wired = Double(vmStats.wire_count) * pageSize
            let compressed = Double(vmStats.compressor_page_count) * pageSize
            usedGB = (active + wired + compressed) / 1_073_741_824.0
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        var swapUsedMB: Double = 0
        var swapTotalMB: Double = 0
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            swapUsedMB = Double(swap.xsu_used) / 1_048_576.0
            swapTotalMB = Double(swap.xsu_total) / 1_048_576.0
        }

        return MemoryUserlandReading(
            usedGB: (usedGB * 10).rounded() / 10.0,
            totalGB: (totalGB * 10).rounded() / 10.0,
            swapUsedMB: (swapUsedMB * 10).rounded() / 10.0,
            swapTotalMB: (swapTotalMB * 10).rounded() / 10.0
        )
    }

    public static func readPowerUserland() -> PowerUserlandReading {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return PowerUserlandReading(source: "AC Power", batteryPercent: nil)
        }
        for ps in list {
            if let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] {
                let state = (desc[kIOPSPowerSourceStateKey as String] as? String) ?? "AC Power"
                let capacity = desc[kIOPSCurrentCapacityKey as String] as? Int
                return PowerUserlandReading(source: state, batteryPercent: capacity)
            }
        }
        return PowerUserlandReading(source: "AC Power", batteryPercent: nil)
    }

    public static func readFreeDiskGB() -> Double? {
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
              let freeBytes = attrs[.systemFreeSize] as? NSNumber else {
            return nil
        }
        return ((freeBytes.doubleValue / 1_073_741_824.0) * 10).rounded() / 10.0
    }

    private static func numberValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        return nil
    }
}
