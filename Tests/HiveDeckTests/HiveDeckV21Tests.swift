import MLXNN
import Testing
import Foundation
import MLX
import MLXLMCommon
@testable import HiveDeckCore
@testable import HiveDeckMLX
@testable import HiveDeckUI

@Suite("HiveDeck 2.1.0 Upgrade Tests")
struct HiveDeckV21Tests {

    @Test("6-tab navigation removes duplicate Roles tab")
    func sixTabNavigation() {
        #expect(HiveDeckTab.allCases.count == 5)
        #expect(HiveDeckTab.allCases.map(\.rawValue) == ["FLEET", "CHAT", "TELEMETRY", "RESILIENCE", "SETTINGS"])
        #expect(!HiveDeckTab.allCases.map(\.rawValue).contains("ROLES"))
    }

    @Test("Fleet Role Presets update active nodes with Undo support")
    @MainActor
    func fleetRolePresetsAndUndo() {
        let vm = SwarmViewModel(useFixtureSwarm: true, fixtureNodeCount: 3, autoStartNetworking: false)
        vm.applyRolePreset(.singleHost)
        #expect(vm.plan.activeNodes.count == 1)
        #expect(vm.plan.standbyNodes.count == 2)
        #expect(vm.modelAdvisorScope == .singleMac)
        #expect(!vm.undoStack.isEmpty)

        vm.applyRolePreset(.draftAndShard)
        #expect(vm.plan.activeNodes.count == 3)
        #expect(vm.plan.activeNodes.contains(where: { $0.computeRole == .draftSpeculator }))
        #expect(vm.modelAdvisorScope == .pooledSwarm)

        vm.undoLastChange()
        #expect(vm.plan.activeNodes.count == 1)
    }

    @Test("Telemetry rolling 60-second history caps at 60 samples")
    func telemetryHistoryRingBuffer() {
        var buf = TelemetryHistoryBuffer()
        for i in 1...75 {
            buf.append(swarmDecode: Double(i), pooledVRAM: 30.0, interMacRTT: 0.5, tbRTT: 0.18, wifiRTT: 2.4)
        }
        #expect(buf.swarmDecode.count == 60)
        #expect(buf.swarmDecode.first == 16.0)
        #expect(buf.swarmDecode.last == 75.0)
    }

    @Test("Single-Mac vs Pooled 3-Mac Swarm unified GPU budget unlocks 44.86 GB coder")
    func unifiedBudgetSingleVsSwarm() {
        let nodes = [
            SwarmNode(displayName: "MacBook Pro", chipName: "Apple M5 Pro", memoryTotalGB: 24.0, hostAddress: "127.0.0.1", linkType: .loopback, computeRole: .coordinator, lifecycleState: .active, isLocal: true),
            SwarmNode(displayName: "MacBook Air", chipName: "Apple M5", memoryTotalGB: 24.0, hostAddress: "192.0.2.2", linkType: .thunderbolt, linkRTTMs: 0.18, linkGoodputGbps: 38.4, computeRole: .shardedWorker, lifecycleState: .active),
            SwarmNode(displayName: "Mac Studio", chipName: "Apple M5", memoryTotalGB: 24.0, hostAddress: "192.0.2.3", linkType: .wifi, linkRTTMs: 2.40, linkGoodputGbps: 0.92, computeRole: .shardedWorker, lifecycleState: .active),
        ]
        let singleHW = HardwareMemoryProfile.simulated(physicalRAMGB: 24.0)
        #expect(abs(singleHW.safeSingleMacGPUBudgetGB - 17.28) < 0.05)

        let pooled = MemoryGuardrail.pooledSwarmBudgetGB(for: nodes, localSingleMacBudgetGB: singleHW.safeSingleMacGPUBudgetGB)
        #expect(abs(pooled - 51.84) < 0.1)

        let hwWithSwarm = singleHW.withPooledSwarmBudget(pooled)
        let coderNext = MLXModelDescriptor.descriptor(for: "nightmedia/Qwen3-Coder-Next-mxfp4-mlx")
        let qwen4 = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen4-35B-A3B-OptiQ-4bit")
        let llama70 = MLXModelDescriptor.descriptor(for: "mlx-community/Llama-3.3-70B-Instruct-4bit")

        #expect(!MemoryGuardrail.assess(model: coderNext, profile: hwWithSwarm, scope: .singleMac).allowed)
        #expect(!MemoryGuardrail.assess(model: qwen4, profile: hwWithSwarm, scope: .singleMac).allowed)
        #expect(!MemoryGuardrail.assess(model: llama70, profile: hwWithSwarm, scope: .singleMac).allowed)

        let coderSwarm = MemoryGuardrail.assess(model: coderNext, profile: hwWithSwarm, scope: .pooledSwarm)
        let qwen4Swarm = MemoryGuardrail.assess(model: qwen4, profile: hwWithSwarm, scope: .pooledSwarm)
        let llamaSwarm = MemoryGuardrail.assess(model: llama70, profile: hwWithSwarm, scope: .pooledSwarm)
        #expect(coderSwarm.allowed && coderSwarm.status == .optimalSwarm)
        #expect(qwen4Swarm.allowed && qwen4Swarm.status == .optimalSwarm)
        #expect(llamaSwarm.allowed && llamaSwarm.status == .optimalSwarm)
    }

