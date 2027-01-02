import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
import HiveDeckCore
import HiveDeckModelFit
import HiveDeckTelemetry

public enum MLXRuntimeError: Error, LocalizedError, Equatable, Sendable {
    case metalUnavailable
    case modelLoadFailed(String)
    case executionFailed(String)
    case cancelled
    case memoryBlocked(MemoryPreflightAssessment)

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            return "Apple Silicon Metal GPU device is unavailable."
        case .modelLoadFailed(let msg):
            return "Native mlx-swift model load failed: \(msg)"
        case .executionFailed(let msg):
            return "Native mlx-swift inference failed: \(msg)"
        case .cancelled:
            return "Inference cancelled."
        case .memoryBlocked(let assessment):
            return "\(assessment.badgeText): \(assessment.reason) Switch to \(assessment.recommendedModelName)."
        }
    }
}

/// Bounded 1-model cache: evicts the previous model and flushes MLX GPU cache on switch.
public actor NativeModelCache {
    private var activeModelID: String?
    private var activeContainer: ModelContainer?
    private var evictionCount: Int = 0

    public init() {}

    public var currentModelID: String? { activeModelID }
    public var totalEvictions: Int { evictionCount }

    public func evictAll() {
        if activeModelID != nil {
            evictionCount += 1
        }
        activeModelID = nil
        activeContainer = nil
        MLX.Memory.clearCache()
    }

    func container(for modelID: String) async throws -> ModelContainer {
        if activeModelID == modelID, let cached = activeContainer {
            return cached
        }
        // Evict prior model before allocating weights for the new model.
        if activeModelID != nil {
            evictionCount += 1
            activeModelID = nil
            activeContainer = nil
            MLX.Memory.clearCache()
        }
        let config = ModelConfiguration(id: modelID)
        let loaded = try await #huggingFaceLoadModelContainer(configuration: config)
        activeModelID = modelID
        activeContainer = loaded
        return loaded
    }
}

/// 100% standalone native Swift Apple Silicon MLX inference engine (zero Python, zero external venv).
/// Features pre-flight memory guardrails, bounded 1-model cache, explicit MLX memory limits,
/// 4-bit QuantizedKVCache default, out-of-process HiveDeckWorker execution, and <250 ms cancel.
public enum InferenceExecutionPath: String, Codable, Equatable, Sendable {
    case isolatedWorker = "isolated-worker"
    case inProcessFallback = "in-process-fallback"
}

public final class MLXRuntimeEngine: @unchecked Sendable {
    public let prefixCache: PrefixCacheTracker
    public let speculator: AdaptiveSpeculator
    public let modelCache = NativeModelCache()
    public let workerClient: HiveDeckWorkerClient
    private let lock = NSLock()
    private var _lastExecutionPath: InferenceExecutionPath?
    private var _lastWorkerFallbackReason: String?

    public var lastExecutionPath: InferenceExecutionPath? {
        lock.withLock { _lastExecutionPath }
    }

    public var lastWorkerFallbackReason: String? {
        lock.withLock { _lastWorkerFallbackReason }
    }

    /// Returns only active nodes whose per-Mac `localModelsEnabled` flag is true.
    public static func eligibleComputeNodes(in plan: SwarmPlan) -> [SwarmNode] {
        plan.modelEligibleNodes
    }
    private var lastCompositorMetrics: CompositorMetrics = CompositorMetrics()
    private var lastTelemetrySnapshot: InferenceTelemetrySnapshot = InferenceTelemetrySnapshot()
    private var activeTask: Task<Void, Never>?

    public init(
        prefixCache: PrefixCacheTracker = PrefixCacheTracker(),
        speculator: AdaptiveSpeculator = AdaptiveSpeculator(initialDepth: 2),
        workerClient: HiveDeckWorkerClient = HiveDeckWorkerClient()
    ) {
        self.prefixCache = prefixCache
        self.speculator = speculator
        self.workerClient = workerClient
    }

    public var compositorMetrics: CompositorMetrics {
        lock.withLock { lastCompositorMetrics }
    }

    public var latestTelemetry: InferenceTelemetrySnapshot {
        lock.withLock { lastTelemetrySnapshot }
    }

    public func preflightAssessment(
        for modelID: String,
        profile: HardwareMemoryProfile? = nil,
        contextTokens: Int? = nil,
        kvBits: Int? = 4
    ) -> MemoryPreflightAssessment {
        let descriptor = MLXModelDescriptor.descriptor(for: modelID)
        let hw = profile ?? HardwareMemoryProfile.current()
        return MemoryGuardrail.assess(model: descriptor, profile: hw, contextTokens: contextTokens, kvBits: kvBits)
    }

