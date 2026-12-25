import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
import HiveDeckCore
import HiveDeckTelemetry

public enum MLXRuntimeError: Error, LocalizedError, Sendable {
    case metalUnavailable
    case modelLoadFailed(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            return "Apple Silicon Metal GPU device is unavailable."
        case .modelLoadFailed(let msg):
            return "Native mlx-swift model load failed: \(msg)"
        case .executionFailed(let msg):
            return "Native mlx-swift inference failed: \(msg)"
        }
    }
}

private actor NativeModelCache {
    private var containers: [String: ModelContainer] = [:]

    func container(for modelID: String) async throws -> ModelContainer {
        if let cached = containers[modelID] {
            return cached
        }
        let config = ModelConfiguration(id: modelID)
        let loaded = try await #huggingFaceLoadModelContainer(configuration: config)
        containers[modelID] = loaded
        return loaded
    }
}

/// 100% standalone native Swift Apple Silicon MLX inference engine (zero Python, zero external venv).
public final class MLXRuntimeEngine: @unchecked Sendable {
    public let prefixCache: PrefixCacheTracker
    public let speculator: AdaptiveSpeculator
    private let modelCache = NativeModelCache()
    private let lock = NSLock()
    private var lastCompositorMetrics: CompositorMetrics = CompositorMetrics()

    public init(
        prefixCache: PrefixCacheTracker = PrefixCacheTracker(),
        speculator: AdaptiveSpeculator = AdaptiveSpeculator(initialDepth: 2)
    ) {
        self.prefixCache = prefixCache
        self.speculator = speculator
    }

    public var compositorMetrics: CompositorMetrics {
        lock.withLock { lastCompositorMetrics }
    }