    @Test("Dec 2026 MLX catalog replaces legacy Qwen2.5-3B default and verifies licenses")
    func verifiedDec2026Catalog() {
        let ids = MLXModelDescriptor.curatedCatalog.map(\.modelID)
        #expect(!ids.contains("mlx-community/Qwen2.5-3B-Instruct-4bit"))
        #expect(ids.contains("mlx-community/Qwen3.5-4B-MLX-4bit"))
        #expect(ids.contains("mlx-community/Qwen3.8-27B-4bit"))
        #expect(ids.contains("nightmedia/Qwen3-Coder-Next-mxfp4-mlx"))
        #expect(ids.contains("mlx-community/Qwen4-35B-A3B-OptiQ-4bit"))
        #expect(MLXModelDescriptor.descriptor(for: "mlx-community/gemma-4-26b-a4b-it-4bit").isCustomLicense)
        #expect(MLXModelDescriptor.descriptor(for: "mlx-community/Llama-3.3-70B-Instruct-4bit").isCustomLicense)
        #expect(MLXModelDescriptor.descriptor(for: "nightmedia/Qwen3-Coder-Next-mxfp4-mlx").upstreamLicense == "Apache-2.0")
        #expect(MLXModelDescriptor.descriptor(for: "mlx-community/Qwen4-35B-A3B-OptiQ-4bit").upstreamLicense == "Apache-2.0")
    }

    @Test("Adaptive 8-bit to 4-bit KV cache stepping")
    func adaptiveKVStepping() {
        let highHeadroomShortCtx = AdaptiveKVController.select(headroomFraction: 0.45, contextTokens: 8192)
        #expect(highHeadroomShortCtx.kvBits == 8)
        #expect(!highHeadroomShortCtx.steppedDownTo4Bit)

        let highHeadroomLongCtx = AdaptiveKVController.select(headroomFraction: 0.45, contextTokens: 32768)
        #expect(highHeadroomLongCtx.kvBits == 4)
        #expect(highHeadroomLongCtx.steppedDownTo4Bit)

        let tightHeadroomShortCtx = AdaptiveKVController.select(headroomFraction: 0.18, contextTokens: 4096)
        #expect(tightHeadroomShortCtx.kvBits == 4)
        #expect(tightHeadroomShortCtx.steppedDownTo4Bit)
    }

    @Test("Speculative decoding verifies draft batches and rolls back with exact single-Mac parity")
    func speculativeDecodingParityRollback() {
        let verifier = ["Apple", "Silicon", "unified", "memory", "accelerates", "MLX", "inference."]
        let draft    = ["Apple", "Silicon", "shared",  "memory", "accelerates", "MLX", "inference."]
        let report = SpeculativeDecoderEngine.verifyDraftBatch(
            drafterModelID: "mlx-community/Qwen3.5-4B-MLX-4bit",
            verifierModelID: "mlx-community/Qwen3.8-27B-4bit",
            draftTokens: draft,
            verifierTokens: verifier,
            draftDepth: 3
        )
        #expect(report.parityPassed)
        #expect(report.verifiedTokens == verifier)
        #expect(report.rollbackCount == 1)
        #expect(report.acceptedTokens == 6)
        #expect(report.draftDepthUsed == 3)
    }

    @Test("Radix RotatingKVCache prefix tracker measures hits, misses, reused tokens & hit rate")
    func radixRotatingKVCacheTelemetry() {
        let tracker = PrefixCacheTracker(maxEntriesPerNode: 8, maxRotatingTokens: 4096)
        let first = tracker.lookupBestMatch(for: "System prompt repo context explain MemoryGuardrail", modelID: "mlx-community/Qwen3.8-27B-4bit")
        #expect(first.matchedTokens == 0)

        tracker.record(prompt: "System prompt repo context explain MemoryGuardrail", onNode: "node-a", modelID: "mlx-community/Qwen3.8-27B-4bit", kvBits: 8)
        let second = tracker.lookupBestMatch(for: "System prompt repo context explain AdaptiveKVController", modelID: "mlx-community/Qwen3.8-27B-4bit")
        #expect(second.matchedTokens == 5)
        #expect(second.kvBits == 8)

        let stats = tracker.telemetry
        #expect(stats.totalLookups == 2)
        #expect(stats.prefixHits == 1)
        #expect(stats.prefixMisses == 1)
        #expect(stats.reusedTokens == 5)
        #expect(stats.hitRate == 0.5)
    }

    @Test("Transport-aware distributed parallelism never selects naive TP over Wi-Fi")
    func transportParallelismSelector() {
        let tb5 = TransportParallelismSelector.select(linkType: .thunderbolt, rttMs: 0.16, goodputGbps: 42.0, activeNodeCount: 3)
        #expect(tb5.strategy == .ringPipelineOrTP)
        #expect(tb5.strategy.allowsTensorParallelism)

        let tb4 = TransportParallelismSelector.select(linkType: .thunderbolt, rttMs: 0.40, goodputGbps: 24.0, activeNodeCount: 3)
        #expect(tb4.strategy == .ringPipeline)
        #expect(!tb4.strategy.allowsTensorParallelism)

        let eth = TransportParallelismSelector.select(linkType: .ethernet, rttMs: 0.55, goodputGbps: 2.5, activeNodeCount: 3)
        #expect(eth.strategy == .ringPipeline)

        let wifi = TransportParallelismSelector.select(linkType: .wifi, rttMs: 2.40, goodputGbps: 0.92, activeNodeCount: 3)
        #expect(wifi.strategy == .adaptivePipelineWithRemoteDraft)
        #expect(!wifi.strategy.allowsTensorParallelism)
        #expect(wifi.strategy.usesRemoteDraftVerify)
    }
}


