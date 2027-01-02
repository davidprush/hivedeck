import Foundation
import HiveDeckCore

/// Fit classification for a catalog model on a specific Mac.
public enum ModelFitCategory: String, Codable, Equatable, Hashable, Sendable {
    case fits
    case tight
    case doesNotFit
    case unknown
    case excludedByPolicy

    /// Sentence-case label matching Scintora interface conventions.
    public var displayLabel: String {
        switch self {
        case .fits: return "Fits"
        case .tight: return "Tight"
        case .doesNotFit: return "Does not fit"
        case .unknown: return "Unknown"
        case .excludedByPolicy: return "Disabled"
        }
    }

    /// Whether loading is permitted by the advisor (runtime guard still has final authority).
    public var allowsLoad: Bool {
        self == .fits || self == .tight
    }
}

/// Pure memory-pressure classification with no Metal/AppKit dependencies.
public enum FitMemoryPressure: String, Codable, Equatable, Hashable, Sendable {
    case normal = "NORMAL"
    case warn = "WARN"
    case critical = "CRITICAL"

    public static func from(raw: String?) -> FitMemoryPressure {
        guard let raw else { return .normal }
        switch raw.uppercased() {
        case "WARN", "WARNING": return .warn
        case "CRITICAL": return .critical
        default: return .normal
        }
    }
}

/// Plain hardware snapshot for one Mac used by ModelFitCalculator.
/// Unified memory only: RAM and GPU memory are never added together.
public struct ModelFitHardwareSnapshot: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var nodeID: String
    public var displayName: String
    public var chipName: String
    public var metalDeviceName: String
    public var physicalRAMBytes: UInt64
    public var metalRecommendedWorkingSetBytes: UInt64
    public var availableMemoryBytes: UInt64
    public var swapUsedBytes: UInt64
    public var memoryPressure: FitMemoryPressure
    public var freeDiskBytes: UInt64?
    public var thermalState: ThermalLevel
    /// Capability flag controlling whether this Mac is allowed to run local models.
    /// Exclusion is always driven by this capability flag, never by hostnames.
    public var localModelsEnabled: Bool
    public var isOnline: Bool
    public var timestamp: Date
    public var currentlyLoadedModelID: String?
    public var currentlyLoadedModelMemoryGB: Double?

    public init(
        schemaVersion: Int = 1,
        nodeID: String,
        displayName: String,
        chipName: String,
        metalDeviceName: String = "",
        physicalRAMBytes: UInt64,
        metalRecommendedWorkingSetBytes: UInt64,
        availableMemoryBytes: UInt64,
        swapUsedBytes: UInt64 = 0,
        memoryPressure: FitMemoryPressure = .normal,
        freeDiskBytes: UInt64? = nil,
        thermalState: ThermalLevel = .nominal,
        localModelsEnabled: Bool = true,
        isOnline: Bool = true,
        timestamp: Date = Date(),
        currentlyLoadedModelID: String? = nil,
        currentlyLoadedModelMemoryGB: Double? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.nodeID = nodeID
        self.displayName = displayName
        self.chipName = chipName
        self.metalDeviceName = metalDeviceName.isEmpty ? chipName : metalDeviceName
        self.physicalRAMBytes = physicalRAMBytes
        self.metalRecommendedWorkingSetBytes = metalRecommendedWorkingSetBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.swapUsedBytes = swapUsedBytes
        self.memoryPressure = memoryPressure
        self.freeDiskBytes = freeDiskBytes
        self.thermalState = thermalState
        self.localModelsEnabled = localModelsEnabled
        self.isOnline = isOnline
        self.timestamp = timestamp
        self.currentlyLoadedModelID = currentlyLoadedModelID
        self.currentlyLoadedModelMemoryGB = currentlyLoadedModelMemoryGB
    }

    public var physicalRAMGB: Double { Double(physicalRAMBytes) / 1_073_741_824.0 }
    public var metalWorkingSetGB: Double { Double(metalRecommendedWorkingSetBytes) / 1_073_741_824.0 }
    public var availableMemoryGB: Double { Double(availableMemoryBytes) / 1_073_741_824.0 }
    public var swapUsedGB: Double { Double(swapUsedBytes) / 1_073_741_824.0 }
    public var freeDiskGB: Double? { freeDiskBytes.map { Double($0) / 1_073_741_824.0 } }

    /// Convenience builder from an existing SwarmNode so callers don't duplicate conversion logic.
    public static func from(
        node: SwarmNode,
        currentlyLoadedModelID: String? = nil,
        currentlyLoadedModelMemoryGB: Double? = nil
    ) -> ModelFitHardwareSnapshot {
        let gib: Double = 1_073_741_824.0
        let physBytes = UInt64(max(0, node.memoryTotalGB) * gib)
        let recWorkingGB = node.telemetry.recommendedMaxWorkingSetGB ?? (node.memoryTotalGB * 0.72)
        let recWorkingBytes = UInt64(max(0, recWorkingGB) * gib)
        let inferredAvailGB = max(0, node.memoryTotalGB - node.telemetry.memoryUsedGB)
        let availGB = node.telemetry.availableMemoryGB ?? inferredAvailGB
        let availBytes = UInt64(max(0, availGB) * gib)
        let swapBytes = UInt64(max(0, node.telemetry.swapUsedMB) * 1_048_576.0)
        let freeDiskBytes = node.telemetry.freeDiskGB.map { UInt64(max(0, $0) * gib) }

        let pressure: FitMemoryPressure
        if let raw = node.telemetry.memoryPressure {
            pressure = FitMemoryPressure.from(raw: raw)
        } else if node.telemetry.swapUsedMB >= 2048 {
            pressure = .critical
        } else if node.telemetry.swapUsedMB >= 1024 {
            pressure = .warn
        } else {
            pressure = .normal
        }

        return ModelFitHardwareSnapshot(
            schemaVersion: 1,
            nodeID: node.id,
            displayName: node.displayName,
            chipName: node.chipName,
            metalDeviceName: node.telemetry.metalDeviceName ?? node.chipName,
            physicalRAMBytes: physBytes,
            metalRecommendedWorkingSetBytes: recWorkingBytes,
            availableMemoryBytes: availBytes,
            swapUsedBytes: swapBytes,
            memoryPressure: pressure,
            freeDiskBytes: freeDiskBytes,
            thermalState: node.telemetry.thermal,
            localModelsEnabled: node.localModelsEnabled,
            isOnline: !node.isOffline && node.lifecycleState != .removed,
            timestamp: node.telemetry.timestamp,
            currentlyLoadedModelID: currentlyLoadedModelID,
            currentlyLoadedModelMemoryGB: currentlyLoadedModelMemoryGB
        )
    }
}

