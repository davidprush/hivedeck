import Foundation
import Metal
import Darwin
import HiveDeckCore

public enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case normal = "NORMAL"
    case warn = "WARN"
    case critical = "CRITICAL"
}

public enum ModelAdvisorScope: String, Codable, CaseIterable, Equatable, Sendable {
    case singleMac = "Single Mac"
    case pooledSwarm = "Swarm"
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

    /// Single source of truth for safe single-Mac GPU working-set budget in GB.
    /// Derived from MTLDevice.recommendedMaxWorkingSetSize capped at 72% of unified RAM,
    /// minus live swap & macOS memory-pressure headroom penalties.
    public var safeSingleMacGPUBudgetGB: Double {
        let rawMax = recommendedMaxWorkingSetGB > 0
            ? recommendedMaxWorkingSetGB
            : physicalRAMGB * 0.72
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

    /// Effective GPU budget for a given advisor scope.
    public func budgetGB(for scope: ModelAdvisorScope) -> Double {
        switch scope {
        case .singleMac:
            return safeSingleMacGPUBudgetGB
        case .pooledSwarm:
            if let pooled = pooledSwarmBudgetGB, pooled > safeSingleMacGPUBudgetGB {
                return pooled
            }
            return safeSingleMacGPUBudgetGB
        }
    }

    public var effectiveBudgetGB: Double {
        if let pooled = pooledSwarmBudgetGB, pooled > safeSingleMacGPUBudgetGB {
            return pooled
        }
        return safeSingleMacGPUBudgetGB
    }

    public func withPooledSwarmBudget(_ pooledGB: Double?) -> HardwareMemoryProfile {
        HardwareMemoryProfile(
            physicalRAMBytes: physicalRAMBytes,
            recommendedMaxWorkingSetBytes: recommendedMaxWorkingSetBytes,
            availableMemoryBytes: availableMemoryBytes,
            swapUsedBytes: swapUsedBytes,
            memoryPressure: memoryPressure,
            pooledSwarmBudgetGB: pooledGB
        )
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
        let workingGB = safeWorkingSetGB ?? ((physicalRAMGB * 0.72 * 100).rounded() / 100.0)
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

    /// Reads pure-userland Apple Silicon memory telemetry via Metal + Mach + sysctl (zero sudo).
    public static func current(pooledSwarmBudgetGB: Double? = nil) -> HardwareMemoryProfile {
        let physical = ProcessInfo.processInfo.physicalMemory
        let metalWorking = UInt64(MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? UInt64(Double(physical) * 0.72))
        let available = readAvailableMemoryBytes(fallback: metalWorking)
        let swapUsed = readSwapUsedBytes()
        let pressure = readMemoryPressure(swapUsedBytes: swapUsed, physicalRAMBytes: physical)
        return HardwareMemoryProfile(
            physicalRAMBytes: physical,
            recommendedMaxWorkingSetBytes: metalWorking,
            availableMemoryBytes: available,
            swapUsedBytes: swapUsed,
            memoryPressure: pressure,
            pooledSwarmBudgetGB: pooledSwarmBudgetGB
        )
    }

    private static func readAvailableMemoryBytes(fallback: UInt64) -> UInt64 {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr -> kern_return_t in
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
    case optimalSwarm = "Optimal Swarm"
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
    public let kvBitsSelected: Int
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
        kvBitsSelected: Int = 4,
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
        self.kvBitsSelected = kvBitsSelected
        self.reason = reason
        self.recommendedModelID = recommendedModelID
        self.recommendedModelName = recommendedModelName
    }
}

public enum MemoryGuardrail {
    /// Computes the live pooled GPU safe working-set budget across active online swarm nodes.
    public static func pooledSwarmBudgetGB(for nodes: [SwarmNode], localSingleMacBudgetGB: Double? = nil) -> Double {
        let active = nodes.filter { $0.lifecycleState == .active && $0.computeRole.isActiveCompute }
        guard !active.isEmpty else {
            return localSingleMacBudgetGB ?? 0.0
        }
        let sum = active.reduce(0.0) { acc, node in
            if node.isLocal, let localBudget = localSingleMacBudgetGB {
                return acc + localBudget
            }
            let nodeSwapGB = node.telemetry.swapUsedMB / 1024.0
            let swapPenalty = max(0.0, nodeSwapGB - 2.0) * 0.5
            let safe = max(2.0, node.memoryTotalGB * 0.72 - swapPenalty)
            return acc + safe
        }
        return (sum * 100).rounded() / 100.0
    }

    public static func recommendedModel(
        for profile: HardwareMemoryProfile,
        scope: ModelAdvisorScope = .pooledSwarm
    ) -> MLXModelDescriptor {
        let budget = profile.budgetGB(for: scope)
        if budget >= 46.0, let flagship = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "nightmedia/Qwen3-Coder-Next-mxfp4-mlx" }) {
            return flagship
        }
        if budget >= 21.0, let qwen4 = MLXModelDescriptor.curatedCatalog.first(where: { $0.modelID == "mlx-community/Qwen4-35B-A3B-OptiQ-4bit" }) {
            return qwen4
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
        scope: ModelAdvisorScope? = nil,
        contextTokens: Int? = nil,
        kvBits: Int? = nil
    ) -> MemoryPreflightAssessment {
        let resolvedScope: ModelAdvisorScope = scope ?? (profile.pooledSwarmBudgetGB != nil ? .pooledSwarm : .singleMac)
        let ctx = contextTokens ?? model.recommendedContextTokens
        let budgetGB = profile.budgetGB(for: resolvedScope)
        let kvDecision = AdaptiveKVController.select(
            model: model,
            profile: profile,
            scope: resolvedScope,
            contextTokens: ctx,
            overrideBits: kvBits
        )
        let activeKVBits = kvDecision.kvBits
        let kvGB = (model.estimatedKVCacheGB(contextTokens: ctx, kvBits: activeKVBits) * 100).rounded() / 100.0
        let totalGB = ((model.estimatedMemoryGB + kvGB) * 100).rounded() / 100.0
        let headroomGB = ((budgetGB - totalGB) * 100).rounded() / 100.0
        let rec = recommendedModel(for: profile, scope: resolvedScope)
        let isSwarmPoolActive = resolvedScope == .pooledSwarm && (profile.pooledSwarmBudgetGB ?? 0) > profile.safeSingleMacGPUBudgetGB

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
                kvBitsSelected: activeKVBits,
                reason: String(format: "macOS memory pressure is CRITICAL (swap %.1f GB). Blocked %.2f GB load to prevent system freeze.", profile.swapUsedGB, totalGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        // Hard-block 64 GB+ / Swarm tier models when active scope budget is below required footprint.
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
                kvBitsSelected: activeKVBits,
                reason: String(format: "Needs %.2f GB (%.2f GB weights + %.2f GB KV) vs %.2f GB safe GPU budget. Requires a 64 GB+ Mac or Multi-Mac Swarm.", totalGB, model.estimatedMemoryGB, kvGB, budgetGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        // Tight allowance on 24 GB Mac for 4-bit quantized KV models like Qwen3-Coder-30B-A3B (17.20 GB) when pressure is normal.
        let tightAllowanceGB = (activeKVBits == 4 && profile.memoryPressure == .normal && profile.physicalRAMGB >= 24.0) ? 1.15 : 0.0
        if totalGB > budgetGB + tightAllowanceGB {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: false,
                status: .blockedExceedsMemory,
                badgeText: ModelFitStatus.blockedExceedsMemory.rawValue,
                secondaryBadge: model.estimatedMemoryGB >= 19.0 ? "Requires Swarm / 64 GB+" : nil,
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                kvBitsSelected: activeKVBits,
                reason: String(format: "Needs %.2f GB (%.2f GB weights + %.2f GB KV) vs %.2f GB safe GPU budget.", totalGB, model.estimatedMemoryGB, kvGB, budgetGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        // Unlocked Swarm-tier model when pooled budget covers it!
        if model.tier == .swarm64GB && isSwarmPoolActive && totalGB <= budgetGB {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: true,
                status: .optimalSwarm,
                badgeText: "Optimal Swarm",
                secondaryBadge: String(format: "%.1f GB Headroom", max(0, headroomGB)),
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                kvBitsSelected: activeKVBits,
                reason: String(format: "Unlocked across pooled swarm (%.2f GB total vs %.1f GB pooled budget).", totalGB, budgetGB),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        let isRec = (model.modelID == rec.modelID) || (model.isRecommended24GB && profile.physicalRAMGB >= 23.0 && profile.physicalRAMGB <= 36.0 && !isSwarmPoolActive)
        if headroomGB < 0.75 && !isRec {
            return MemoryPreflightAssessment(
                modelID: model.modelID,
                allowed: true,
                status: .tight,
                badgeText: ModelFitStatus.tight.rawValue,
                secondaryBadge: "4-bit KV Required",
                safeGPUBudgetGB: budgetGB,
                estimatedWeightsGB: model.estimatedMemoryGB,
                estimatedKVCacheGB: kvGB,
                totalRequiredGB: totalGB,
                headroomGB: headroomGB,
                kvBitsSelected: activeKVBits,
                reason: String(format: "Fits tightly at %.2f GB vs %.1f GB safe GPU budget with %d-bit quantized KV cache.", totalGB, budgetGB, activeKVBits),
                recommendedModelID: rec.modelID,
                recommendedModelName: rec.displayName
            )
        }

        let status: ModelFitStatus = isRec ? .recommended : .fits
        let badge = isRec ? "Recommended Overall" : (isSwarmPoolActive ? "Fits Swarm" : "Optimal Single-Mac")
        return MemoryPreflightAssessment(
            modelID: model.modelID,
            allowed: true,
            status: status,
            badgeText: badge,
            secondaryBadge: kvDecision.badgeLabel,
            safeGPUBudgetGB: budgetGB,
            estimatedWeightsGB: model.estimatedMemoryGB,
            estimatedKVCacheGB: kvGB,
            totalRequiredGB: totalGB,
            headroomGB: headroomGB,
            kvBitsSelected: activeKVBits,
            reason: String(format: "Fits cleanly: %.2f GB total vs %.1f GB safe GPU budget (%.1f GB headroom · %d-bit KV).", totalGB, budgetGB, headroomGB, activeKVBits),
            recommendedModelID: rec.modelID,
            recommendedModelName: rec.displayName
        )
    }
}