// MARK: - Build 211: True In-Loop Speculative Decoding & Live RotatingKVCache Prefix Reuse Tests

private final class ToyHistoryStepModel: SpeculativeStepModel {
    private var history: [Int] = []
    private let rule: (_ position: Int, _ lastToken: Int) -> Int
    private(set) var forwardPassCount: Int = 0
    private(set) var totalTrimmed: Int = 0

    init(rule: @escaping (_ position: Int, _ lastToken: Int) -> Int) {
        self.rule = rule
    }

    var cacheOffset: Int { history.count }

    func forwardStep(tokens: [Int]) -> [Int] {
        forwardPassCount += 1
        var preds: [Int] = []
        preds.reserveCapacity(tokens.count)
        for tok in tokens {
            history.append(tok)
            preds.append(rule(history.count, tok))
        }
        return preds
    }

    @discardableResult
    func trimCache(_ count: Int) -> Int {
        let actual = min(count, history.count)
        history.removeLast(actual)
        totalTrimmed += actual
        return actual
    }
}

@Suite("HiveDeck 2.1.0 Build 211 — True In-Loop Speculative Decoding & Live RotatingKVCache")
struct HiveDeckV21Build211Tests {

    @Test("In-loop speculative decoding: 100% parity & speedup when all draft tokens match")
    func testInLoopSpeculativeAllAccept() {
        let targetRule: (Int, Int) -> Int = { pos, last in ((pos * 7 + last * 3) % 97) + 10 }
        let prompt = [1, 2, 3, 4]
        let maxTokens = 16

        let standaloneTarget = ToyHistoryStepModel(rule: targetRule)
        let expected = InLoopSpeculativeDecoder.decodeStandalone(
            promptTokens: prompt,
            target: standaloneTarget,
            maxTokens: maxTokens
        )

        let specTarget = ToyHistoryStepModel(rule: targetRule)
        let specDrafter = ToyHistoryStepModel(rule: targetRule)
        var streamed: [Int] = []
        let result = InLoopSpeculativeDecoder.decode(
            promptTokens: prompt,
            target: specTarget,
            drafter: specDrafter,
            maxTokens: maxTokens,
            draftDepth: 3,
            onToken: { streamed.append($0) }
        )

        #expect(result.generatedTokens == expected)
        #expect(streamed == expected)
        #expect(result.rollbackCount == 0)
        #expect(result.acceptedDraftTokens == result.proposedDraftTokens)
        #expect(result.acceptanceRate == 1.0)
        #expect(result.verifierForwardPasses < standaloneTarget.forwardPassCount)
        #expect(result.verifierForwardPasses < result.generatedTokens.count)
        #expect(result.targetTrimmedTokens <= 1)
        #expect(specTarget.cacheOffset == standaloneTarget.cacheOffset)
    }

    @Test("In-loop speculative decoding: 100% parity + exact KV trim on partial accept & rollback")
    func testInLoopSpeculativePartialAcceptRollback() {
        let targetRule: (Int, Int) -> Int = { pos, last in ((pos * 11 + last * 5) % 89) + 10 }
        let drafterRule: (Int, Int) -> Int = { pos, last in
            let t = targetRule(pos, last)
            return pos % 3 == 0 ? (t + 1) : t
        }

        let prompt = [5, 8, 13]
        let maxTokens = 18

        let standaloneTarget = ToyHistoryStepModel(rule: targetRule)
        let expected = InLoopSpeculativeDecoder.decodeStandalone(
            promptTokens: prompt,
            target: standaloneTarget,
            maxTokens: maxTokens
        )

        let specTarget = ToyHistoryStepModel(rule: targetRule)
        let specDrafter = ToyHistoryStepModel(rule: drafterRule)
        let result = InLoopSpeculativeDecoder.decode(
            promptTokens: prompt,
            target: specTarget,
            drafter: specDrafter,
            maxTokens: maxTokens,
            draftDepth: 3
        )

        #expect(result.generatedTokens == expected)
        #expect(result.rollbackCount > 0)
        #expect(result.acceptedDraftTokens > 0)
        #expect(result.acceptedDraftTokens < result.proposedDraftTokens)
        #expect(result.targetTrimmedTokens > 0)
        #expect(result.verifierForwardPasses < standaloneTarget.forwardPassCount)
    }

    @Test("In-loop speculative decoding: 100% parity + exact KV trim when all draft tokens rejected")
    func testInLoopSpeculativeAllReject() {
        let targetRule: (Int, Int) -> Int = { pos, last in ((pos * 13 + last) % 73) + 20 }
        let drafterRule: (Int, Int) -> Int = { pos, last in targetRule(pos, last) + 500 }

        let prompt = [2, 4, 6]
        let maxTokens = 10

        let standaloneTarget = ToyHistoryStepModel(rule: targetRule)
        let expected = InLoopSpeculativeDecoder.decodeStandalone(
            promptTokens: prompt,
            target: standaloneTarget,
            maxTokens: maxTokens
        )

        let specTarget = ToyHistoryStepModel(rule: targetRule)
        let specDrafter = ToyHistoryStepModel(rule: drafterRule)
        let result = InLoopSpeculativeDecoder.decode(
            promptTokens: prompt,
            target: specTarget,
            drafter: specDrafter,
            maxTokens: maxTokens,
            draftDepth: 3
        )

        #expect(result.generatedTokens == expected)
        #expect(result.acceptedDraftTokens == 0)
        #expect(result.rollbackCount == maxTokens - 1)
        #expect(result.targetTrimmedTokens > 0)
        #expect(result.drafterTrimmedTokens > 0)
    }

