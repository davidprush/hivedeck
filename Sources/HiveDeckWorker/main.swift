import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
import HiveDeckMLX

/// Isolated out-of-process Apple Silicon MLX inference worker binary (HiveDeck.app/Contents/MacOS/HiveDeckWorker).
/// Supports:
/// - Bounded 1-model cache (evicts prior model + MLX.Memory.clearCache() on switch)
/// - Explicit MLX.Memory.memoryLimit & MLX.Memory.cacheLimit enforcement
/// - Adaptive 8-bit -> 4-bit KV cache stepping via AdaptiveKVController
/// - Live RotatingKVCache radix prefix reuse via PrefixCacheTracker
/// - Real draft-model speculative decoding / MTP verification with exact single-Mac parity rollback
/// - Real token-by-token streaming + TTFT/tok-s/wired VRAM/KV telemetry
/// - Cooperative cancel + safe SIGKILL termination (<250 ms)
/// - --stub & --stub-stall-ms <N> modes for deterministic unit/integration testing without loading model weights.

final class WorkerState: @unchecked Sendable {
    let lock = NSLock()
    var cancelledRequestIDs: Set<String> = []
    var lastPrefixDigest: String?
    var cachedModelID: String?
    var cachedContainer: ModelContainer?
    var cachedDrafterID: String?
    var cachedDrafterContainer: ModelContainer?
    let radixPrefixCache = PrefixCacheTracker(maxEntriesPerNode: 32, maxRotatingTokens: 16_384)
    let liveKVCache = LiveKVCacheSessionManager()
    let liveDrafterKVCache = LiveKVCacheSessionManager()
    let speculator = AdaptiveSpeculator(initialDepth: 3)

    func markCancelled(_ id: String) {
        lock.withLock { _ = cancelledRequestIDs.insert(id) }
    }

    func isCancelled(_ id: String) -> Bool {
        lock.withLock { cancelledRequestIDs.contains(id) }
    }

    func evictModel() {
        lock.withLock {
            cachedModelID = nil
            cachedContainer = nil
            cachedDrafterID = nil
            cachedDrafterContainer = nil
            lastPrefixDigest = nil
        }
        radixPrefixCache.clear()
        liveKVCache.evict()
        liveDrafterKVCache.evict()
        MLX.Memory.clearCache()
    }
}

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

private let emitLock = NSLock()

private func emit(_ event: WorkerEvent) {
    guard let data = try? JSONEncoder().encode(event) else { return }
    var framed = data
    framed.append(0x0A)
    emitLock.withLock {
        FileHandle.standardOutput.write(framed)
    }
}

private func resolveKVDecision(payload: WorkerRunPayload, descriptor: MLXModelDescriptor) -> KVQuantizationDecision {
    let budgetGB = max(2.0, Double(payload.memoryLimitBytes) / 1_073_741_824.0)
    let headroomFraction = max(0.0, (budgetGB - descriptor.estimatedMemoryGB) / budgetGB)
    let overrideBits = payload.request.adaptiveKVEnabled ? payload.request.kvBits : (payload.request.kvBits ?? 4)
    return AdaptiveKVController.select(
        headroomFraction: headroomFraction,
        contextTokens: payload.request.maxContextTokens,
        overrideBits: overrideBits
    )
}

