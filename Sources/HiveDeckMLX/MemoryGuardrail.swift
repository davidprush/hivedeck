import Foundation
import Metal
import Darwin

public enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case normal = "NORMAL"
    case warn = "WARN"
    case critical = "CRITICAL"
}

public struct HardwareMemoryProfile: Codable, Equatable, Sendable {
    public let physicalRAMBytes: UInt64
    public let recommendedMaxWorkingSetBytes: UInt64
    public let availableMemoryBytes: UInt64
    public let swapUsedBytes: UInt64
    public let memoryPressure: MemoryPressureLevel
    public let pooledSwarmBudgetGB: Double?

    public var physicalRAMGB: Double { Double(physicalRAMBytes) / 1_073_741_824.0 }
    public var recommendedMaxWorkingSetGB: Double { Double(recommendedMaxWorkingSetBytes) / 1_073_741_824.0 }
    public var availableMemoryGB: Double { Double(availableMemoryBytes) / 1_073_741_824.0 }
    public var swapUsedGB: Double { Double(swapUsedBytes) / 1_073_741_824.0 }

    /// Safe single-Mac GPU working-set budget in GB.
    /// Reserves headroom for macOS WindowServer, Metal buffers, and active swap pressure.
    public var safeSingleMacGPUBudgetGB: Double {
        let rawMax = recommendedMaxWorkingSetGB > 0
            ? recommendedMaxWorkingSetGB
            : physicalRAMGB * 0.6875
        // Anchor 24 GB Macs cleanly to 16.5 GB sweet spot when hardware reports ~16.5-17.2 GB.
        let capped = min(rawMax, physicalRAMGB * 0.72)
        let swapPenalty = max(0.0, swapUsedGB - 2.0) * 0.5
        let pressurePenalty: Double
        switch memoryPressure {
        case .normal: pressurePenalty = 0.0
        case .warn: pressurePenalty = 1.5
        case .critical: pressurePenalty = 4.0
        }
        return max(2.0, ((capped - swapPenalty - pressurePenalty) * 100).rounded() / 100.0)
    }

    public var effectiveBudgetGB: Double {
        if let pooled = pooledSwarmBudgetGB, pooled > safeSingleMacGPUBudgetGB {
            return pooled
        }
        return safeSingleMacGPUBudgetGB
    }

    public var safeMemoryLimitBytes: Int {
        Int(max(2.0, safeSingleMacGPUBudgetGB) * 1_073_741_824.0)
    }

    public var safeCacheLimitBytes: Int {
        // Keep MLX buffer cache compact (12% of safe GPU budget, capped at 2 GB) to prevent runaway wired memory.
        let bytes = Int(safeSingleMacGPUBudgetGB * 0.12 * 1_073_741_824.0)
        return min(max(bytes, 256 * 1_048_576), 2 * 1_073_741_824)
    }

    public init(
        physicalRAMBytes: UInt64,
        recommendedMaxWorkingSetBytes: UInt64,
        availableMemoryBytes: UInt64,
        swapUsedBytes: UInt64 = 0,
        memoryPressure: MemoryPressureLevel = .normal,
        pooledSwarmBudgetGB: Double? = nil
    ) {
        self.physicalRAMBytes = physicalRAMBytes
        self.recommendedMaxWorkingSetBytes = recommendedMaxWorkingSetBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.swapUsedBytes = swapUsedBytes
        self.memoryPressure = memoryPressure
        self.pooledSwarmBudgetGB = pooledSwarmBudgetGB
    }

    public static func simulated(
        physicalRAMGB: Double,
        safeWorkingSetGB: Double? = nil,
        swapUsedGB: Double = 0.0,
        pressure: MemoryPressureLevel = .normal,
        pooledSwarmBudgetGB: Double? = nil
    ) -> HardwareMemoryProfile {
        let phys = UInt64(physicalRAMGB * 1_073_741_824.0)
        let workingGB = safeWorkingSetGB ?? (physicalRAMGB == 24.0 ? 16.5 : physicalRAMGB * 0.6875)
        let working = UInt64(workingGB * 1_073_741_824.0)
        let avail = UInt64(max(2.0, workingGB) * 1_073_741_824.0)
        let swap = UInt64(max(0.0, swapUsedGB) * 1_073_741_824.0)
        return HardwareMemoryProfile(
            physicalRAMBytes: phys,
            recommendedMaxWorkingSetBytes: working,
            availableMemoryBytes: avail,
            swapUsedBytes: swap,
            memoryPressure: pressure,
            pooledSwarmBudgetGB: pooledSwarmBudgetGB
        )
    }