/// Pure catalog model specification for fit & speed calculation.
public struct ModelFitCatalogSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String { modelID }
    public let modelID: String
    public let displayName: String
    public let quantization: String
    public let estimatedMemoryGB: Double
    public let weightsBytes: UInt64?
    public let downloadBytes: UInt64?
    public let layerCount: Int?
    public let kvHeads: Int?
    public let headDimension: Int?
    public let totalParametersBillions: Double?
    public let activeParametersBillions: Double?
    public let supportedMLXArchitecture: Bool
    public let isMoE: Bool
    public let kvBytesPerTokenFP16: Double
    public let recommendedContextTokens: Int
    public let maxContextTokens: Int
    public let fallbackMinTokPerSec: Double?
    public let fallbackMaxTokPerSec: Double?

    public init(
        modelID: String,
        displayName: String,
        quantization: String,
        estimatedMemoryGB: Double,
        weightsBytes: UInt64? = nil,
        downloadBytes: UInt64? = nil,
        layerCount: Int? = nil,
        kvHeads: Int? = nil,
        headDimension: Int? = nil,
        totalParametersBillions: Double? = nil,
        activeParametersBillions: Double? = nil,
        supportedMLXArchitecture: Bool = true,
        isMoE: Bool = false,
        kvBytesPerTokenFP16: Double = 65536,
        recommendedContextTokens: Int = 8192,
        maxContextTokens: Int = 32768,
        fallbackMinTokPerSec: Double? = nil,
        fallbackMaxTokPerSec: Double? = nil
    ) {
        self.modelID = modelID
        self.displayName = displayName
        self.quantization = quantization
        self.estimatedMemoryGB = estimatedMemoryGB
        self.weightsBytes = weightsBytes
        self.downloadBytes = downloadBytes
        self.layerCount = layerCount
        self.kvHeads = kvHeads
        self.headDimension = headDimension
        self.totalParametersBillions = totalParametersBillions
        self.activeParametersBillions = activeParametersBillions
        self.supportedMLXArchitecture = supportedMLXArchitecture
        self.isMoE = isMoE
        self.kvBytesPerTokenFP16 = kvBytesPerTokenFP16
        self.recommendedContextTokens = recommendedContextTokens
        self.maxContextTokens = maxContextTokens
        self.fallbackMinTokPerSec = fallbackMinTokPerSec
        self.fallbackMaxTokPerSec = fallbackMaxTokPerSec
    }

    /// Total weights footprint in GB (includes all experts for MoE models).
    public var resolvedWeightsGB: Double {
        if let bytes = weightsBytes, bytes > 0 {
            return Double(bytes) / 1_073_741_824.0
        }
        return max(0, estimatedMemoryGB)
    }

    /// Fraction of weights read per generated token (active / total for MoE; 1.0 for dense).
    public var activeParameterFraction: Double {
        if isMoE,
           let total = totalParametersBillions, total > 0,
           let active = activeParametersBillions, active > 0 {
            return min(1.0, max(0.05, active / total))
        }
        return 1.0
    }

    /// Estimated KV-cache footprint in GB for a given context length and KV quantization bits (4, 8, or 16).
    public func estimatedKVCacheGB(contextTokens: Int, kvBits: Int = 4) -> Double {
        let clampedCtx = Double(max(512, contextTokens))
        let precisionRatio = max(0.25, Double(kvBits) / 16.0)
        if let layers = layerCount, layers > 0,
           let heads = kvHeads, heads > 0,
           let headDim = headDimension, headDim > 0 {
            // 2 (K and V) * layers * kvHeads * headDim * 2 bytes (FP16) * precisionRatio
            let fp16BytesPerToken = Double(2 * layers * heads * headDim * 2)
            return (clampedCtx * fp16BytesPerToken * precisionRatio) / 1_073_741_824.0
        }
        return (clampedCtx * kvBytesPerTokenFP16 * precisionRatio) / 1_073_741_824.0
    }
}