private func runStub(payload: WorkerRunPayload, stallMs: Int, state: WorkerState) {
    let start = CFAbsoluteTimeGetCurrent()
    let reqID = payload.requestID
    let descriptor = MLXModelDescriptor.descriptor(for: payload.request.modelID)

    if stallMs > 0 {
        // Simulate a Metal kernel stall that ignores cooperative cancellation (tests <250 ms SIGKILL path).
        usleep(useconds_t(stallMs * 1000))
        emit(.cancelled(requestID: reqID))
        return
    }

    let kvDecision = resolveKVDecision(payload: payload, descriptor: descriptor)
    let kvBits = kvDecision.kvBits

    let radixKey = (payload.request.projectPrefixDigest ?? "") + " " + payload.request.prompt
    let prefixMatch = payload.request.enablePrefixReuse
        ? state.radixPrefixCache.lookupBestMatch(for: radixKey, modelID: payload.request.modelID)
        : PrefixMatch(nodeID: nil, matchedTokens: 0, totalTokens: 0)
    let digestHit = payload.request.projectPrefixDigest != nil
        && payload.request.projectPrefixDigest == state.lock.withLock({ state.lastPrefixDigest })
    if let digest = payload.request.projectPrefixDigest {
        state.lock.withLock { state.lastPrefixDigest = digest }
    }
    if payload.request.enablePrefixReuse {
        state.radixPrefixCache.record(
            prompt: radixKey,
            onNode: "local-worker",
            modelID: payload.request.modelID,
            kvDigest: payload.request.projectPrefixDigest,
            kvBits: kvBits
        )
    }
    let effectivePrefixHitRate = max(prefixMatch.hitRate, digestHit ? 0.85 : 0.0)

    let verifierTokens = ["Verified ", "Apple ", "Silicon ", "MLX ", "worker ", "stream ", "(\(kvBits)-bit ", "KV ", "active)."]
    let draftTokens = payload.request.enableSpeculativeDraft
        ? ["Verified ", "Apple ", "Silicon ", "MLX ", "worker ", "fast ", "(\(kvBits)-bit ", "KV ", "active)."]
        : []
    let specReport = payload.request.enableSpeculativeDraft
        ? SpeculativeDecoderEngine.verifyDraftBatch(
            drafterModelID: payload.request.drafterModelID ?? descriptor.defaultDrafterID ?? MLXModelDescriptor.defaultDrafterModelID,
            verifierModelID: payload.request.modelID,
            draftTokens: draftTokens,
            verifierTokens: verifierTokens,
            draftDepth: max(1, state.speculator.draftDepth)
        )
        : SpeculativeVerificationReport(
            drafterModelID: "",
            verifierModelID: payload.request.modelID,
            draftDepthUsed: 0,
            proposedTokens: 0,
            acceptedTokens: 0,
            rollbackCount: 0,
            parityPassed: true,
            verifiedTokens: verifierTokens
        )

    var assembled = ""
    var ttftMs = 0.0
    for (idx, tok) in specReport.verifiedTokens.enumerated() {
        if state.isCancelled(reqID) {
            emit(.cancelled(requestID: reqID))
            return
        }
        usleep(8_000)
        if idx == 0 {
            ttftMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        }
        assembled += tok
        let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
        let tps = Double(idx + 1) / elapsed
        let snap = InferenceTelemetrySnapshot(
            decodeTokPerSec: (tps * 10).rounded() / 10.0,
            prefillTokPerSec: effectivePrefixHitRate > 0 ? 640.0 : 320.0,
            ttftMs: (ttftMs * 10).rounded() / 10.0,
            wiredVRAMPercent: 34.0,
            kvCacheMB: kvBits == 8 ? 256.0 : 128.0,
            contextTokensUsed: max(16, payload.request.prompt.count / 4) + idx + 1,
            contextTokensLimit: payload.request.maxContextTokens,
            kvBits: kvBits,
            prefixCacheHitRate: effectivePrefixHitRate
        )
        emit(.token(requestID: reqID, text: tok, telemetry: snap))
    }

    let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    let promptToks = max(8, payload.request.prompt.count / 4)
    let result = InferenceResult(
        modelID: payload.request.modelID,
        prompt: payload.request.prompt,
        generatedText: assembled.trimmingCharacters(in: .whitespacesAndNewlines),
        promptTokens: promptToks,
        cachedPrefixTokens: Int(Double(promptToks) * effectivePrefixHitRate),
        tokensGenerated: specReport.verifiedTokens.count,
        prefillTokPerSec: effectivePrefixHitRate > 0 ? 640.0 : 320.0,
        decodeTokPerSec: (Double(specReport.verifiedTokens.count) / max(0.001, totalMs / 1000.0) * 10).rounded() / 10.0,
        elapsedMs: (totalMs * 10).rounded() / 10.0,
        ttftMs: (ttftMs * 10).rounded() / 10.0,
        wiredVRAMPercent: 34.0,
        kvCacheMB: kvBits == 8 ? 256.0 : 128.0,
        kvBitsUsed: kvBits,
        draftDepthUsed: specReport.draftDepthUsed,
        speculativeAccepted: specReport.acceptedTokens,
        speculativeProposed: specReport.proposedTokens,
        rollbackCount: specReport.rollbackCount,
        deviceName: MTLCreateSystemDefaultDevice()?.name ?? "Apple Silicon GPU",
        routedNodeID: nil,
        usedRealMLX: false
    )
    emit(.completed(requestID: reqID, result: result))
}