    @Test("Live RotatingKVCache prefix reuse: retention, suffix-only prefill, trim on divergence, and clean eviction on model switch")
    func testLiveRotatingKVCachePrefixReuse() {
        let manager = LiveKVCacheSessionManager()
        let makeRotatingCaches: () -> [any KVCache] = {
            [
                RotatingKVCache(maxSize: 512, keep: 4, step: 64, rewindCapacity: 128),
                RotatingKVCache(maxSize: 512, keep: 4, step: 64, rewindCapacity: 128),
            ]
        }

        func feed(_ caches: [any KVCache], tokenCount: Int) {
            let k = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
            let v = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
            for c in caches {
                _ = c.update(keys: k, values: v)
            }
        }

        // Turn 1: cold start
        let turn1Prompt = [10, 20, 30, 40, 50, 60]
        let (caches1, plan1) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: turn1Prompt,
            makeFreshCaches: makeRotatingCaches
        )
        #expect(plan1.prefixCacheHit == false)
        #expect(plan1.reusedPrefixTokens == 0)
        #expect(plan1.suffixTokenIDs == turn1Prompt)
        feed(caches1, tokenCount: turn1Prompt.count + 2)
        manager.commitEvaluatedTokens(turn1Prompt + [70, 80])
        #expect(caches1[0].offset == 8)

        // Turn 2: prefix hit + suffix-only prefill
        let turn2Prompt = [10, 20, 30, 40, 50, 60, 70, 80, 90, 100]
        let (caches2, plan2) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: turn2Prompt,
            makeFreshCaches: makeRotatingCaches
        )
        #expect(plan2.prefixCacheHit == true)
        #expect(plan2.reusedPrefixTokens == 8)
        #expect(plan2.trimmedCacheTokens == 0)
        #expect(plan2.suffixTokenIDs == [90, 100])
        #expect(plan2.prefixCacheHitRate == 0.8)
        #expect(caches2[0].offset == 8)
        feed(caches2, tokenCount: plan2.suffixTokenIDs.count)
        manager.commitEvaluatedTokens(plan2.suffixTokenIDs)
        #expect(caches2[0].offset == 10)

        // Turn 3: diverging turn -> live RotatingKVCache trim
        let turn3Prompt = [10, 20, 30, 40, 999, 1000]
        let (caches3, plan3) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: turn3Prompt,
            makeFreshCaches: makeRotatingCaches
        )
        #expect(plan3.prefixCacheHit == true)
        #expect(plan3.reusedPrefixTokens == 4)
        #expect(plan3.trimmedCacheTokens == 6)
        #expect(plan3.suffixTokenIDs == [999, 1000])
        #expect(caches3[0].offset == 4)
        feed(caches3, tokenCount: plan3.suffixTokenIDs.count)
        manager.commitEvaluatedTokens(plan3.suffixTokenIDs)
        #expect(caches3[0].offset == 6)

        // Turn 4: model switch -> clean eviction & rebuild
        let (caches4, plan4) = manager.prepareCaches(
            modelID: "model-B",
            kvBits: 4,
            promptTokenIDs: turn3Prompt,
            makeFreshCaches: makeRotatingCaches
        )
        #expect(plan4.prefixCacheHit == false)
        #expect(plan4.cacheRebuilt == true)
        #expect(plan4.suffixTokenIDs == turn3Prompt)
        #expect(caches4[0].offset == 0)

        manager.evict()
        #expect(manager.currentModelID == nil)
        #expect(manager.currentCachedTokenCount == 0)
    }
}


@Suite("HiveDeck 2.1.0 Build 212 — KV ledger alignment & prefix-reuse opt-out")
struct HiveDeckV21Build212Tests {

    @Test("Consecutive prefix reuse after a max-token stop keeps cachedTokenIDs aligned with cache offset")
    func testPrefixReuseAfterMaxTokenStopHasNoOffByOneDrift() {
        let targetRule: (Int, Int) -> Int = { pos, last in ((pos * 7 + last * 3) % 97) + 10 }
        let prompt = [1, 2, 3, 4]
        let maxTokens = 6

        let specTarget = ToyHistoryStepModel(rule: targetRule)
        let specDrafter = ToyHistoryStepModel(rule: targetRule)
        let result = InLoopSpeculativeDecoder.decode(
            promptTokens: prompt,
            target: specTarget,
            drafter: specDrafter,
            maxTokens: maxTokens,
            draftDepth: 3
        )

        #expect(result.generatedTokens.count == maxTokens)
        #expect(result.evaluatedTokenIDs.count == specTarget.cacheOffset)
        #expect(result.drafterEvaluatedTokenIDs.count == specDrafter.cacheOffset)
        #expect(result.drafterEvaluatedTokenIDs == result.evaluatedTokenIDs)
        #expect(result.evaluatedTokenIDs.count < prompt.count + result.generatedTokens.count)
        #expect(Array(result.evaluatedTokenIDs.prefix(prompt.count)) == prompt)

        let manager = LiveKVCacheSessionManager()
        let makeCaches: () -> [any KVCache] = {
            [RotatingKVCache(maxSize: 512, keep: 4, step: 64, rewindCapacity: 128)]
        }
        func feed(_ caches: [any KVCache], tokenCount: Int) {
            guard tokenCount > 0 else { return }
            let k = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
            let v = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
            for c in caches { _ = c.update(keys: k, values: v) }
        }

        let (caches1, plan1) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: prompt,
            makeFreshCaches: makeCaches
        )
        #expect(plan1.prefixCacheHit == false)
        feed(caches1, tokenCount: result.evaluatedTokenIDs.count)
        manager.commitEvaluatedTokens(result.evaluatedTokenIDs)
        #expect(manager.currentCachedTokenCount == specTarget.cacheOffset)
        #expect(manager.currentCachedTokenCount == caches1[0].offset)