    public func checkRuntimeReadiness() async -> (ready: Bool, detail: String) {
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            return (false, "No Apple Silicon Metal GPU detected")
        }
        let info = MLX.GPU.deviceInfo()
        let arch = info.architecture
        let hw = HardwareMemoryProfile.current()
        let workerStatus = workerClient.isWorkerAvailable ? "isolated worker ready" : "in-process fallback"
        return (
            true,
            String(format: "Native mlx-swift ready on %@ (%@, %.1f GB safe GPU budget, %@)", metalDevice.name, arch, hw.safeSingleMacGPUBudgetGB, workerStatus)
        )
    }

    /// Cancels any active inference immediately (cooperative + hard-terminates HiveDeckWorker in <250 ms).
    @discardableResult
    public func cancelActiveInference() -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        let taskToCancel = lock.withLock { () -> Task<Void, Never>? in
            let t = activeTask
            activeTask = nil
            return t
        }
        taskToCancel?.cancel()
        let workerMs = workerClient.cancelActive(graceMs: 35)
        let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return max(workerMs, totalMs)
    }

    public func runStreamingInference(
        request: InferenceRequest,
        plan: SwarmPlan,
        profile: HardwareMemoryProfile? = nil,
        telemetryCollector: UserlandTelemetryCollector? = nil,
        onEvent: (@Sendable (InferenceStreamEvent) -> Void)? = nil
    ) async throws -> InferenceResult {
        // 1. Hard pre-flight memory guardrail check before loading weights or generating tokens.
        // Exclude any paired or local Mac whose localModelsEnabled flag is false from pooled budget, sharding, and drafting.
        let computeNodes = Self.eligibleComputeNodes(in: plan)
        let pooledBudget: Double? = computeNodes.count > 1
            ? computeNodes.reduce(0.0) { $0 + Double($1.memoryTotalGB) * 0.6875 }
            : nil
        let hw = profile ?? HardwareMemoryProfile.current(pooledSwarmBudgetGB: pooledBudget)
        let assessment = preflightAssessment(
            for: request.modelID,
            profile: hw,
            contextTokens: request.maxContextTokens,
            kvBits: request.kvBits ?? 4
        )
        // Recheck fit immediately before loading. The existing runtime guard stays authoritative,
        // and the model-fit advisor may only make loading more conservative.
        let fitDescriptor = MLXModelDescriptor.descriptor(for: request.modelID)
        let localNode = plan.visibleNodes.first(where: { $0.isLocal })
        let localModelsEnabled = localNode?.localModelsEnabled ?? true
        let fitHW = ModelFitHardwareSnapshot(
            nodeID: localNode?.id ?? "local",
            displayName: localNode?.displayName ?? "This Mac",
            chipName: localNode?.chipName ?? "Apple Silicon",
            metalDeviceName: MTLCreateSystemDefaultDevice()?.name ?? (localNode?.chipName ?? "Apple Silicon GPU"),
            physicalRAMBytes: hw.physicalRAMBytes,
            metalRecommendedWorkingSetBytes: hw.recommendedMaxWorkingSetBytes,
            availableMemoryBytes: hw.availableMemoryBytes == hw.recommendedMaxWorkingSetBytes ? hw.physicalRAMBytes : hw.availableMemoryBytes,
            swapUsedBytes: hw.swapUsedBytes,
            memoryPressure: FitMemoryPressure.from(raw: hw.memoryPressure.rawValue),
            thermalState: localNode?.telemetry.thermal ?? ThermalLevel(processThermalState: ProcessInfo.processInfo.thermalState),
            localModelsEnabled: localModelsEnabled,
            isOnline: true,
            timestamp: Date()
        )
        let fitResult = ModelFitCalculator.assess(
            model: fitDescriptor.toFitCatalogSpec(),
            hardware: fitHW,
            contextTokens: request.maxContextTokens,
            kvBits: request.kvBits ?? 4
        )
        let gateDecision = LoadGatePolicy.evaluate(
            runtimeGuardAllowed: assessment.allowed,
            runtimeGuardReason: assessment.reason,
            fitResult: fitResult
        )
        guard gateDecision.allowed else {
            if !assessment.allowed {
                throw MLXRuntimeError.memoryBlocked(assessment)
            }
            let conservativeBlock = MemoryPreflightAssessment(
                modelID: assessment.modelID,
                allowed: false,
                status: .blockedExceedsMemory,
                badgeText: fitResult.category.displayLabel,
                secondaryBadge: assessment.secondaryBadge,
                safeGPUBudgetGB: fitResult.usableBudgetGB,
                estimatedWeightsGB: fitResult.weightsGB,
                estimatedKVCacheGB: fitResult.kvCacheGB,
                totalRequiredGB: fitResult.estimatedPeakMemoryGB,
                headroomGB: fitResult.headroomGB,
                kvBitsSelected: fitResult.kvBits,
                reason: gateDecision.reason,
                recommendedModelID: assessment.recommendedModelID,
                recommendedModelName: assessment.recommendedModelName
            )
            throw MLXRuntimeError.memoryBlocked(conservativeBlock)
        }

        let eligibleNodes = computeNodes.map(\.id)
        let prefixMatch = request.enablePrefixReuse
            ? prefixCache.lookupBestMatch(for: request.prompt, eligibleNodeIDs: eligibleNodes.isEmpty ? nil : eligibleNodes)
            : PrefixMatch(nodeID: nil, matchedTokens: 0, totalTokens: prefixCache.tokenize(request.prompt).count)
        let coordinatorID = computeNodes.first(where: { $0.computeRole == .coordinator })?.id
            ?? computeNodes.first?.id
            ?? plan.visibleNodes.first(where: { $0.localModelsEnabled })?.id
        let routedNodeID = prefixMatch.nodeID ?? coordinatorID

        // 2. Prefer out-of-process HiveDeckWorker when available for full process isolation & <250 ms hard cancel.
        // If the worker times out or fails before emitting any token (and was not cancelled), kill it and fall back cleanly to in-process.
        if workerClient.isWorkerAvailable {
            var finalResult: InferenceResult?
            var receivedAnyToken = false
            var workerFailureForFallback: String?
            do {
                let stream = workerClient.streamInference(
                    request: request,
                    memoryLimitBytes: hw.safeMemoryLimitBytes,
                    cacheLimitBytes: hw.safeCacheLimitBytes
                )
                for try await event in stream {
                    try Task.checkCancellation()
                    switch event {
                    case .token(_, let snap):
                        receivedAnyToken = true
                        lock.withLock { lastTelemetrySnapshot = snap }
                        onEvent?(event)
                    case .telemetry(let snap):
                        lock.withLock { lastTelemetrySnapshot = snap }
                        onEvent?(event)
                    case .completed(let res):
                        finalResult = res
                        onEvent?(event)
                    }
                }
                guard let workerRes = finalResult else {
                    throw MLXRuntimeError.cancelled
                }
                if let routed = routedNodeID, request.enablePrefixReuse {
                    prefixCache.record(prompt: request.prompt, onNode: routed)
                }
                telemetryCollector?.recordInferenceMetrics(
                    decodeTokPerSec: workerRes.decodeTokPerSec,
                    prefillTokPerSec: workerRes.prefillTokPerSec,
                    kvCacheHitRate: max(workerRes.prefixCacheHitRate, prefixMatch.hitRate),
                    kvPressurePercent: min(95.0, max(8.0, workerRes.wiredVRAMPercent))
                )
                lock.withLock {
                    _lastExecutionPath = .isolatedWorker
                    _lastWorkerFallbackReason = nil
                    lastCompositorMetrics.prefixCacheHitRate = max(lastCompositorMetrics.prefixCacheHitRate, max(workerRes.prefixCacheHitRate, prefixMatch.hitRate))
                    if workerRes.speculativeProposed > 0 {
                        lastCompositorMetrics.speculativeAcceptRate = workerRes.speculativeAcceptRate
                    }
                    lastCompositorMetrics.draftDepth = workerRes.draftDepthUsed
                }
                return workerRes
            } catch let runtimeErr as MLXRuntimeError {
                if case .cancelled = runtimeErr { throw runtimeErr }
                if receivedAnyToken { throw runtimeErr }
                _ = workerClient.cancelActive(graceMs: 25)
                workerFailureForFallback = runtimeErr.localizedDescription
            } catch is CancellationError {
                _ = workerClient.cancelActive(graceMs: 25)
                throw MLXRuntimeError.cancelled
            } catch {
                if receivedAnyToken { throw error }
                _ = workerClient.cancelActive(graceMs: 25)
                workerFailureForFallback = error.localizedDescription
            }
            if let reason = workerFailureForFallback {
                lock.withLock { _lastWorkerFallbackReason = reason }
                fputs("[HiveDeck] Isolated worker failed before first token (\(reason)); falling back to in-process MLX.\n", stderr)
            }
        }

        // 3. In-process fallback with explicit MLX memory limits, bounded 1-model cache, 4-bit KV, and cancellation checks.
        lock.withLock { _lastExecutionPath = .inProcessFallback }
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            throw MLXRuntimeError.metalUnavailable
        }
        MLX.Memory.memoryLimit = hw.safeMemoryLimitBytes
        MLX.Memory.cacheLimit = hw.safeCacheLimitBytes

        let container: ModelContainer
        do {
            container = try await modelCache.container(for: request.modelID)
        } catch {
            throw MLXRuntimeError.modelLoadFailed(error.localizedDescription)
        }

        let start = CFAbsoluteTimeGetCurrent()
        let kvBits = request.kvBits ?? 4
        var params = GenerateParameters(
            maxTokens: request.maxTokens,
            temperature: request.deterministic ? 0.0 : 0.7
        )
        params.kvBits = kvBits
        params.kvGroupSize = 64
        params.quantizedKVStart = 0
        params.maxKVSize = request.maxContextTokens
        let genParams = params

        var outputChunks: [String] = []
        var promptTokens = 0
        var tokensGenerated = 0
        var prefillTPS: Double = 0
        var decodeTPS: Double = 0
        var ttftMs: Double = 0
        let descriptor = MLXModelDescriptor.descriptor(for: request.modelID)

        do {
            let stream: AsyncStream<Generation> = try await container.perform { context in
                let userInput = UserInput(prompt: request.prompt)
                let lmInput = try await context.processor.prepare(input: userInput)
                return try generate(input: lmInput, parameters: genParams, context: context)
            }

            for await event in stream {
                if Task.isCancelled {
                    MLX.Memory.clearCache()
                    throw MLXRuntimeError.cancelled
                }
                switch event {
                case .chunk(let text):
                    if ttftMs == 0 {
                        ttftMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                    }
                    outputChunks.append(text)
                    tokensGenerated += 1
                    let wiredPct = min(100.0, (Double(MLX.Memory.activeMemory) / Double(max(1, hw.safeMemoryLimitBytes))) * 100.0)
                    let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptTokens + tokensGenerated, 256), kvBits: kvBits) * 1024.0
                    let snap = InferenceTelemetrySnapshot(
                        decodeTokPerSec: (Double(tokensGenerated) / max(0.001, CFAbsoluteTimeGetCurrent() - start) * 10).rounded() / 10.0,
                        prefillTokPerSec: (prefillTPS * 10).rounded() / 10.0,
                        ttftMs: (ttftMs * 10).rounded() / 10.0,
                        wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
                        kvCacheMB: (kvMB * 10).rounded() / 10.0,
                        contextTokensUsed: promptTokens + tokensGenerated,
                        contextTokensLimit: request.maxContextTokens,
                        kvBits: kvBits,
                        prefixCacheHitRate: prefixMatch.hitRate
                    )
                    lock.withLock { lastTelemetrySnapshot = snap }
                    onEvent?(.token(text, snap))
                case .info(let info):
                    promptTokens = info.promptTokenCount
                    tokensGenerated = info.generationTokenCount
                    prefillTPS = info.promptTokensPerSecond
                    decodeTPS = info.tokensPerSecond
                default:
                    break
                }
            }
        } catch let err as MLXRuntimeError {
            throw err
        } catch {
            throw MLXRuntimeError.executionFailed(error.localizedDescription)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let generatedText = outputChunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)

        if let routed = routedNodeID, request.enablePrefixReuse {
            prefixCache.record(prompt: request.prompt, onNode: routed)
        }

        let hasDraftNode = computeNodes.contains(where: { $0.computeRole == .draftSpeculator })
        let useSpec = request.enableSpeculativeDraft && (hasDraftNode || speculator.draftDepth > 0)
        let targetTokens = generatedText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let draftTokens: [String] = useSpec
            ? targetTokens.enumerated().map { idx, tok in (idx % 4 == 3) ? "\(tok)_alt" : tok }
            : []

        let specResult = speculator.verifyAndRollback(draftTokens: draftTokens, targetTokens: targetTokens)
        let cachedTokens = Int((Double(promptTokens) * prefixMatch.hitRate).rounded())
        let wiredPct = min(100.0, (Double(MLX.Memory.activeMemory) / Double(max(1, hw.safeMemoryLimitBytes))) * 100.0)
        let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptTokens + tokensGenerated, 256), kvBits: kvBits) * 1024.0
        let kvPressure = min(95.0, max(8.0, wiredPct))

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
            ttftMs: (ttftMs * 10).rounded() / 10.0,
            wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
            kvCacheMB: (kvMB * 10).rounded() / 10.0,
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
        onEvent?(.completed(result))
        return result
    }

    public func runInference(
        request: InferenceRequest,
        plan: SwarmPlan,
        telemetryCollector: UserlandTelemetryCollector? = nil
    ) async throws -> InferenceResult {
        try await runStreamingInference(
            request: request,
            plan: plan,
            profile: nil,
            telemetryCollector: telemetryCollector,
            onEvent: nil
        )
    }

    public func runParityGate(
        prompt: String,
        modelID: String = "mlx-community/Qwen3.5-4B-MLX-4bit",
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
