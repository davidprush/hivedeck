import Foundation
import HiveDeckModelFit

public enum ModelAdvisorTier: String, Codable, CaseIterable, Equatable, Sendable {
    case compact16GB = "16 GB+ Macs"
    case sweetSpot24GB = "24 GB Sweet Spot"
    case swarm64GB = "64 GB+ / Multi-Mac Swarm"

    public var subtitle: String {
        switch self {
        case .compact16GB:
            return "Fast single-Mac local models & speculative drafters"
        case .sweetSpot24GB:
            return "Live Metal safe GPU budget · adaptive 8-bit → 4-bit KV cache"
        case .swarm64GB:
            return "Pooled multi-Mac swarm or 64 GB+ unified RAM · hard-blocked solo on 24 GB"
        }
    }
}

public struct MLXModelDescriptor: Codable, Equatable, Identifiable, Sendable {
    public var id: String { modelID }
    public let modelID: String
    public let displayName: String
    public let quantization: String
    public let estimatedMemoryGB: Double
    public let tier: ModelAdvisorTier
    public let tagline: String
    public let bestFor: String
    public let roleTag: String
    public let estimatedTokPerSecSingle: String
    public let estimatedTokPerSecSwarm: String?
    public let upstreamLicense: String
    public let isCustomLicense: Bool
    public let recommendedContextTokens: Int
    public let maxContextTokens: Int
    public let isRecommended24GB: Bool
    public let isMoE: Bool
    public let kvBytesPerTokenFP16: Double
    public let defaultDrafterID: String?
    public let weightsBytes: UInt64?
    public let downloadBytes: UInt64?
    public let layerCount: Int?
    public let kvHeads: Int?
    public let headDimension: Int?
    public let totalParametersBillions: Double?
    public let activeParametersBillions: Double?
    public let supportedMLXArchitecture: Bool

    public init(
        modelID: String,
        displayName: String,
        quantization: String,
        estimatedMemoryGB: Double,
        tier: ModelAdvisorTier = .compact16GB,
        tagline: String = "",
        bestFor: String = "",
        roleTag: String = "",
        estimatedTokPerSecSingle: String = "30–50 tok/s",
        estimatedTokPerSecSwarm: String? = nil,
        upstreamLicense: String = "Apache-2.0",
        isCustomLicense: Bool = false,
        recommendedContextTokens: Int = 8192,
        maxContextTokens: Int = 32768,
        isRecommended24GB: Bool = false,
        isMoE: Bool = false,
        kvBytesPerTokenFP16: Double = 65536,
        defaultDrafterID: String? = nil,
        weightsBytes: UInt64? = nil,
        downloadBytes: UInt64? = nil,
        layerCount: Int? = nil,
        kvHeads: Int? = nil,
        headDimension: Int? = nil,
        totalParametersBillions: Double? = nil,
        activeParametersBillions: Double? = nil,
        supportedMLXArchitecture: Bool = true
    ) {
        self.modelID = modelID
        self.displayName = displayName
        self.quantization = quantization
        self.estimatedMemoryGB = estimatedMemoryGB
        self.tier = tier
        self.tagline = tagline
        self.bestFor = bestFor.isEmpty ? tagline : bestFor
        self.roleTag = roleTag
        self.estimatedTokPerSecSingle = estimatedTokPerSecSingle
        self.estimatedTokPerSecSwarm = estimatedTokPerSecSwarm
        self.upstreamLicense = upstreamLicense
        self.isCustomLicense = isCustomLicense
        self.recommendedContextTokens = recommendedContextTokens
        self.maxContextTokens = maxContextTokens
        self.isRecommended24GB = isRecommended24GB
        self.isMoE = isMoE
        self.kvBytesPerTokenFP16 = kvBytesPerTokenFP16
        self.defaultDrafterID = defaultDrafterID
        self.weightsBytes = weightsBytes
        self.downloadBytes = downloadBytes
        self.layerCount = layerCount
        self.kvHeads = kvHeads
        self.headDimension = headDimension
        self.totalParametersBillions = totalParametersBillions
        self.activeParametersBillions = activeParametersBillions
        self.supportedMLXArchitecture = supportedMLXArchitecture
    }