        let lastGenerated = result.generatedTokens.last!
        let turn2 = prompt + result.generatedTokens + [4242]
        let (caches2, plan2) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: turn2,
            makeFreshCaches: makeCaches
        )
        #expect(plan2.prefixCacheHit == true)
        #expect(plan2.reusedPrefixTokens == result.evaluatedTokenIDs.count)
        #expect(plan2.trimmedCacheTokens == 0)
        #expect(plan2.suffixTokenIDs.first == lastGenerated)
        #expect(caches2[0].offset == result.evaluatedTokenIDs.count)
        #expect(manager.currentCachedTokenCount == caches2[0].offset)
    }

    @Test("enablePrefixReuse == false bypasses reuse on speculative and single-model cache preparation")
    func testDisabledPrefixReuseBypassesRetention() {
        let manager = LiveKVCacheSessionManager()
        let makeCaches: () -> [any KVCache] = {
            [RotatingKVCache(maxSize: 256, keep: 2, step: 32, rewindCapacity: 64)]
        }
        func feed(_ caches: [any KVCache], tokenCount: Int) {
            let k = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
            let v = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
            for c in caches { _ = c.update(keys: k, values: v) }
        }

        let prompt = [11, 12, 13, 14, 15]
        let (caches, _) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 4,
            promptTokenIDs: prompt,
            allowReuse: true,
            makeFreshCaches: makeCaches
        )
        feed(caches, tokenCount: prompt.count)
        manager.commitEvaluatedTokens(prompt)
        #expect(manager.currentCachedTokenCount == prompt.count)

        // Speculative path opt-out
        let (freshSpec, specPlan) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 4,
            promptTokenIDs: prompt + [16],
            allowReuse: false,
            makeFreshCaches: makeCaches
        )
        #expect(specPlan.prefixCacheHit == false)
        #expect(specPlan.reusedPrefixTokens == 0)
        #expect(specPlan.suffixTokenIDs == prompt + [16])
        #expect(freshSpec[0].offset == 0)
        #expect(manager.currentCachedTokenCount == 0)
        #expect(manager.currentModelID == nil)

        // Re-seed, then single-model path opt-out
        let (seed, _) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 4,
            promptTokenIDs: prompt,
            allowReuse: true,
            makeFreshCaches: makeCaches
        )
        feed(seed, tokenCount: prompt.count)
        manager.commitEvaluatedTokens(prompt)

        let (freshSingle, singlePlan) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 4,
            promptTokenIDs: prompt + [17],
            allowReuse: false,
            makeFreshCaches: makeCaches
        )
        #expect(singlePlan.prefixCacheHit == false)
        #expect(singlePlan.suffixTokenIDs == prompt + [17])
        #expect(freshSingle[0].offset == 0)
        #expect(manager.currentCachedTokenCount == 0)
        #expect(manager.currentCaches.isEmpty)
    }
}


@Suite("HiveDeck 2.1.0 Build 213 — Single-model KV ledger parity")
struct HiveDeckV21Build213Tests {
    private func makeRotating(maxSize: Int, rewind: Int) -> [any KVCache] {
        [RotatingKVCache(maxSize: maxSize, keep: 0, step: 8, rewindCapacity: rewind)]
    }

    private func feed(_ caches: [any KVCache], tokenCount: Int) {
        guard tokenCount > 0 else { return }
        let k = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
        let val = MLXArray.zeros([1, 2, tokenCount, 4], dtype: .float16)
        for c in caches { _ = c.update(keys: k, values: val) }
    }

    @Test("EOS stop trims the unyielded stop token and the next turn reuses without EOS bleed")
    func testEOSStopTrimsUnrecordedStopToken() {
        let manager = LiveKVCacheSessionManager()
        let prompt = [1, 2, 3, 4]
        let yielded = [5, 6, 7]
        let eos = 99

        let (caches, plan) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: prompt,
            makeFreshCaches: { makeRotating(maxSize: 512, rewind: 32) }
        )
        #expect(plan.prefixCacheHit == false)
        // Prompt prefill + yielded tokens + unyielded EOS fed by next().
        feed(caches, tokenCount: prompt.count + yielded.count + 1)
        #expect(caches[0].offset == prompt.count + yielded.count + 1)

        let result = manager.commitSingleModelTurn(
            liveCaches: caches,
            reusedPrefixTokens: 0,
            suffixTokenIDs: prompt,
            yieldedTokenIDs: yielded,
            stoppedOnEOS: true
        )
        #expect(result.evicted == false)
        #expect(result.trimmedExcessTokens == 1)
        #expect(result.committedTokenIDs == prompt + yielded)
        #expect(manager.currentCachedTokenIDs == prompt + yielded)
        #expect(caches[0].offset == prompt.count + yielded.count)
        #expect(manager.currentCachedTokenCount == caches[0].offset)
        #expect(!manager.currentCachedTokenIDs.contains(eos))