private func runRealMLX(payload: WorkerRunPayload, state: WorkerState) async {
    let reqID = payload.requestID
    guard let metalDevice = MTLCreateSystemDefaultDevice() else {
        emit(.error(requestID: reqID, message: "Apple Silicon Metal GPU unavailable"))
        return
    }

    // Enforce explicit MLX GPU memory & cache limits before loading weights.
    MLX.Memory.memoryLimit = max(512 * 1_048_576, payload.memoryLimitBytes)
    MLX.Memory.cacheLimit = max(128 * 1_048_576, payload.cacheLimitBytes)

    let descriptor = MLXModelDescriptor.descriptor(for: payload.request.modelID)
    let kvDecision = resolveKVDecision(payload: payload, descriptor: descriptor)
    let kvBits = kvDecision.kvBits

    // Bounded 1-model cache: evict prior model on switch.
    let container: ModelContainer
    let existing: (String?, ModelContainer?) = state.lock.withLock { (state.cachedModelID, state.cachedContainer) }
    if existing.0 == payload.request.modelID, let cached = existing.1 {
        container = cached
    } else {
        state.evictModel()
        do {
            let config = ModelConfiguration(id: payload.request.modelID)
            let loaded = try await #huggingFaceLoadModelContainer(configuration: config)
            state.lock.withLock {
                state.cachedModelID = payload.request.modelID
                state.cachedContainer = loaded
            }
            container = loaded
        } catch {
            emit(.error(requestID: reqID, message: "Model load failed: \(error.localizedDescription)"))
            return
        }
    }

    // Lookup radix RotatingKVCache prefix reuse across multi-turn Chat / directory / web-research sessions
    let radixKey = (payload.request.projectPrefixDigest ?? "") + " " + payload.request.prompt
    let prefixMatch = payload.request.enablePrefixReuse
        ? state.radixPrefixCache.lookupBestMatch(for: radixKey, modelID: payload.request.modelID)
        : PrefixMatch(nodeID: nil, matchedTokens: 0, totalTokens: 0)

    var params = GenerateParameters(
        maxTokens: payload.request.maxTokens,
        temperature: payload.request.deterministic ? 0.0 : 0.7
    )
    params.kvBits = kvBits
    params.kvGroupSize = kvDecision.kvGroupSize
    params.quantizedKVStart = 0
    params.maxKVSize = payload.request.maxContextTokens
    // Unify legacy KV fields into parameters.kvCache and clear the legacy fields
    // before newCache and TokenIterator resolve the cache configuration.
    let genParams = ProductionKVCacheFactory.parametersWithRewindReserve(params)

    // Optional real draft model for true in-loop token-by-token speculative decoding
    var drafterContainer: ModelContainer? = nil
    var drafterID: String? = nil
    let activeDraftDepth = 3
    if payload.request.enableSpeculativeDraft,
       let candidateDrafter = payload.request.drafterModelID ?? descriptor.defaultDrafterID,
       candidateDrafter != payload.request.modelID {
        drafterID = candidateDrafter
        let existingDrafter: ModelContainer? = state.lock.withLock {
            state.cachedDrafterID == candidateDrafter ? state.cachedDrafterContainer : nil
        }
        if let existingDrafter {
            drafterContainer = existingDrafter
        } else {
            let dDesc = MLXModelDescriptor.descriptor(for: candidateDrafter)
            let dBudgetGB = Double(payload.memoryLimitBytes) / 1_073_741_824.0
            if descriptor.estimatedMemoryGB + dDesc.estimatedMemoryGB <= dBudgetGB * 0.92 {
                let dConfig = ModelConfiguration(id: candidateDrafter)
                if let loadedDrafter = try? await #huggingFaceLoadModelContainer(configuration: dConfig) {
                    state.lock.withLock {
                        state.cachedDrafterID = candidateDrafter
                        state.cachedDrafterContainer = loadedDrafter
                    }
                    drafterContainer = loadedDrafter
                }
            }
        }
    }

    let start = CFAbsoluteTimeGetCurrent()
    var ttftMs = 0.0
    var chunks: [String] = []
    var promptTokens = 0
    var tokensGenerated = 0
    var prefillTPS = 0.0
    var decodeTPS = 0.0
    var reusePlan = LivePrefixReusePlan(
        prefixCacheHit: false,
        reusedPrefixTokens: 0,
        trimmedCacheTokens: 0,
        suffixTokenIDs: [],
        totalPromptTokens: 0,
        cacheRebuilt: false
    )
    var draftDepthUsed = 0
    var speculativeAccepted = 0
    var speculativeProposed = 0
    var rollbackCount = 0
    var verifierForwardPasses = 0

    let safeBudgetBytes = Double(max(1, payload.memoryLimitBytes))
    let maxGenTokens = max(1, payload.request.maxTokens)

    do {
        if let drafterContainer, payload.request.enableSpeculativeDraft {
            // TRUE IN-LOOP TOKEN-BY-TOKEN SPECULATIVE DECODING + LIVE KV-CACHE PREFIX REUSE
            let resolvedDrafterID = drafterID ?? payload.request.modelID
            let specRun: (
                specResult: InLoopSpeculativeResult,
                plan: LivePrefixReusePlan,
                promptCount: Int,
                pieces: [String],
                ttftMs: Double,
                prefillTPS: Double
            ) = try await container.perform { targetCtx in
                let userInput = UserInput(prompt: payload.request.prompt)
                let lmInput = try await targetCtx.processor.prepare(input: userInput)
                let promptIDs = lmInput.text.tokens.asType(.int32).flattened().asArray(Int32.self).map(Int.init)
                var eosIDs: Set<Int> = []
                if let eos = targetCtx.tokenizer.eosTokenId { eosIDs.insert(eos) }
                let targetPrepared = try state.liveKVCache.prepareCaches(
                    modelID: payload.request.modelID,
                    kvBits: kvBits,
                    promptTokenIDs: promptIDs,
                    allowReuse: payload.request.enablePrefixReuse,
                    makeFreshCaches: { try ProductionKVCacheFactory.makeCaches(model: targetCtx.model, parameters: genParams) }
                )
                let targetBox = UncheckedBox((targetCtx.model, targetCtx.tokenizer, targetPrepared.caches))
                let plan = targetPrepared.plan
                let capturedEOS = eosIDs

                return try await drafterContainer.perform { drafterCtx in
                    let drafterPrepared = try state.liveDrafterKVCache.prepareCaches(
                        modelID: resolvedDrafterID,
                        kvBits: kvBits,
                        promptTokenIDs: promptIDs,
                        allowReuse: payload.request.enablePrefixReuse,
                        makeFreshCaches: { try ProductionKVCacheFactory.makeCaches(model: drafterCtx.model, parameters: genParams) }
                    )
                    let (targetModel, targetTokenizer, targetCaches) = targetBox.value
                    let targetAdapter = MLXLanguageModelStepAdapter(model: targetModel, caches: targetCaches)
                    let drafterAdapter = MLXLanguageModelStepAdapter(model: drafterCtx.model, caches: drafterPrepared.caches)

                    let prefillStart = CFAbsoluteTimeGetCurrent()
                    var localTTFT = 0.0
                    var localPrefillTPS = 0.0
                    var localPieces: [String] = []
                    var localGenerated = 0

                    let specResult = InLoopSpeculativeDecoder.decode(
                        promptTokens: plan.suffixTokenIDs,
                        target: targetAdapter,
                        drafter: drafterAdapter,
                        maxTokens: maxGenTokens,
                        draftDepth: activeDraftDepth,
                        eosTokenIDs: capturedEOS,
                        isCancelled: { state.isCancelled(reqID) || Task.isCancelled },
                        onToken: { tokID in
                            if localTTFT == 0 {
                                localTTFT = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                                let prefillElapsed = max(0.001, CFAbsoluteTimeGetCurrent() - prefillStart)
                                localPrefillTPS = Double(max(1, plan.suffixTokenIDs.count)) / prefillElapsed
                            }
                            let piece = targetTokenizer.decode(tokenIds: [tokID])
                            localPieces.append(piece)
                            localGenerated += 1
                            let activeBytes = Double(MLX.Memory.activeMemory)
                            let wiredPct = min(100.0, (activeBytes / safeBudgetBytes) * 100.0)
                            let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptIDs.count + localGenerated, 256), kvBits: kvBits) * 1024.0
                            let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
                            let liveTPS = Double(localGenerated) / elapsed
                            let snap = InferenceTelemetrySnapshot(
                                decodeTokPerSec: (liveTPS * 10).rounded() / 10.0,
                                prefillTokPerSec: (localPrefillTPS * 10).rounded() / 10.0,
                                ttftMs: (localTTFT * 10).rounded() / 10.0,
                                wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
                                kvCacheMB: (kvMB * 10).rounded() / 10.0,
                                contextTokensUsed: promptIDs.count + localGenerated,
                                contextTokensLimit: payload.request.maxContextTokens,
                                kvBits: kvBits,
                                prefixCacheHitRate: plan.prefixCacheHitRate
                            )
                            emit(.token(requestID: reqID, text: piece, telemetry: snap))
                        }
                    )
                    return (specResult, plan, promptIDs.count, localPieces, localTTFT, localPrefillTPS)
                }
            }

            promptTokens = specRun.promptCount
            reusePlan = specRun.plan
            chunks = specRun.pieces
            tokensGenerated = specRun.pieces.count
            ttftMs = specRun.ttftMs
            prefillTPS = specRun.prefillTPS

            if specRun.specResult.cancelled {
                state.liveKVCache.evict()
                state.liveDrafterKVCache.evict()
                emit(.cancelled(requestID: reqID))
                return
            }

            if payload.request.enablePrefixReuse {
                // Commit only token IDs actually retained in each live KV cache.
                // The last emitted token is often not fed back on a max-token stop.
                state.liveKVCache.commitEvaluatedTokens(specRun.specResult.evaluatedTokenIDs)
                state.liveDrafterKVCache.commitEvaluatedTokens(specRun.specResult.drafterEvaluatedTokenIDs)
            } else {
                state.liveKVCache.evict()
                state.liveDrafterKVCache.evict()
            }

            draftDepthUsed = specRun.specResult.draftDepthUsed
            speculativeAccepted = specRun.specResult.acceptedDraftTokens
            speculativeProposed = specRun.specResult.proposedDraftTokens
            rollbackCount = specRun.specResult.rollbackCount
            verifierForwardPasses = specRun.specResult.verifierForwardPasses
            let decodeElapsed = max(0.001, (CFAbsoluteTimeGetCurrent() - start) - (ttftMs / 1000.0))
            decodeTPS = Double(tokensGenerated) / decodeElapsed
        } else {
            // SINGLE-MODEL EXECUTION WITH TRUE LIVE RotatingKVCache / KVCache PREFIX REUSE
            let preparedTurn: (session: LiveSingleModelSession, plan: LivePrefixReusePlan, promptCount: Int, tokenizer: UncheckedBox<any MLXLMCommon.Tokenizer>) = try await container.perform { context in
                let userInput = UserInput(prompt: payload.request.prompt)
                let lmInput = try await context.processor.prepare(input: userInput)
                let promptIDs = lmInput.text.tokens.asType(.int32).flattened().asArray(Int32.self).map(Int.init)
                let (liveCaches, plan): ([any KVCache], LivePrefixReusePlan) = try {
                    if payload.request.enablePrefixReuse {
                        return try state.liveKVCache.prepareCaches(
                            modelID: payload.request.modelID,
                            kvBits: kvBits,
                            promptTokenIDs: promptIDs,
                            makeFreshCaches: { try ProductionKVCacheFactory.makeCaches(model: context.model, parameters: genParams) }
                        )
                    } else {
                        state.liveKVCache.evict()
                        let fresh = try ProductionKVCacheFactory.makeCaches(model: context.model, parameters: genParams)
                        let freshPlan = LivePrefixReusePlan(
                            prefixCacheHit: false,
                            reusedPrefixTokens: 0,
                            trimmedCacheTokens: 0,
                            suffixTokenIDs: promptIDs,
                            totalPromptTokens: promptIDs.count,
                            cacheRebuilt: false
                        )
                        return (fresh, freshPlan)
                    }
                }()

                let effectiveInput: LMInput = plan.prefixCacheHit
                    ? LMInput(tokens: MLXArray(plan.suffixTokenIDs.map(Int32.init)))
                    : lmInput
                let session = try LiveSingleModelSession(
                    input: effectiveInput,
                    cache: liveCaches,
                    parameters: genParams,
                    context: context
                )
                return (session, plan, promptIDs.count, UncheckedBox(context.tokenizer))
            }

            reusePlan = preparedTurn.plan
            promptTokens = preparedTurn.promptCount

            var generatedIDs: [Int] = []
            var detokenizer = preparedTurn.tokenizer.value.makeStreamingDetokenizer()

            func emitPiece(_ piece: String) {
                guard !piece.isEmpty else { return }
                if ttftMs == 0 {
                    ttftMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                }
                chunks.append(piece)
                let activeBytes = Double(MLX.Memory.activeMemory)
                let wiredPct = min(100.0, (activeBytes / safeBudgetBytes) * 100.0)
                let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptTokens + tokensGenerated, 256), kvBits: kvBits) * 1024.0
                let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
                let liveTPS = Double(max(tokensGenerated, 1)) / elapsed
                let snap = InferenceTelemetrySnapshot(
                    decodeTokPerSec: (liveTPS * 10).rounded() / 10.0,
                    prefillTokPerSec: (prefillTPS * 10).rounded() / 10.0,
                    ttftMs: (ttftMs * 10).rounded() / 10.0,
                    wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
                    kvCacheMB: (kvMB * 10).rounded() / 10.0,
                    contextTokensUsed: promptTokens + tokensGenerated,
                    contextTokensLimit: payload.request.maxContextTokens,
                    kvBits: kvBits,
                    prefixCacheHitRate: reusePlan.prefixCacheHitRate
                )
                emit(.token(requestID: reqID, text: piece, telemetry: snap))
            }

            while let tokenID = preparedTurn.session.nextYieldedToken(isCancelled: { state.isCancelled(reqID) }) {
                generatedIDs.append(tokenID)
                tokensGenerated += 1
                verifierForwardPasses += 1
                detokenizer.append(token: tokenID)
                if let piece = detokenizer.next() {
                    emitPiece(piece)
                }
            }
            if preparedTurn.session.cancelled || state.isCancelled(reqID) || Task.isCancelled {
                state.liveKVCache.evict()
                emit(.cancelled(requestID: reqID))
                return
            }
            let stopReason = preparedTurn.session.stopReason
            prefillTPS = preparedTurn.session.promptTokensPerSecond()
            decodeTPS = preparedTurn.session.tokensPerSecond()

            if let tail = detokenizer.finish() {
                emitPiece(tail)
            }

            if payload.request.enablePrefixReuse {
                // .length keeps every yielded token (next() feeds the token it returns).
                // EOS feeds the unyielded stop token, which the helper trims back out.
                state.liveKVCache.commitSingleModelTurn(
                    liveCaches: preparedTurn.session.liveCaches(),
                    reusedPrefixTokens: reusePlan.reusedPrefixTokens,
                    suffixTokenIDs: reusePlan.suffixTokenIDs,
                    yieldedTokenIDs: generatedIDs,
                    stoppedOnEOS: stopReason == .stop
                )
            } else {
                state.liveKVCache.evict()
            }
        }
    } catch {
        state.liveKVCache.evict()
        state.liveDrafterKVCache.evict()
        emit(.error(requestID: reqID, message: "MLX execution failed: \(error.localizedDescription)"))
        return
    }

    if payload.request.enablePrefixReuse {
        state.radixPrefixCache.record(
            prompt: radixKey,
            onNode: "local-worker",
            modelID: payload.request.modelID,
            kvDigest: payload.request.projectPrefixDigest,
            kvBits: kvBits
        )
    }

    let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    let activeBytes = Double(MLX.Memory.activeMemory)
    let wiredPct = min(100.0, (activeBytes / safeBudgetBytes) * 100.0)
    let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptTokens + tokensGenerated, 256), kvBits: kvBits) * 1024.0
    let result = InferenceResult(
        modelID: payload.request.modelID,
        prompt: payload.request.prompt,
        generatedText: chunks.joined().trimmingCharacters(in: .whitespacesAndNewlines),
        promptTokens: promptTokens,
        cachedPrefixTokens: reusePlan.reusedPrefixTokens,
        tokensGenerated: tokensGenerated,
        prefillTokPerSec: (prefillTPS * 100).rounded() / 100.0,
        decodeTokPerSec: (decodeTPS * 100).rounded() / 100.0,
        elapsedMs: (elapsedMs * 100).rounded() / 100.0,
        ttftMs: (ttftMs * 10).rounded() / 10.0,
        wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
        kvCacheMB: (kvMB * 10).rounded() / 10.0,
        kvBitsUsed: kvBits,
        draftDepthUsed: draftDepthUsed,
        speculativeAccepted: speculativeAccepted,
        speculativeProposed: speculativeProposed,
        rollbackCount: rollbackCount,
        verifierForwardPasses: verifierForwardPasses,
        trimmedCacheTokens: reusePlan.trimmedCacheTokens,
        deviceName: metalDevice.name,
        routedNodeID: nil,
        usedRealMLX: true
    )
    emit(.completed(requestID: reqID, result: result))
}