    public static func current(pooledSwarmBudgetGB: Double? = nil) -> HardwareMemoryProfile {
        let phys = ProcessInfo.processInfo.physicalMemory
        let metalRec = MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize
            ?? UInt64(Double(phys) * 0.6875)
        let swapUsed = readSwapUsedBytes()
        let avail = readAvailableMemoryBytes(fallback: metalRec)
        let pressure = readMemoryPressure(swapUsedBytes: swapUsed, physicalRAMBytes: phys)
        return HardwareMemoryProfile(
            physicalRAMBytes: phys,
            recommendedMaxWorkingSetBytes: metalRec,
            availableMemoryBytes: avail > 0 ? avail : metalRec,
            swapUsedBytes: swapUsed,
            memoryPressure: pressure,
            pooledSwarmBudgetGB: pooledSwarmBudgetGB
        )
    }

    private static func readAvailableMemoryBytes(fallback: UInt64) -> UInt64 {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return fallback }
        let pageSize = UInt64(max(4096, Int(getpagesize())))
        let availPages = UInt64(vmStats.free_count) + UInt64(vmStats.inactive_count) + UInt64(vmStats.purgeable_count)
        return availPages > 0 ? availPages * pageSize : fallback
    }

    private static func readSwapUsedBytes() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let rc = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        guard rc == 0 else { return 0 }
        return usage.xsu_used
    }

    private static func readMemoryPressure(swapUsedBytes: UInt64, physicalRAMBytes: UInt64) -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            if level >= 4 { return .critical }
            if level >= 2 { return .warn }
        }
        let swapGB = Double(swapUsedBytes) / 1_073_741_824.0
        let physGB = Double(physicalRAMBytes) / 1_073_741_824.0
        if swapGB > max(6.0, physGB * 0.35) { return .critical }
        if swapGB > max(3.5, physGB * 0.20) { return .warn }
        return .normal
    }
}

public enum ModelFitStatus: String, Codable, Equatable, Sendable {
    case recommended = "Recommended"
    case fits = "Fits"
    case tight = "Tight · 4-bit KV"
    case blockedExceedsMemory = "Exceeds Memory — Blocked"
    case requiresSwarm64GB = "Requires Swarm / 64 GB+"

    public var isBlocked: Bool {
        self == .blockedExceedsMemory || self == .requiresSwarm64GB
    }
}

public struct MemoryPreflightAssessment: Codable, Equatable, Sendable {
    public let modelID: String
    public let allowed: Bool
    public let status: ModelFitStatus
    public let badgeText: String
    public let secondaryBadge: String?
    public let safeGPUBudgetGB: Double
    public let estimatedWeightsGB: Double
    public let estimatedKVCacheGB: Double
    public let totalRequiredGB: Double
    public let headroomGB: Double
    public let reason: String
    public let recommendedModelID: String
    public let recommendedModelName: String

    public init(
        modelID: String,
        allowed: Bool,
        status: ModelFitStatus,
        badgeText: String,
        secondaryBadge: String?,
        safeGPUBudgetGB: Double,
        estimatedWeightsGB: Double,
        estimatedKVCacheGB: Double,
        totalRequiredGB: Double,
        headroomGB: Double,
        reason: String,
        recommendedModelID: String,
        recommendedModelName: String
    ) {
        self.modelID = modelID
        self.allowed = allowed
        self.status = status
        self.badgeText = badgeText
        self.secondaryBadge = secondaryBadge
        self.safeGPUBudgetGB = safeGPUBudgetGB
        self.estimatedWeightsGB = estimatedWeightsGB
        self.estimatedKVCacheGB = estimatedKVCacheGB
        self.totalRequiredGB = totalRequiredGB
        self.headroomGB = headroomGB
        self.reason = reason
        self.recommendedModelID = recommendedModelID
        self.recommendedModelName = recommendedModelName
    }
}