/// Provenance label for every speed range so an estimate is never presented as a measurement.
public enum SpeedEstimateSource: String, Codable, Equatable, Sendable {
    case estimated = "Estimated"
    case basedOnRecentReplies = "Based on recent replies"
}

public struct SpeedEstimate: Codable, Equatable, Sendable {
    public let minTokPerSec: Double
    public let maxTokPerSec: Double
    public let source: SpeedEstimateSource
    public let isRoughEstimate: Bool
    public let sampleCount: Int
    public let note: String?

    public init(
        minTokPerSec: Double,
        maxTokPerSec: Double,
        source: SpeedEstimateSource,
        isRoughEstimate: Bool = false,
        sampleCount: Int = 0,
        note: String? = nil
    ) {
        let lo = max(0.1, min(minTokPerSec, maxTokPerSec))
        let hi = max(lo, max(minTokPerSec, maxTokPerSec))
        self.minTokPerSec = (lo * 10).rounded() / 10.0
        self.maxTokPerSec = (hi * 10).rounded() / 10.0
        self.source = source
        self.isRoughEstimate = isRoughEstimate
        self.sampleCount = sampleCount
        self.note = note
    }

    public var formattedRange: String {
        if maxTokPerSec >= 10 {
            return "\(Int(minTokPerSec.rounded()))–\(Int(maxTokPerSec.rounded())) tok/s"
        }
        return String(format: "%.1f–%.1f tok/s", minTokPerSec, maxTokPerSec)
    }

    public var sourceLabel: String {
        if source == .basedOnRecentReplies {
            return "Based on recent replies"
        }
        let base = isRoughEstimate ? "Estimated (rough)" : "Estimated"
        if let note, !note.isEmpty { return "\(base) · \(note)" }
        return base
    }
}

public enum ModelFitSuggestion: Codable, Equatable, Hashable, Sendable {
    case shorterContext(tokens: Int)
    case lowerQuantization(modelID: String, displayName: String, quantization: String)
    case smallerModel(modelID: String, displayName: String)

    public var displayText: String {
        switch self {
        case .shorterContext(let tokens):
            return "Try \(max(1, tokens / 1024))K context"
        case .lowerQuantization(_, let name, let quant):
            return "Try \(name) (\(quant))"
        case .smallerModel(_, let name):
            return "Try \(name)"
        }
    }
}

public struct ModelFitResult: Codable, Equatable, Sendable {
    public let modelID: String
    public let nodeID: String
    public let nodeDisplayName: String
    public let category: ModelFitCategory
    public let usableBudgetGB: Double
    public let weightsGB: Double
    public let kvCacheGB: Double
    public let draftWeightsGB: Double
    public let runtimeWorkspaceGB: Double
    public let estimatedPeakMemoryGB: Double
    public let headroomGB: Double
    public let contextTokens: Int
    public let kvBits: Int
    public let speedEstimate: SpeedEstimate?
    public let reason: String
    public let suggestions: [ModelFitSuggestion]

    public var allowsLoad: Bool { category.allowsLoad }

    public init(
        modelID: String,
        nodeID: String,
        nodeDisplayName: String,
        category: ModelFitCategory,
        usableBudgetGB: Double,
        weightsGB: Double,
        kvCacheGB: Double,
        draftWeightsGB: Double,
        runtimeWorkspaceGB: Double,
        estimatedPeakMemoryGB: Double,
        headroomGB: Double,
        contextTokens: Int,
        kvBits: Int,
        speedEstimate: SpeedEstimate?,
        reason: String,
        suggestions: [ModelFitSuggestion] = []
    ) {
        self.modelID = modelID
        self.nodeID = nodeID
        self.nodeDisplayName = nodeDisplayName
        self.category = category
        self.usableBudgetGB = usableBudgetGB
        self.weightsGB = weightsGB
        self.kvCacheGB = kvCacheGB
        self.draftWeightsGB = draftWeightsGB
        self.runtimeWorkspaceGB = runtimeWorkspaceGB
        self.estimatedPeakMemoryGB = estimatedPeakMemoryGB
        self.headroomGB = headroomGB
        self.contextTokens = contextTokens
        self.kvBits = kvBits
        self.speedEstimate = speedEstimate
        self.reason = reason
        self.suggestions = suggestions
    }
}