    /// Converts this catalog entry to a pure, UI-independent ModelFitCatalogSpec.
    public func toFitCatalogSpec() -> ModelFitCatalogSpec {
        let range = Self.parseTokPerSecRange(estimatedTokPerSecSingle)
        let inferredParams = Self.inferParameterCounts(from: displayName, isMoE: isMoE)
        return ModelFitCatalogSpec(
            modelID: modelID,
            displayName: displayName,
            quantization: quantization,
            estimatedMemoryGB: estimatedMemoryGB,
            weightsBytes: weightsBytes,
            downloadBytes: downloadBytes,
            layerCount: layerCount,
            kvHeads: kvHeads,
            headDimension: headDimension,
            totalParametersBillions: totalParametersBillions ?? inferredParams.total,
            activeParametersBillions: activeParametersBillions ?? inferredParams.active,
            supportedMLXArchitecture: supportedMLXArchitecture,
            isMoE: isMoE,
            kvBytesPerTokenFP16: kvBytesPerTokenFP16,
            recommendedContextTokens: recommendedContextTokens,
            maxContextTokens: maxContextTokens,
            fallbackMinTokPerSec: range?.0,
            fallbackMaxTokPerSec: range?.1
        )
    }

    private static func parseTokPerSecRange(_ raw: String) -> (Double, Double)? {
        let cleaned = raw.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        let parts = cleaned.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).filter { !$0.isEmpty }
        let nums = parts.compactMap(Double.init)
        guard let first = nums.first else { return nil }
        if nums.count >= 2 { return (min(first, nums[1]), max(first, nums[1])) }
        return (first * 0.85, first * 1.15)
    }

    private static func inferParameterCounts(from name: String, isMoE: Bool) -> (total: Double?, active: Double?) {
        let upper = name.uppercased()
        // Match e.g. "26B-A4B", "30B-A3B", "35B-A3B", "27B", "70B", "4B"
        var total: Double? = nil
        var active: Double? = nil
        let tokens = upper.components(separatedBy: CharacterSet.alphanumerics.inverted)
        for tok in tokens {
            if tok.hasPrefix("A"), tok.hasSuffix("B"), let v = Double(tok.dropFirst().dropLast()) {
                active = v
            } else if tok.hasSuffix("B"), let v = Double(tok.dropLast()) {
                total = v
            }
        }
        if isMoE && active == nil, let t = total {
            active = max(3.0, t * 0.15)
        }
        return (total, active ?? total)
    }

    /// Estimated KV-cache footprint in GB for a given context length and KV quantization (nil = FP16, 8 = 8-bit, 4 = 4-bit).
    public func estimatedKVCacheGB(contextTokens: Int, kvBits: Int? = 4) -> Double {
        let bits = Double(kvBits ?? 16)
        let ratio = max(0.25, bits / 16.0)
        let bytes = Double(max(contextTokens, 512)) * kvBytesPerTokenFP16 * ratio
        return bytes / 1_073_741_824.0
    }

    public var contextCeilingLabel: String {
        "\(maxContextTokens / 1024)K ctx"
    }

    public static let defaultModelID = "mlx-community/Qwen3.8-27B-4bit"
    public static let defaultDrafterModelID = "mlx-community/Qwen3.5-4B-MLX-4bit"

    /// Curated Dec 2026 Apple Silicon MLX Model Catalog with verified Hugging Face IDs and upstream licenses.
    public static let curatedCatalog: [MLXModelDescriptor] = [
        // 16 GB+ Macs
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            displayName: "Qwen2.5 0.5B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 0.27,
            tier: .compact16GB,
            tagline: "Ultra-lightweight 0.5B Qwen model for instant local chat & verification",
            bestFor: "Instant local chat, quick smoke tests & lightweight drafting",
            roleTag: "Ultra-light",
            estimatedTokPerSecSingle: "240–337 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 32768,
            kvBytesPerTokenFP16: 12288
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3.5-4B-MLX-4bit",
            displayName: "Qwen3.5 4B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 3.06,
            tier: .compact16GB,
            tagline: "Ultra-fast speculative drafter & instant local triage",
            bestFor: "Speculative Drafter, instant triage & low-power battery use",
            roleTag: "Draft & Fast",
            estimatedTokPerSecSingle: "115–150 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 32768,
            kvBytesPerTokenFP16: 36864
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3.5-9B-MLX-4bit",
            displayName: "Qwen3.5 9B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 5.98,
            tier: .compact16GB,
            tagline: "Balanced 16 GB daily driver for coding & summaries",
            bestFor: "Everyday coding, summaries & fast local chat on 16 GB Macs",
            roleTag: "Balanced 16 GB",
            estimatedTokPerSecSingle: "75–105 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 32768,
            kvBytesPerTokenFP16: 49152
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen2.5-Coder-14B-Instruct-4bit",
            displayName: "Qwen2.5-Coder 14B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 8.32,
            tier: .compact16GB,
            tagline: "Dedicated Swift/Python coding model for 16 GB+ Macs",
            bestFor: "Focused single-file refactoring & Swift/Python coding",
            roleTag: "16 GB Coder",
            estimatedTokPerSecSingle: "48–68 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 32768,
            kvBytesPerTokenFP16: 65536
        ),

        // 24 GB Sweet Spot
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3.8-27B-4bit",
            displayName: "Qwen3.8 27B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 16.07,
            tier: .sweetSpot24GB,
            tagline: "Recommended overall — flagship dense 24 GB reasoning & coding",
            bestFor: "Overall Reasoning, Coding & Vision — #1 dense 24 GB sweet spot",
            roleTag: "Flagship 24 GB",
            estimatedTokPerSecSingle: "22–34 tok/s",
            estimatedTokPerSecSwarm: "48 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 32768,
            isRecommended24GB: true,
            kvBytesPerTokenFP16: 81920,
            defaultDrafterID: "mlx-community/Qwen3.5-4B-MLX-4bit"
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/gpt-oss-20b-MXFP4-Q8",
            displayName: "gpt-oss 20B · MXFP4-Q8",
            quantization: "MXFP4-Q8",
            estimatedMemoryGB: 12.10,
            tier: .sweetSpot24GB,
            tagline: "Fast MoE for structured tool calling & directory diff patches",
            bestFor: "Structured Tool Calling, directory diff edits & fast reasoning MoE",
            roleTag: "Tools & Patches",
            estimatedTokPerSecSingle: "55–75 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 32768,
            isMoE: true,
            kvBytesPerTokenFP16: 57344
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/gemma-4-26b-a4b-it-4bit",
            displayName: "Gemma 4 26B-A4B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 15.37,
            tier: .sweetSpot24GB,
            tagline: "Fast 4B-active MoE for long-document RAG & web research",
            bestFor: "Long-Document RAG & Web Research (4B active MoE)",
            roleTag: "RAG & Research",
            estimatedTokPerSecSingle: "60–85 tok/s",
            upstreamLicense: "Gemma Terms",
            isCustomLicense: true,
            recommendedContextTokens: 16384,
            maxContextTokens: 65536,
            isMoE: true,
            kvBytesPerTokenFP16: 65536
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit",
            displayName: "Qwen3-Coder 30B-A3B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 17.20,
            tier: .sweetSpot24GB,
            tagline: "Tight 24 GB w/ 4-bit KV · ideal on 32 GB+ or 2-Mac Swarm",
            bestFor: "Repository-scale coding MoE (3B active params)",
            roleTag: "Tight 24 GB / 32 GB+",
            estimatedTokPerSecSingle: "65–90 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 8192,
            maxContextTokens: 65536,
            isMoE: true,
            kvBytesPerTokenFP16: 65536
        ),

        // 64 GB+ / Multi-Mac Swarm
        MLXModelDescriptor(
            modelID: "mlx-community/Qwen4-35B-A3B-OptiQ-4bit",
            displayName: "Qwen4 35B-A3B · OptiQ 4-bit",
            quantization: "OptiQ 4-bit",
            estimatedMemoryGB: 19.80,
            tier: .swarm64GB,
            tagline: "Ultra-fast Dec 2026 MoE Vision + Reasoning across 2–3 Macs",
            bestFor: "Ultra-Fast Multi-Mac Swarm Daily Driver (3B active MoE)",
            roleTag: "NEW Dec 2026",
            estimatedTokPerSecSingle: "70–95 tok/s (Swarm)",
            estimatedTokPerSecSwarm: "70–95 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 16384,
            maxContextTokens: 65536,
            isMoE: true,
            kvBytesPerTokenFP16: 73728,
            defaultDrafterID: "mlx-community/Qwen3.5-4B-MLX-4bit"
        ),
        MLXModelDescriptor(
            modelID: "nightmedia/Qwen3-Coder-Next-mxfp4-mlx",
            displayName: "Qwen3 Coder Next · MXFP4",
            quantization: "MXFP4",
            estimatedMemoryGB: 44.86,
            tier: .swarm64GB,
            tagline: "Flagship full-repo refactoring & architecture across 3×24 GB Swarm",
            bestFor: "Full-Repo Refactoring & Architecture across 3×24 GB Swarm",
            roleTag: "Flagship Swarm Coder",
            estimatedTokPerSecSingle: "28–42 tok/s (Swarm)",
            estimatedTokPerSecSwarm: "28–42 tok/s",
            upstreamLicense: "Apache-2.0",
            recommendedContextTokens: 16384,
            maxContextTokens: 65536,
            isMoE: true,
            kvBytesPerTokenFP16: 98304,
            defaultDrafterID: "mlx-community/Qwen3.5-4B-MLX-4bit"
        ),
        MLXModelDescriptor(
            modelID: "mlx-community/Llama-3.3-70B-Instruct-4bit",
            displayName: "Llama 3.3 70B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 39.71,
            tier: .swarm64GB,
            tagline: "Dense 70B reasoning model for 64 GB+ Macs or 3-Mac Swarm",
            bestFor: "Deep long-form synthesis & enterprise reasoning across 3-Mac Swarm",
            roleTag: "70B Swarm",
            estimatedTokPerSecSingle: "20–32 tok/s (Swarm)",
            estimatedTokPerSecSwarm: "20–32 tok/s",
            upstreamLicense: "Llama 3.3 Community License",
            isCustomLicense: true,
            recommendedContextTokens: 8192,
            maxContextTokens: 65536,
            kvBytesPerTokenFP16: 131072
        ),
    ]

    /// Legacy alias retained for source compatibility.
    public static let defaultCatalog: [MLXModelDescriptor] = curatedCatalog

    public static func descriptor(for modelID: String, huggingFaceCacheRoot: URL? = nil) -> MLXModelDescriptor {
        if let exact = curatedCatalog.first(where: { $0.modelID == modelID }) {
            return exact
        }
        // Map legacy Qwen3-Coder-Next-4bit ID smoothly to verified nightmedia/Qwen3-Coder-Next-mxfp4-mlx
        if modelID == "mlx-community/Qwen3-Coder-Next-4bit",
           let verified = curatedCatalog.first(where: { $0.modelID == "nightmedia/Qwen3-Coder-Next-mxfp4-mlx" }) {
            return verified
        }
        if let onDisk = resolveOnDiskDescriptor(for: modelID, huggingFaceCacheRoot: huggingFaceCacheRoot) {
            return onDisk
        }
        return MLXModelDescriptor(
            modelID: modelID,
            displayName: modelID.split(separator: "/").last.map(String.init) ?? modelID,
            quantization: "4-bit",
            estimatedMemoryGB: 4.0,
            tier: .compact16GB,
            tagline: "Custom Hugging Face MLX model",
            bestFor: "Custom Hugging Face MLX model",
            roleTag: "Custom",
            upstreamLicense: "Verify upstream Hugging Face license",
            isCustomLicense: true
        )
    }

    /// Inspects an uncatalogued model's cached on-disk safetensors weights and config.json
    /// under the Hugging Face hub cache so fit & speed predictions reflect real sizes.
    public static func resolveOnDiskDescriptor(for modelID: String, huggingFaceCacheRoot: URL? = nil) -> MLXModelDescriptor? {
        let fm = FileManager.default
        let hubRoot: URL
        if let explicit = huggingFaceCacheRoot {
            hubRoot = explicit
        } else if let hfHome = ProcessInfo.processInfo.environment["HF_HOME"], !hfHome.isEmpty {
            hubRoot = URL(fileURLWithPath: hfHome, isDirectory: true).appendingPathComponent("hub", isDirectory: true)
        } else {
            hubRoot = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
        }

        let cacheFolderName = "models--" + modelID.replacingOccurrences(of: "/", with: "--")
        let snapshotsDir = hubRoot
            .appendingPathComponent(cacheFolderName, isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
        guard let snapshots = try? fm.contentsOfDirectory(
            at: snapshotsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), !snapshots.isEmpty else {
            return nil
        }

        let snapshotDir = snapshots.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }.first ?? snapshots[0]

        guard let files = try? fm.contentsOfDirectory(
            at: snapshotDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var weightBytes: Int64 = 0
        for file in files where file.pathExtension == "safetensors" {
            let resolved = file.resolvingSymlinksInPath()
            if let attrs = try? fm.attributesOfItem(atPath: resolved.path),
               let size = attrs[.size] as? NSNumber {
                weightBytes += size.int64Value
            }
        }
        guard weightBytes > 0 else { return nil }

        let weightsGB = max(0.05, (Double(weightBytes) / 1_073_741_824.0 * 100.0).rounded() / 100.0)
        var quantLabel = "4-bit"
        var maxCtx = 32768
        var kvBytesPerTokenFP16 = 65536.0
        var isMoE = false

        let configURL = snapshotDir.appendingPathComponent("config.json").resolvingSymlinksInPath()
        if let data = try? Data(contentsOf: configURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let quant = json["quantization"] as? [String: Any], let bits = quant["bits"] as? Int {
                quantLabel = "\(bits)-bit"
            } else if modelID.lowercased().contains("8bit") {
                quantLabel = "8-bit"
            }
            if let maxPos = json["max_position_embeddings"] as? Int, maxPos >= 2048 {
                maxCtx = maxPos
            }
            if let experts = json["num_local_experts"] as? Int, experts > 1 {
                isMoE = true
            }
            let layers = (json["num_hidden_layers"] as? Int) ?? 0
            let kvHeads = (json["num_key_value_heads"] as? Int) ?? (json["num_attention_heads"] as? Int) ?? 0
            let hidden = (json["hidden_size"] as? Int) ?? 0
            let attnHeads = (json["num_attention_heads"] as? Int) ?? 0
            let headDim = (json["head_dim"] as? Int) ?? (attnHeads > 0 ? hidden / attnHeads : 0)
            if layers > 0 && kvHeads > 0 && headDim > 0 {
                kvBytesPerTokenFP16 = Double(layers * kvHeads * headDim * 4)
            }
        }

        let tier: ModelAdvisorTier = weightsGB <= 10.0 ? .compact16GB : (weightsGB <= 20.0 ? .sweetSpot24GB : .swarm64GB)
        let recCtx = min(8192, maxCtx)
        return MLXModelDescriptor(
            modelID: modelID,
            displayName: modelID.split(separator: "/").last.map(String.init) ?? modelID,
            quantization: quantLabel,
            estimatedMemoryGB: weightsGB,
            tier: tier,
            tagline: "Cached Hugging Face MLX model (sized from on-disk weights)",
            bestFor: "Custom cached MLX model",
            roleTag: "Cached",
            upstreamLicense: "Verify upstream Hugging Face license",
            isCustomLicense: true,
            recommendedContextTokens: recCtx,
            maxContextTokens: maxCtx,
            isMoE: isMoE,
            kvBytesPerTokenFP16: kvBytesPerTokenFP16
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
    /// Explicit KV quantization override (nil = Adaptive 8-bit -> 4-bit controller).
    public var kvBits: Int?
    public var maxContextTokens: Int
    /// Optional workspace prefix digest for persistent prompt/KV prefix caching.
    public var projectPrefixDigest: String?
    /// Optional speculative drafter model ID (e.g. mlx-community/Qwen3.5-4B-MLX-4bit).
    public var drafterModelID: String?
    /// Adaptive 8-bit -> 4-bit KV stepping toggle.
    public var adaptiveKVEnabled: Bool

    public init(
        prompt: String,
        modelID: String = MLXModelDescriptor.defaultModelID,
        maxTokens: Int = 256,
        deterministic: Bool = true,
        enablePrefixReuse: Bool = true,
        enableSpeculativeDraft: Bool = true,
        kvBits: Int? = nil,
        maxContextTokens: Int = 8192,
        projectPrefixDigest: String? = nil,
        drafterModelID: String? = nil,
        adaptiveKVEnabled: Bool = true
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
        self.drafterModelID = drafterModelID
        self.adaptiveKVEnabled = adaptiveKVEnabled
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
    public let kvBitsUsed: Int
    public let draftDepthUsed: Int
    public let speculativeAccepted: Int
    public let speculativeProposed: Int
    public let rollbackCount: Int
    public let verifierForwardPasses: Int
    public let trimmedCacheTokens: Int
    public let deviceName: String
    public let routedNodeID: String?
    public let usedRealMLX: Bool
    public let queueMs: Double?
    public let loadMs: Double?
    public let contextLimitTokens: Int?
    public let truncatedTokens: Int?

    public var prefixCacheHit: Bool { cachedPrefixTokens > 0 }
    public var reusedPrefixTokens: Int { cachedPrefixTokens }
    public var acceptanceRate: Double { speculativeAcceptRate }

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
        kvBitsUsed: Int = 4,
        draftDepthUsed: Int,
        speculativeAccepted: Int,
        speculativeProposed: Int,
        rollbackCount: Int,
        verifierForwardPasses: Int = 0,
        trimmedCacheTokens: Int = 0,
        deviceName: String,
        routedNodeID: String?,
        usedRealMLX: Bool,
        queueMs: Double? = nil,
        loadMs: Double? = nil,
        contextLimitTokens: Int? = nil,
        truncatedTokens: Int? = nil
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
        self.kvBitsUsed = kvBitsUsed
        self.draftDepthUsed = draftDepthUsed
        self.speculativeAccepted = speculativeAccepted
        self.speculativeProposed = speculativeProposed
        self.rollbackCount = rollbackCount
        self.verifierForwardPasses = verifierForwardPasses
        self.trimmedCacheTokens = trimmedCacheTokens
        self.deviceName = deviceName
        self.routedNodeID = routedNodeID
        self.usedRealMLX = usedRealMLX
        self.queueMs = queueMs
        self.loadMs = loadMs
        self.contextLimitTokens = contextLimitTokens
        self.truncatedTokens = truncatedTokens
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
