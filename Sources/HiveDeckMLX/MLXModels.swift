import Foundation

public enum ModelHardwareTier: String, Codable, CaseIterable, Equatable, Sendable {
    case compact16GB = "16 GB+"
    case sweetSpot24GB = "24 GB Sweet Spot"
    case swarm64GB = "64 GB+ / Multi-Mac Swarm"

    public var subtitle: String {
        switch self {
        case .compact16GB:
            return "Fast everyday & coding models for 16 GB+ Apple Silicon Macs"
        case .sweetSpot24GB:
            return "16.5 GB safe GPU budget · 4-bit quantized KV cache default"
        case .swarm64GB:
            return "64 GB+ single Mac or 3×24 GB pooled swarm (~49.5 GB)"
        }
    }
}

public struct MLXModelDescriptor: Identifiable, Codable, Equatable, Sendable {
    public var id: String { modelID }
    public let modelID: String
    public let displayName: String
    public let quantization: String
    public let estimatedMemoryGB: Double
    public let supportsSpeculativeDraft: Bool
    public let tier: ModelHardwareTier
    public let tagline: String
    public let upstreamLicense: String
    public let licenseURL: String
    public let recommendedContextTokens: Int
    /// Estimated KV-cache bytes per token with 4-bit quantized KV cache.
    public let kvBytesPerToken4Bit: Int
    /// Estimated KV-cache bytes per token with FP16 KV cache.
    public let kvBytesPerTokenFP16: Int

    public init(
        modelID: String,
        displayName: String,
        quantization: String,
        estimatedMemoryGB: Double,
        supportsSpeculativeDraft: Bool = true,
        tier: ModelHardwareTier = .compact16GB,
        tagline: String = "",
        upstreamLicense: String = "Apache-2.0 (Hugging Face)",
        licenseURL: String = "https://huggingface.co",
        recommendedContextTokens: Int = 8192,
        kvBytesPerToken4Bit: Int = 32_768,
        kvBytesPerTokenFP16: Int = 131_072
    ) {
        self.modelID = modelID
        self.displayName = displayName
        self.quantization = quantization
        self.estimatedMemoryGB = estimatedMemoryGB
        self.supportsSpeculativeDraft = supportsSpeculativeDraft
        self.tier = tier
        self.tagline = tagline
        self.upstreamLicense = upstreamLicense
        self.licenseURL = licenseURL
        self.recommendedContextTokens = recommendedContextTokens
        self.kvBytesPerToken4Bit = kvBytesPerToken4Bit
        self.kvBytesPerTokenFP16 = kvBytesPerTokenFP16
    }

    public func estimatedKVCacheGB(contextTokens: Int, kvBits: Int? = 4) -> Double {
        let clampedTokens = max(512, contextTokens)
        let bytesPerTok = (kvBits == 4) ? kvBytesPerToken4Bit : kvBytesPerTokenFP16
        return Double(clampedTokens * bytesPerTok) / 1_073_741_824.0
    }

