import Foundation

public struct MLXModelDescriptor: Identifiable, Codable, Equatable, Sendable {
    public var id: String { modelID }
    public let modelID: String
    public let displayName: String
    public let quantization: String
    public let estimatedMemoryGB: Double
    public let supportsSpeculativeDraft: Bool

    public init(modelID: String, displayName: String, quantization: String, estimatedMemoryGB: Double, supportsSpeculativeDraft: Bool = true) {
        self.modelID = modelID
        self.displayName = displayName
        self.quantization = quantization
        self.estimatedMemoryGB = estimatedMemoryGB
        self.supportsSpeculativeDraft = supportsSpeculativeDraft
    }

    public static let defaultCatalog: [MLXModelDescriptor] = [
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            displayName: "Qwen2.5 0.5B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 0.6
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen2.5-3B-Instruct-4bit",
            displayName: "Qwen2.5 3B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 2.4
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3-30B-A3B-4bit",
            displayName: "Qwen3 30B-A3B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 18.0
        )
    ]
}

public enum ParityStatus: String, Codable, Equatable, Sendable {
    case pass = "PASS"
    case fail = "FAIL"
    case pending = "PENDING"
}

public struct CompositorMetrics: Codable, Equatable, Sendable {
    public var prefixCacheHitRate: Double
    public var speculativeAcceptRate: Double
    public var speedupVsSingleMac: Double
    public var draftDepth: Int
    public var parityStatus: ParityStatus

    public init(
        prefixCacheHitRate: Double = 0,
        speculativeAcceptRate: Double = 0,
        speculativeAcceptRateNote: String? = nil,
        speedupVsSingleMac: Double = 1.0,
        draftDepth: Int = 2,
        parityStatus: ParityStatus = .pending
    ) {
        self.prefixCacheHitRate = prefixCacheHitRate
        self.speculativeAcceptRate = speculativeAcceptRate
        self.speedupVsSingleMac = speedupVsSingleMac
        self.draftDepth = min(max(draftDepth, 0), 4)
        self.parityStatus = parityStatus
    }
}

public struct InferenceRequest: Codable, Equatable, Sendable {
    public var prompt: String
    public var modelID: String
    public var maxTokens: Int
    public var deterministic: Bool
    public var enablePrefixReuse: Bool
    public var enableSpeculativeDraft: Bool

    public init(
        prompt: String,
        modelID: String = "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
        maxTokens: Int = 48,
        deterministic: Bool = true,
        enablePrefixReuse: Bool = true,
        enableSpeculativeDraft: Bool = true
    ) {
        self.prompt = prompt
        self.modelID = modelID
        self.maxTokens = maxTokens
        self.deterministic = deterministic
        self.enablePrefixReuse = enablePrefixReuse
        self.enableSpeculativeDraft = enableSpeculativeDraft
    }
}

public struct InferenceResult: Codable, Equatable, Sendable {
    public let modelID: String
    public let prompt: String
    public let generatedText: String
    public let promptTokens: Int
    public let cachedPrefixTokens: Int
    public let tokensGenerated: Int
    public let prefillTokPerSec: Double
    public let decodeTokPerSec: Double
    public let elapsedMs: Double
    public let draftDepthUsed: Int
    public let speculativeAccepted: Int
    public let speculativeProposed: Int
    public let rollbackCount: Int
    public let deviceName: String
    public let routedNodeID: String?
    public let usedRealMLX: Bool

    public var prefixCacheHitRate: Double {
        guard promptTokens > 0 else { return 0 }
        return min(max(Double(cachedPrefixTokens) / Double(promptTokens), 0), 1)
    }

    public var speculativeAcceptRate: Double {
        guard speculativeProposed > 0 else { return 0 }
        return min(max(Double(speculativeAccepted) / Double(speculativeProposed), 0), 1)
    }

    public init(
        modelID: String,
        prompt: String,
        generatedText: String,
        promptTokens: Int,
        cachedPrefixTokens: Int,
        tokensGenerated: Int,
        prefillTokPerSec: Double,
        decodeTokPerSec: Double,
        elapsedMs: Double,
        draftDepthUsed: Int,
        speculativeAccepted: Int,
        speculativeProposed: Int,
        rollbackCount: Int,
        deviceName: String,
        routedNodeID: String?,
        usedRealMLX: Bool
    ) {
        self.modelID = modelID
        self.prompt = prompt
        self.generatedText = generatedText
        self.promptTokens = promptTokens
        self.cachedPrefixTokens = cachedPrefixTokens
        self.tokensGenerated = tokensGenerated
        self.prefillTokPerSec = prefillTokPerSec
        self.decodeTokPerSec = decodeTokPerSec
        self.elapsedMs = elapsedMs
        self.draftDepthUsed = draftDepthUsed
        self.speculativeAccepted = speculativeAccepted
        self.speculativeProposed = speculativeProposed
        self.rollbackCount = rollbackCount
        self.deviceName = deviceName
        self.routedNodeID = routedNodeID
        self.usedRealMLX = usedRealMLX
    }
}

public struct ParityGateResult: Codable, Equatable, Sendable {
    public let passed: Bool
    public let modelID: String
    public let prompt: String
    public let singleNodeOutput: String
    public let swarmOutput: String
    public let singleNodeDecodeTokPerSec: Double
    public let swarmDecodeTokPerSec: Double
    public let speedupRatio: Double
    public let rollbackCount: Int
    public let summary: String
    public let checkedAt: Date

    public init(
        passed: Bool,
        modelID: String,
        prompt: String,
        singleNodeOutput: String,
        swarmOutput: String,
        singleNodeDecodeTokPerSec: Double,
        swarmDecodeTokPerSec: Double,
        speedupRatio: Double,
        rollbackCount: Int,
        summary: String,
        checkedAt: Date = Date()
    ) {
        self.passed = passed
        self.modelID = modelID
        self.prompt = prompt
        self.singleNodeOutput = singleNodeOutput
        self.swarmOutput = swarmOutput
        self.singleNodeDecodeTokPerSec = singleNodeDecodeTokPerSec
        self.swarmDecodeTokPerSec = swarmDecodeTokPerSec
        self.speedupRatio = speedupRatio
        self.rollbackCount = rollbackCount
        self.summary = summary
        self.checkedAt = checkedAt
    }
}