        let turn2 = prompt + yielded + [9, 10]
        let (caches2, plan2) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 8,
            promptTokenIDs: turn2,
            makeFreshCaches: { makeRotating(maxSize: 512, rewind: 32) }
        )
        #expect(plan2.prefixCacheHit == true)
        #expect(plan2.reusedPrefixTokens == prompt.count + yielded.count)
        #expect(plan2.trimmedCacheTokens == 0)
        #expect(plan2.suffixTokenIDs == [9, 10])
        #expect(caches2[0].offset == prompt.count + yielded.count)
        #expect(manager.currentCachedTokenCount == caches2[0].offset)
    }

    @Test(".length stop retains and commits the final yielded token")
    func testLengthStopKeepsFinalYieldedToken() {
        let manager = LiveKVCacheSessionManager()
        let prompt = [8, 9, 10]
        let yielded = [11, 12, 13, 14]

        let (caches, _) = manager.prepareCaches(
            modelID: "model-A",
            kvBits: 4,
            promptTokenIDs: prompt,
            makeFreshCaches: { makeRotating(maxSize: 512, rewind: 32) }
        )
        // next() feeds every returned token, including the final one, on a length stop.
        feed(caches, tokenCount: prompt.count + yielded.count)
        let result = manager.commitSingleModelTurn(
            liveCaches: caches,
            reusedPrefixTokens: 0,
            suffixTokenIDs: prompt,
            yieldedTokenIDs: yielded,
            stoppedOnEOS: false
        )
        #expect(result.evicted == false)
        #expect(result.trimmedExcessTokens == 0)
        #expect(result.committedTokenIDs == prompt + yielded)
        #expect(manager.currentCachedTokenIDs.last == yielded.last)
        #expect(caches[0].offset == prompt.count + yielded.count)
        #expect(manager.currentCachedTokenCount == caches[0].offset)
    }

    @Test("Rotated caches keep exact offset and ledger parity on EOS and length stops")
    func testRotatedCacheParityOnEOSAndLength() {
        func run(eos: Bool) {
            let manager = LiveKVCacheSessionManager()
            let prompt = Array(1...40)
            let yielded = [21, 22, 23]
            let (caches, _) = manager.prepareCaches(
                modelID: "model-rot",
                kvBits: 8,
                promptTokenIDs: prompt,
                makeFreshCaches: { makeRotating(maxSize: 8, rewind: 16) }
            )
            let extra = eos ? 1 : 0
            let total = prompt.count + yielded.count + extra
            for _ in 0..<total { feed(caches, tokenCount: 1) }
            #expect(caches[0].offset > (caches[0].maxSize ?? 0))
            #expect(caches[0].evictedTokenCount > 0)

            let result = manager.commitSingleModelTurn(
                liveCaches: caches,
                reusedPrefixTokens: 0,
                suffixTokenIDs: prompt,
                yieldedTokenIDs: yielded,
                stoppedOnEOS: eos
            )
            #expect(result.evicted == false)
            #expect(result.trimmedExcessTokens == extra)
            #expect(manager.currentCachedTokenIDs == prompt + yielded)
            #expect(caches[0].offset == prompt.count + yielded.count)
            #expect(manager.currentCachedTokenCount == caches[0].offset)
            #expect(caches[0].evictedTokenCount > 0)
        }
        run(eos: true)
        run(eos: false)
    }
}


@Suite("HiveDeck 2.1.0 Build 214 — Production rotated rewind and quantized KV reuse")
struct HiveDeckV21Build214Tests {
    private func feed(_ caches: [any KVCache], tokenCount: Int, dim: Int = 4) {
        guard tokenCount > 0 else { return }
        let k = MLXArray.zeros([1, 2, tokenCount, dim], dtype: .float16)
        let val = MLXArray.zeros([1, 2, tokenCount, dim], dtype: .float16)
        for c in caches { _ = c.update(keys: k, values: val) }
    }

    private func feedOneByOne(_ caches: [any KVCache], tokenCount: Int, dim: Int = 4) {
        for _ in 0..<tokenCount { feed(caches, tokenCount: 1, dim: dim) }
    }