    /// Curated Late-2026 MLX Model Catalog with upstream licenses and KV-cache sizing.
    public static let curatedCatalog: [MLXModelDescriptor] = [
        // 16 GB+
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3.5-4B-MLX-4bit",
            displayName: "Qwen3.5 4B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 3.06,
            tier: .compact16GB,
            tagline: "Ultra-fast local assistant & draft speculator",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/Qwen3.5-4B-MLX-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 16_384,
            kvBytesPerTokenFP16: 65_536
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3.5-9B-MLX-4bit",
            displayName: "Qwen3.5 9B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 5.98,
            tier: .compact16GB,
            tagline: "Balanced 16 GB general & reasoning model",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/Qwen3.5-9B-MLX-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 24_576,
            kvBytesPerTokenFP16: 98_304
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen2.5-Coder-14B-Instruct-4bit",
            displayName: "Qwen2.5 Coder 14B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 8.32,
            tier: .compact16GB,
            tagline: "Dedicated code editing & patch review (16 GB+)",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/Qwen2.5-Coder-14B-Instruct-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 28_672,
            kvBytesPerTokenFP16: 114_688
        ),
        // 24 GB Sweet Spot (16.5 GB safe GPU budget)
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3.8-27B-4bit",
            displayName: "Qwen3.8 27B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 16.07,
            tier: .sweetSpot24GB,
            tagline: "Recommended overall · flagship 24 GB sweet spot",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/Qwen3.8-27B-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 32_768,
            kvBytesPerTokenFP16: 131_072
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/gemma-4-26b-a4b-it-4bit",
            displayName: "Gemma 4 26B-A4B · 4-bit",
            quantization: "4-bit MoE",
            estimatedMemoryGB: 15.37,
            tier: .sweetSpot24GB,
            tagline: "Fast MoE for RAG, long docs & web research",
            upstreamLicense: "Gemma Terms of Use",
            licenseURL: "https://huggingface.co/mlx-community/gemma-4-26b-a4b-it-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 28_672,
            kvBytesPerTokenFP16: 114_688
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/gpt-oss-20b-MXFP4-Q8",
            displayName: "gpt-oss 20B · MXFP4-Q8",
            quantization: "MXFP4-Q8 MoE",
            estimatedMemoryGB: 12.10,
            tier: .sweetSpot24GB,
            tagline: "Fast MoE for reasoning, tools & structured patches",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/gpt-oss-20b-MXFP4-Q8",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 24_576,
            kvBytesPerTokenFP16: 98_304
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit",
            displayName: "Qwen3 Coder 30B-A3B · 4-bit",
            quantization: "4-bit MoE",
            estimatedMemoryGB: 17.20,
            tier: .sweetSpot24GB,
            tagline: "Tight 24 GB w/ 4-bit KV · ideal on 32 GB+",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 28_672,
            kvBytesPerTokenFP16: 114_688
        ),
        // 64 GB+ / Multi-Mac Swarm (3x24 GB ~49.5 GB pooled)
        MLXModelDescriptor(
            modelID: "mlx-community/Llama-3.3-70B-Instruct-4bit",
            displayName: "Llama 3.3 70B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 39.71,
            tier: .swarm64GB,
            tagline: "High-capacity 70B · requires 64 GB+ or Multi-Mac Swarm",
            upstreamLicense: "Llama 3.3 Community License",
            licenseURL: "https://huggingface.co/mlx-community/Llama-3.3-70B-Instruct-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 49_152,
            kvBytesPerTokenFP16: 196_608
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3-Coder-Next-4bit",
            displayName: "Qwen3 Coder Next · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 44.86,
            tier: .swarm64GB,
            tagline: "Flagship coder · requires 64 GB+ or 3×24 GB Swarm",
            upstreamLicense: "Apache-2.0",
            licenseURL: "https://huggingface.co/mlx-community/Qwen3-Coder-Next-4bit",
            recommendedContextTokens: 8192,
            kvBytesPerToken4Bit: 49_152,
            kvBytesPerTokenFP16: 196_608
        )
    ]

    public static let defaultCatalog: [MLXModelDescriptor] = curatedCatalog

    public static func descriptor(for modelID: String) -> MLXModelDescriptor {
        if let found = curatedCatalog.first(where: { $0.modelID == modelID }) {
            return found
        }
        return MLXModelDescriptor(
            modelID: modelID,
            displayName: modelID.split(separator: "/").last.map(String.init) ?? modelID,
            quantization: "4-bit",
            estimatedMemoryGB: 4.0,
            tier: .compact16GB,
            tagline: "Custom Hugging Face MLX model",
            upstreamLicense: "Verify upstream Hugging Face license"
        )
    }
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

public struct InferenceTelemetrySnapshot: Codable, Equatable, Sendable {
    public var decodeTokPerSec: Double
    public var prefillTokPerSec: Double
    public var ttftMs: Double
    public var wiredVRAMPercent: Double
    public var kvCacheMB: Double
    public var contextTokensUsed: Int
    public var contextTokensLimit: Int
    public var kvBits: Int
    public var prefixCacheHitRate: Double