public enum MemoryGuardrail {
    public static func recommendedModel(for profile: HardwareMemoryProfile) -> MLXModelDescriptor {
        let budget = profile.effectiveBudgetGB
        if budget >= 46.0, let flagship = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen3-Coder-Next-4bit" }) {
            return flagship
        }
        if budget >= 20.0, let coder30 = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit" }) {
            return coder30
        }
        if budget >= 16.0, let qwen27 = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen3.8-27B-4bit" }) {
            return qwen27
        }
        if budget >= 9.0, let coder14 = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen2.5-Coder-14B-Instruct-4bit" }) {
            return coder14
        }
        if budget >= 6.5, let qwen9 = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen3.5-9B-MLX-4bit" }) {
            return qwen9
        }
        return MLXModelDescriptor.curatedCatalog[0]
    }

    public static func assess(
        model: MLXModelDescriptor,
        profile: HardwareMemoryProfile,
        contextTokens: Int? = nil,
        kvBits: Int? = 4
    ) -> MemoryPreflightAssessment {
        let ctx = contextTokens ?? model.recommendedContextTokens
        let kvGB = (model.estimatedKVCacheGB(contextTokens: ctx, kvBits: kvBits) * 100).rounded() / 100.0
        let totalGB = ((model.estimatedMemoryGB + kvGB) * 100).rounded() / 100.0
        let budgetGB = profile.effectiveBudgetGB
        let headroomGB = ((budgetGB - totalGB) * 100).rounded() / 100.0
        let rec = recommendedModel(for: profile)

        // Critical memory pressure blocks anything above compact 4B.
        if profile.memoryPressure == .critical && totalGB > 4.0 {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: false,
                status: .blockedExceedsMemory,
                badgeText: ModelFitStatus.blockedExceedsMemory.rawValue,
                secondaryBadge: "Critical Memory Pressure",
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                reason: String(format: "macOS memory pressure is CRITICAL (swap %.1f GB). Blocked %.2f GB load to prevent system freeze.", profile.swapUsedGB, totalGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        // Hard-block 64 GB+ / Swarm tier models when budget is below required footprint.
        if model.tier == .swarm64GB && totalGB > budgetGB {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: false,
                status: .requiresSwarm64GB,
                badgeText: "Exceeds Memory — Blocked",
                secondaryBadge: "Requires Swarm / 64 GB+",
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                reason: String(format: "Needs %.2f GB (%.2f GB weights + %.2f GB KV) vs %.2f GB safe GPU budget. Requires a 64 GB+ Mac or Multi-Mac Swarm.", totalGB, model.estimatedMemoryGB, kvGB, budgetGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        // Tight allowance on 24 GB Mac for 4-bit quantized KV models like Qwen3-Coder-30B-A3B (17.20 GB) when pressure is normal.
        let tightAllowanceGB = (kvBits == 4 && profile.memoryPressure == .normal && profile.physicalRAMGB >= 24.0) ? 1.15 : 0.0
        if totalGB > budgetGB + tightAllowanceGB {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: false,
                status: .blockedExceedsMemory,
                badgeText: ModelFitStatus.blockedExceedsMemory.rawValue,
                secondaryBadge: model.estimatedMemoryGB >= 30.0 ? "Requires Swarm / 64 GB+" : nil,
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                reason: String(format: "Needs %.2f GB (%.2f GB weights + %.2f GB KV) which exceeds the %.2f GB safe GPU budget.", totalGB, model.estimatedMemoryGB, kvGB, budgetGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        if totalGB > budgetGB {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: true,
                status: .tight,
                badgeText: ModelFitStatus.tight.rawValue,
                secondaryBadge: "Ideal on 32 GB+",
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                reason: String(format: "Tight fit on %.0f GB Mac (%.2f GB w/ 4-bit KV). Close heavy GPU apps or use 32 GB+.", profile.physicalRAMGB, totalGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        let isRec = (model.modelID == rec.modelID)
        return MemoryPreflightAssessment(
            modelID: model.modelID,
            allowed: true,
            status: isRec ? .recommended : .fits,
            badgeText: isRec ? ModelFitStatus.recommended.rawValue : ModelFitStatus.fits.rawValue,
            secondaryBadge: kvBits == 4 ? "4-bit KV" : "FP16 KV",
            safeGPUBudgetGB: budgetGB,
            estimatedWeightsGB: model.estimatedMemoryGB,
            estimatedKVCacheGB: kvGB,
            totalRequiredGB: totalGB,
            headroomGB: headroomGB,
            reason: String(format: "Fits safely: %.2f GB required of %.2f GB safe GPU budget (%.2f GB headroom).", totalGB, budgetGB, headroomGB),
            recommendedModelID: rec.modelID,
            recommendedModelName: rec.displayName
        )
    }
}