    @Test("Production rotating caches carry the shared rewind reserve and trim a post-wrap EOS token")
    func testProductionRotatedPostWrapEOSTrimAndReuse() {
        let manager = LiveKVCacheSessionManager()
        let prompt = Array(1...40)
        let yielded = [21, 22, 23]
        let (caches, plan) = manager.prepareCaches(
            modelID: "model-rot",
            kvBits: 8,
            promptTokenIDs: prompt,
            makeFreshCaches: { [ProductionKVCacheFactory.makeRotatingCache(maxSize: 8, keep: 4)] }
        )
        #expect(plan.prefixCacheHit == false)
        let rotating = caches[0] as? RotatingKVCache
        #expect(rotating != nil)
        #expect(rotating?.rewindCapacity == ProductionKVCacheFactory.rewindReserveTokens)
        #expect(ProductionKVCacheFactory.rewindReserveTokens > 0)

        let total = prompt.count + yielded.count + 1 // unyielded EOS
        feedOneByOne(caches, tokenCount: total)
        #expect(caches[0].offset > (caches[0].maxSize ?? 0))
        #expect(caches[0].evictedTokenCount > 0)
        #expect(caches[0].maxTrimCount >= 1)

        let result = manager.commitSingleModelTurn(
            liveCaches: caches,
            reusedPrefixTokens: 0,
            suffixTokenIDs: prompt,
            yieldedTokenIDs: yielded,
            stoppedOnEOS: true
        )
        #expect(result.evicted == false)
        #expect(result.trimmedExcessTokens == 1)
        #expect(manager.currentCachedTokenIDs == prompt + yielded)
        #expect(caches[0].offset == prompt.count + yielded.count)
        #expect(manager.currentCachedTokenCount == caches[0].offset)

        let turn2 = prompt + yielded + [9, 10]
        let (caches2, plan2) = manager.prepareCaches(
            modelID: "model-rot",
            kvBits: 8,
            promptTokenIDs: turn2,
            makeFreshCaches: { [ProductionKVCacheFactory.makeRotatingCache(maxSize: 8, keep: 4)] }
        )
        #expect(plan2.prefixCacheHit == true)
        #expect(plan2.reusedPrefixTokens == prompt.count + yielded.count)
        #expect(plan2.trimmedCacheTokens == 0)
        #expect(plan2.suffixTokenIDs == [9, 10])
        #expect(caches2[0].offset == prompt.count + yielded.count)
        #expect(caches2[0].evictedTokenCount > 0)
        #expect(ObjectIdentifier(caches2[0] as AnyObject) == ObjectIdentifier(caches[0] as AnyObject))
    }

    @Test("Wrapped rotating cache rewinds a divergent prefix only within the rewind reserve")
    func testProductionRotatedDivergenceWithinReserve() {
        let manager = LiveKVCacheSessionManager()
        let prompt = Array(1...30)
        let yielded = [31, 32, 33, 34]
        let (caches, _) = manager.prepareCaches(
            modelID: "model-rot",
            kvBits: 8,
            promptTokenIDs: prompt,
            makeFreshCaches: { [ProductionKVCacheFactory.makeRotatingCache(maxSize: 8, keep: 4)] }
        )
        feedOneByOne(caches, tokenCount: prompt.count + yielded.count)
        #expect(caches[0].evictedTokenCount > 0)
        manager.commitSingleModelTurn(
            liveCaches: caches,
            reusedPrefixTokens: 0,
            suffixTokenIDs: prompt,
            yieldedTokenIDs: yielded,
            stoppedOnEOS: false
        )
        let shared = Array((prompt + yielded).prefix(prompt.count + yielded.count - 2))
        let diverged = shared + [77, 78]
        let (_, plan) = manager.prepareCaches(
            modelID: "model-rot",
            kvBits: 8,
            promptTokenIDs: diverged,
            makeFreshCaches: { [ProductionKVCacheFactory.makeRotatingCache(maxSize: 8, keep: 4)] }
        )
        #expect(plan.prefixCacheHit == true)
        #expect(plan.trimmedCacheTokens == 2)
        #expect(plan.reusedPrefixTokens == shared.count)
        #expect(manager.currentCachedTokenCount == shared.count)
    }

    @Test("Quantized kvBits 4 and 8 caches are adopted and reused on the next turn")
    func testQuantizedCommitAndReuse() throws {
        for bits in [4, 8] {
            let manager = LiveKVCacheSessionManager()
            let prompt = [1, 2, 3, 4, 5]
            let yielded = [6, 7, 8]
            let original: [any KVCache] = [KVCacheSimple()]
            let (prepared, _) = manager.prepareCaches(
                modelID: "model-q",
                kvBits: bits,
                promptTokenIDs: prompt,
                makeFreshCaches: { original }
            )
            feed(prepared, tokenCount: prompt.count, dim: 64)

            // Quantization replaces the cache object inside the generator's array copy.
            let simple = KVCacheSimple()
            feed([simple], tokenCount: prompt.count, dim: 64)
            let q = try simple.toQuantized(groupSize: 64, bits: bits)
            let extra = yielded.count + 1
            let k = MLXArray.zeros([1, 2, extra, 64], dtype: .float16)
            let val = MLXArray.zeros([1, 2, extra, 64], dtype: .float16)
            _ = q.updateQuantized(keys: k, values: val)
            let quantized: [any KVCache] = [q]
            #expect(quantized[0].offset == prompt.count + yielded.count + 1)
            #expect(quantized[0] is QuantizedKVCache)

            let result = manager.commitSingleModelTurn(
                liveCaches: quantized,
                reusedPrefixTokens: 0,
                suffixTokenIDs: prompt,
                yieldedTokenIDs: yielded,
                stoppedOnEOS: true
            )
            #expect(result.evicted == false)
            #expect(result.trimmedExcessTokens == 1)
            #expect(quantized[0].offset == prompt.count + yielded.count)
            #expect(manager.currentCaches.first is QuantizedKVCache)
            #expect((manager.currentCaches.first as? QuantizedKVCache)?.bits == bits)

            let turn2 = prompt + yielded + [11]
            let (reused, plan2) = manager.prepareCaches(
                modelID: "model-q",
                kvBits: bits,
                promptTokenIDs: turn2,
                makeFreshCaches: { [KVCacheSimple()] }
            )
            #expect(plan2.prefixCacheHit == true)
            #expect(plan2.reusedPrefixTokens == prompt.count + yielded.count)
            #expect(plan2.suffixTokenIDs == [11])
            #expect(reused.first is QuantizedKVCache)
            #expect(reused[0].offset == prompt.count + yielded.count)
            #expect(ObjectIdentifier(reused[0] as AnyObject) == ObjectIdentifier(quantized[0] as AnyObject))
        }
    }
}