    public init(
        decodeTokPerSec: Double = 0,
        prefillTokPerSec: Double = 0,
        ttftMs: Double = 0,
        wiredVRAMPercent: Double = 0,
        kvCacheMB: Double = 0,
        contextTokensUsed: Int = 0,
        contextTokensLimit: Int = 8192,
        kvBits: Int = 4,
        prefixCacheHitRate: Double = 0
    ) {
        self.decodeTokPerSec = decodeTokPerSec
        self.prefillTokPerSec = prefillTokPerSec
        self.ttftMs = ttftMs
        self.wiredVRAMPercent = wiredVRAMPercent
        self.kvCacheMB = kvCacheMB
        self.contextTokensUsed = contextTokensUsed
        self.contextTokensLimit = contextTokensLimit
        self.kvBits = kvBits
        self.prefixCacheHitRate = prefixCacheHitRate
    }
}

public struct InferenceRequest: Codable, Equatable, Sendable {
    public var prompt: String
    public var modelID: String
    public var maxTokens: Int
    public var deterministic: Bool
    public var enablePrefixReuse: Bool
    public var enableSpeculativeDraft: Bool
    /// Default 4-bit QuantizedKVCache to protect Apple Silicon unified memory.
    public var kvBits: Int?
    public var maxContextTokens: Int
    /// Optional workspace prefix digest for persistent prompt/KV prefix caching.
    public var projectPrefixDigest: String?

    public init(
        prompt: String,
        modelID: String = "mlx-community/Qwen3.8-27B-4bit",
        maxTokens: Int = 256,
        deterministic: Bool = true,
        enablePrefixReuse: Bool = true,
        enableSpeculativeDraft: Bool = true,
        kvBits: Int? = 4,
        maxContextTokens: Int = 8192,
        projectPrefixDigest: String? = nil
    ) {
        self.prompt = prompt
        self.modelID = modelID
        self.maxTokens = maxTokens
        self.deterministic = deterministic
        self.enablePrefixReuse = enablePrefixReuse
        self.enableSpeculativeDraft = enableSpeculativeDraft
        self.kvBits = kvBits
        self.maxContextTokens = maxContextTokens
        self.projectPrefixDigest = projectPrefixDigest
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
    public let ttftMs: Double
    public let wiredVRAMPercent: Double
    public let kvCacheMB: Double
    public let draftDepthUsed: Int
    public let speculativeAccepted: Int
    public let speculativeProposed: Int
    public let rollbackCount: Int
    public let deviceName: String
    public let routedNodeID: String?
    public let usedRealMLX: Bool

    public var prefixCacheHitRate: Double {
        guard promptTokens > 0 else { return 0 }
        return min(1.0, Double(cachedPrefixTokens) / Double(promptTokens))
    }

    public var speculativeAcceptRate: Double {
        guard speculativeProposed > 0 else { return 0 }
        return min(1.0, Double(speculativeAccepted) / Double(speculativeProposed))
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
        ttftMs: Double = 0,
        wiredVRAMPercent: Double = 0,
        kvCacheMB: Double = 0,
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
        self.ttftMs = ttftMs
        self.wiredVRAMPercent = wiredVRAMPercent
        self.kvCacheMB = kvCacheMB
        self.draftDepthUsed = draftDepthUsed
        self.speculativeAccepted = speculativeAccepted
        self.speculativeProposed = speculativeProposed
        self.rollbackCount = rollbackCount
        self.deviceName = deviceName
        self.routedNodeID = routedNodeID
        self.usedRealMLX = usedRealMLX
    }
}

public enum InferenceStreamEvent: Sendable {
    case token(String, InferenceTelemetrySnapshot)
    case telemetry(InferenceTelemetrySnapshot)
    case completed(InferenceResult)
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
        summary: String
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
    }
}