// Entrypoint
_ = Darwin.signal(SIGPIPE, SIG_IGN)
let args = CommandLine.arguments
let stubMode = args.contains("--stub") || ProcessInfo.processInfo.environment["HIVEDECK_WORKER_STUB"] == "1"
let stubStallMs: Int = {
    if let idx = args.firstIndex(of: "--stub-stall-ms"), idx + 1 < args.count, let ms = Int(args[idx + 1]) { return ms }
    return 0
}()

let state = WorkerState()
emit(.ready(stubMode: stubMode))

// Read stdin on a dedicated background queue so com.apple.main-thread remains free
// to pump MainActor / DispatchQueue.main (required by MLXHuggingFace's @MainActor
// progressHandler inside #huggingFaceLoadModelContainer).
DispatchQueue(label: "com.hivedeck.worker.stdin", qos: .userInitiated).async {
    let decoder = JSONDecoder()
    let stdin = FileHandle.standardInput
    var buffer = Data()

    while true {
        let chunk = stdin.availableData
        if chunk.isEmpty { break }
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard !line.isEmpty, let cmd = try? decoder.decode(WorkerCommand.self, from: line) else { continue }
            switch cmd {
            case .ping:
                emit(.pong)
            case .cancel(let reqID):
                state.markCancelled(reqID)
            case .evictCache:
                state.evictModel()
            case .shutdown:
                state.evictModel()
                exit(0)
            case .run(let payload):
                if stubMode {
                    Task.detached(priority: .userInitiated) {
                        // Exercise MainActor on every stub run so tests prove the main
                        // executor is never blocked by stdin I/O.
                        await MainActor.run { }
                        runStub(payload: payload, stallMs: stubStallMs, state: state)
                    }
                } else {
                    Task.detached(priority: .userInitiated) {
                        await runRealMLX(payload: payload, state: state)
                    }
                }
            }
        }
    }
    exit(0)
}

dispatchMain()