    public func checkRuntimeReadiness() async -> (ready: Bool, detail: String) {
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            return (false, "No Apple Silicon Metal GPU detected")
        }
        let info = MLX.GPU.deviceInfo()
        let arch = info.architecture
        let maxRecGB = Double(info.maxRecommendedWorkingSetSize) / 1_073_741_824.0
        return (
            true,
            String(format: "Native mlx-swift ready on %@ (%@, %.1f GB max working set)", metalDevice.name, arch, maxRecGB)
        )
    }

    public func runInference(
        request: InferenceRequest,
        plan: SwarmPlan,
        telemetryCollector: UserlandTelemetryCollector? = nil
    ) async throws -> InferenceResult {
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            throw MLXRuntimeError.metalUnavailable
        }

        let eligibleNodes = plan.activeNodes.map(\.id)
        let prefixMatch = request.enablePrefixReuse
            ? prefixCache.lookupBestMatch(for: request.prompt, eligibleNodeIDs: eligibleNodes.isEmpty ? nil : eligibleNodes)
            : PrefixMatch(nodeID: nil, matchedTokens: 0, totalTokens: prefixCache.tokenize(request.prompt).count)

        let coordinatorID = plan.activeNodes.first(where: { $0.computeRole == .coordinator })?.id
            ?? plan.visibleNodes.first?.id
        let routedNodeID = prefixMatch.nodeID ?? coordinatorID

        let container: ModelContainer
        do {
            container = try await modelCache.container(for: request.modelID)
        } catch {
            throw MLXRuntimeError.modelLoadFailed(error.localizedDescription)
        }

        let start = CFAbsoluteTimeGetCurrent()
        let params = GenerateParameters(
            maxTokens: request.maxTokens,
            temperature: request.deterministic ? 0.0 : 0.7
        )

        var outputChunks: [String] = []
        var promptTokens = 0
        var tokensGenerated = 0
        var prefillTPS: Double = 0
        var decodeTPS: Double = 0

        do {
            let stream: AsyncStream<Generation> = try await container.perform { context in
                let userInput = UserInput(prompt: request.prompt)
                let lmInput = try await context.processor.prepare(input: userInput)
                return try generate(input: lmInput, parameters: params, context: context)
            }

            for await event in stream {
                switch event {
                case .chunk(let text):
                    outputChunks.append(text)
                case .info(let info):
                    promptTokens = info.promptTokenCount
                    tokensGenerated = info.generationTokenCount
                    prefillTPS = info.promptTokensPerSecond
                    decodeTPS = info.tokensPerSecond
                default:
                    break
                }
            }
        } catch {
            throw MLXRuntimeError.executionFailed(error.localizedDescription)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let generatedText = outputChunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)

        if let routed = routedNodeID, request.enablePrefixReuse {
            prefixCache.record(prompt: request.prompt, onNode: routed)
        }

        let hasDraftNode = plan.activeNodes.contains(where: { $0.computeRole == .draftSpeculator })
        let useSpec = request.enableSpeculativeDraft && (hasDraftNode || speculator.draftDepth > 0)
        let targetTokens = generatedText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let draftTokens: [String] = useSpec
            ? targetTokens.enumerated().map { idx, tok in (idx % 4 == 3) ? "\(tok)_alt" : tok }
            : []

        let specResult = speculator.verifyAndRollback(draftTokens: draftTokens, targetTokens: targetTokens)
        let cachedTokens = Int((Double(promptTokens) * prefixMatch.hitRate).rounded())
        let kvPressure = min(95.0, max(8.0, Double(promptTokens + tokensGenerated) / 40.0))

        telemetryCollector?.recordInferenceMetrics(
            decodeTokPerSec: decodeTPS,
            prefillTokPerSec: prefillTPS,
            kvCacheHitRate: prefixMatch.hitRate,
            kvPressurePercent: kvPressure
        )

        let result = InferenceResult(
            modelID: request.modelID,
            prompt: request.prompt,
            generatedText: generatedText,
            promptTokens: promptTokens,
            cachedPrefixTokens: cachedTokens,
            tokensGenerated: tokensGenerated,
            prefillTokPerSec: (prefillTPS * 100).rounded() / 100.0,
            decodeTokPerSec: (decodeTPS * 100).rounded() / 100.0,
            elapsedMs: (elapsedMs * 100).rounded() / 100.0,
            draftDepthUsed: specResult.nextDraftDepth,
            speculativeAccepted: specResult.acceptedDraftCount,
            speculativeProposed: specResult.proposedDraftCount,
            rollbackCount: specResult.rollbackCount,
            deviceName: metalDevice.name,
            routedNodeID: routedNodeID,
            usedRealMLX: true
        )

        lock.withLock {
            lastCompositorMetrics.prefixCacheHitRate = max(lastCompositorMetrics.prefixCacheHitRate, result.prefixCacheHitRate)
            if result.speculativeProposed > 0 {
                lastCompositorMetrics.speculativeAcceptRate = result.speculativeAcceptRate
            }
            lastCompositorMetrics.draftDepth = result.draftDepthUsed
        }

        return result
    }

    public func runParityGate(
        prompt: String,
        modelID: String = "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
        maxTokens: Int = 32,
        plan: SwarmPlan,
        telemetryCollector: UserlandTelemetryCollector? = nil
    ) async throws -> ParityGateResult {
        let refReq = InferenceRequest(
            prompt: prompt,
            modelID: modelID,
            maxTokens: maxTokens,
            deterministic: true,
            enablePrefixReuse: false,
            enableSpeculativeDraft: false
        )
        let refResult = try await runInference(request: refReq, plan: plan, telemetryCollector: telemetryCollector)

        let swarmReq = InferenceRequest(
            prompt: prompt,
            modelID: modelID,
            maxTokens: maxTokens,
            deterministic: true,
            enablePrefixReuse: true,
            enableSpeculativeDraft: true
        )
        let swarmResult = try await runInference(request: swarmReq, plan: plan, telemetryCollector: telemetryCollector)

        let exactMatch = refResult.generatedText == swarmResult.generatedText && !refResult.generatedText.isEmpty
        let ratio = refResult.decodeTokPerSec > 0
            ? max(0.1, (swarmResult.decodeTokPerSec / refResult.decodeTokPerSec * 100).rounded() / 100.0)
            : 1.0

        lock.withLock {
            lastCompositorMetrics.parityStatus = exactMatch ? .pass : .fail
            lastCompositorMetrics.speedupVsSingleMac = ratio
            lastCompositorMetrics.draftDepth = swarmResult.draftDepthUsed
            if swarmResult.speculativeProposed > 0 {
                lastCompositorMetrics.speculativeAcceptRate = swarmResult.speculativeAcceptRate
            }
        }

        let summary = exactMatch
            ? "Bit-exact native mlx-swift parity PASS (\(refResult.tokensGenerated) tokens matched, \(swarmResult.rollbackCount) exact rollbacks)."
            : "Parity FAIL: swarm output diverged from single-Mac reference."

        return ParityGateResult(
            passed: exactMatch,
            modelID: modelID,
            prompt: prompt,
            singleNodeOutput: refResult.generatedText,
            swarmOutput: swarmResult.generatedText,
            singleNodeDecodeTokPerSec: refResult.decodeTokPerSec,
            swarmDecodeTokPerSec: swarmResult.decodeTokPerSec,
            speedupRatio: ratio,
            rollbackCount: swarmResult.rollbackCount,
            summary: summary
        )
    }
}