private final class MirrorInspectorProbe: Module, LanguageModel {
    func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        [KVCacheSimple()]
    }

    func prepare(
        _ input: LMInput,
        cache: [KVCache],
        state: LMOutput.State?,
        prefill: PrefillParameters
    ) throws -> PrepareResult {
        .tokens(input.text)
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        MLXArray.zeros([1, 1, 4])
    }
}

extension HiveDeckV21Build214Tests {
    @Test("TokenIterator reflection exposes the live cache array after construction")
    func testLiveCacheInspectorSeesIteratorCaches() throws {
        let model = MirrorInspectorProbe()
        let cache: [any KVCache] = [KVCacheSimple()]
        let iterator = try TokenIterator(
            input: LMInput(tokens: MLXArray([Int32(1), 2, 3])),
            model: model,
            cache: cache,
            parameters: GenerateParameters(maxTokens: 1)
        )
        let live = LiveKVCacheInspector.caches(of: iterator)
        #expect(live != nil)
        #expect(live?.count == 1)
        if let live, let first = live.first {
            #expect(ObjectIdentifier(first as AnyObject) == ObjectIdentifier(cache[0] as AnyObject))
        }
    }
}


private final class ProductionAttentionCacheModel: Module, LanguageModel, KVCacheDimensionProvider {
    var kvHeads: [Int] { [2, 2] }

    func prepare(
        _ input: LMInput,
        cache: [KVCache],
        state: LMOutput.State?,
        prefill: PrefillParameters
    ) throws -> PrepareResult {
        .tokens(input.text)
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        MLXArray.zeros([1, 1, 4])
    }
}

@Suite("HiveDeck 2.1.0 Build 215 — Unified production KV configuration")
struct HiveDeckV21Build215Tests {
    private func workerStyleParameters(kvBits: Int?, maxKVSize: Int?) -> GenerateParameters {
        var params = GenerateParameters(maxTokens: 4, temperature: 0)
        params.kvBits = kvBits
        params.kvGroupSize = 64
        params.quantizedKVStart = 0
        params.maxKVSize = maxKVSize
        return params
    }

    private func assertUnified(
        kvBits: Int?,
        maxKVSize: Int?
    ) throws {
        let model = ProductionAttentionCacheModel()
        let raw = workerStyleParameters(kvBits: kvBits, maxKVSize: maxKVSize)
        let unified = ProductionKVCacheFactory.parametersWithRewindReserve(raw)
        #expect(unified.maxKVSize == nil)
        #expect(unified.kvBits == nil)
        #expect(unified.kvGroupSize == 64)
        #expect(unified.quantizedKVStart == 0)
        #expect(unified.kvScheme == nil)
        #expect(unified.kvCache?.rewind?.maxTokens == ProductionKVCacheFactory.rewindReserveTokens)
        if let maxKVSize {
            #expect(unified.kvCache?.capacity?.maxTokens == maxKVSize)
        } else {
            #expect(unified.kvCache?.capacity == nil)
        }
        if let kvBits {
            let expected = try AffineKVCacheConfiguration(bits: kvBits, groupSize: 64, compressionStart: 0)
            #expect(unified.kvCache?.strategy == .affine(expected))
        } else {
            #expect(unified.kvCache?.strategy == .fullPrecision)
        }

        let caches = try ProductionKVCacheFactory.makeCaches(model: model, parameters: raw)
        #expect(!caches.isEmpty)
        if maxKVSize != nil {
            for cache in caches {
                let rotating = try #require(cache as? RotatingKVCache)
                #expect(rotating.rewindCapacity == 8)
                #expect(rotating.maxSize == maxKVSize)
            }
        } else {
            for cache in caches {
                #expect(cache is KVCacheSimple)
            }
        }

        let iterator = try TokenIterator(
            input: LMInput(tokens: MLXArray([Int32(1), 2, 3])),
            model: model,
            cache: caches,
            parameters: unified
        )
        #expect(LiveKVCacheInspector.caches(of: iterator)?.count == caches.count)
    }

    @Test("kvBits 4 with maxKVSize 128 allocates rotating caches with rewind 8")
    func testKVBits4WithCapacity() throws {
        try assertUnified(kvBits: 4, maxKVSize: 128)
    }

    @Test("kvBits 8 with maxKVSize 128 allocates rotating caches with rewind 8")
    func testKVBits8WithCapacity() throws {
        try assertUnified(kvBits: 8, maxKVSize: 128)
    }

    @Test("kvBits nil with maxKVSize 128 allocates rotating caches with rewind 8")
    func testKVBitsNilWithCapacity() throws {
        try assertUnified(kvBits: nil, maxKVSize: 128)
    }

    @Test("kvBits 4 without maxKVSize keeps full caches and unified affine config")
    func testKVBits4WithoutCapacity() throws {
        try assertUnified(kvBits: 4, maxKVSize: nil)
    }

    @Test("kvBits nil without maxKVSize keeps full caches and full-precision config")
    func testKVBitsNilWithoutCapacity() throws {
        try assertUnified(kvBits: nil, maxKVSize: nil)
    }
}
