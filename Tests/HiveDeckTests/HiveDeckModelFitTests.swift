import Foundation
import Testing
@testable import HiveDeckCore
@testable import HiveDeckModelFit
@testable import HiveDeckMLX
@testable import HiveDeckUI

@Suite("HiveDeck 2.4.0 Model-Fit Advisor & Per-Reply Metrics")
struct HiveDeckModelFitTests {

    private func makeHardware(
        nodeID: String = "node-1",
        displayName: String = "Node-A",
        chipName: String = "Apple M4 Pro",
        ramGB: Double = 24,
        metalGB: Double = 17.3,
        availGB: Double = 20.0,
        swapGB: Double = 0.2,
        pressure: FitMemoryPressure = .normal,
        thermal: ThermalLevel = .nominal,
        localModelsEnabled: Bool = true,
        isOnline: Bool = true,
        timestamp: Date = Date(),
        loadedModelID: String? = nil,
        loadedModelGB: Double? = nil
    ) -> ModelFitHardwareSnapshot {
        let gib: Double = 1_073_741_824.0
        return ModelFitHardwareSnapshot(
            schemaVersion: 1,
            nodeID: nodeID,
            displayName: displayName,
            chipName: chipName,
            metalDeviceName: chipName,
            physicalRAMBytes: UInt64(ramGB * gib),
            metalRecommendedWorkingSetBytes: UInt64(metalGB * gib),
            availableMemoryBytes: UInt64(availGB * gib),
            swapUsedBytes: UInt64(swapGB * gib),
            memoryPressure: pressure,
            thermalState: thermal,
            localModelsEnabled: localModelsEnabled,
            isOnline: isOnline,
            timestamp: timestamp,
            currentlyLoadedModelID: loadedModelID,
            currentlyLoadedModelMemoryGB: loadedModelGB
        )
    }

    @Test("Fit categories: fits, tight, does not fit, and unknown (offline & stale >60s)")
    func fitCategoriesAndStaleHandling() {
        let now = Date()
        let hw24 = makeHardware(ramGB: 24, metalGB: 17.28, availGB: 20.0, timestamp: now)
        let catalog = MLXModelDescriptor.curatedCatalog.map { $0.toFitCatalogSpec() }

        // 4B model (~3.1 GB) fits comfortably on 24 GB Mac (<= 80% of 17.28 GB)
        let small = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen3.5-4B-MLX-4bit").toFitCatalogSpec()
        let fitSmall = ModelFitCalculator.assess(model: small, hardware: hw24, contextTokens: 8192, kvBits: 4, catalog: catalog, now: now)
        #expect(fitSmall.category == .fits)
        #expect(fitSmall.allowsLoad)
        #expect(fitSmall.speedEstimate?.source == .estimated)

        // 27B model (~16.07 GB weights + KV + workspace -> ~16.9 GB) is >80% and <=100% of 17.28 GB -> Tight
        let flagship = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen3.8-27B-4bit").toFitCatalogSpec()
        let fitTight = ModelFitCalculator.assess(model: flagship, hardware: hw24, contextTokens: 8192, kvBits: 4, catalog: catalog, now: now)
        #expect(fitTight.category == .tight)
        #expect(fitTight.allowsLoad)
        #expect(!fitTight.suggestions.isEmpty)

        // 70B model (~39.71 GB) exceeds 17.28 GB budget -> Does not fit
        let giant = MLXModelDescriptor.descriptor(for: "mlx-community/Llama-3.3-70B-Instruct-4bit").toFitCatalogSpec()
        let fitNo = ModelFitCalculator.assess(model: giant, hardware: hw24, contextTokens: 8192, kvBits: 4, catalog: catalog, now: now)
        #expect(fitNo.category == .doesNotFit)
        #expect(!fitNo.allowsLoad)
        #expect(!fitNo.suggestions.isEmpty)

        // Offline Mac -> Unknown (never shows cached fit as current)
        let offlineHW = makeHardware(isOnline: false, timestamp: now)
        let fitOffline = ModelFitCalculator.assess(model: small, hardware: offlineHW, now: now)
        #expect(fitOffline.category == .unknown)
        #expect(fitOffline.speedEstimate == nil)

        // Stale telemetry (>60s old) -> Unknown
        let staleHW = makeHardware(timestamp: now.addingTimeInterval(-65))
        let fitStale = ModelFitCalculator.assess(model: small, hardware: staleHW, now: now)
        #expect(fitStale.category == .unknown)
        #expect(fitStale.reason.contains("60s"))
    }

    @Test("Exclusion uses capability flag, never hostnames")
    func capabilityFlagExclusion() {
        let now = Date()
        let small = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen3.5-4B-MLX-4bit").toFitCatalogSpec()

        let disabledHW = makeHardware(
            nodeID: "node-excluded",
            displayName: "Generic-Workstation",
            chipName: "Apple M4 Max",
            ramGB: 64,
            metalGB: 46,
            availGB: 50,
            localModelsEnabled: false,
            timestamp: now
        )
        let excluded = ModelFitCalculator.assess(model: small, hardware: disabledHW, now: now)
        #expect(excluded.category == .excludedByPolicy)
        #expect(!excluded.allowsLoad)
        #expect(excluded.speedEstimate == nil)

        let enabledHW = makeHardware(
            nodeID: "node-enabled",
            displayName: "Any-Name-Node",
            chipName: "Apple M1",
            ramGB: 16,
            metalGB: 11.5,
            availGB: 13.0,
            localModelsEnabled: true,
            timestamp: now
        )
        let allowed = ModelFitCalculator.assess(model: small, hardware: enabledHW, now: now)
        #expect(allowed.category == .fits)
    }

    @Test("Boundary math: 80% fits/tight, 2 GB swap cap, unsupported arch, and loaded-once accounting")
    func boundariesAndBudgetMath() {
        let now = Date()
        let gib: Double = 1_073_741_824.0

        // Swap at 2.0 GB -> Does not fit even for tiny model
        let highSwapHW = makeHardware(ramGB: 24, metalGB: 17.28, availGB: 19.0, swapGB: 2.0, timestamp: now)
        let tiny = ModelFitCatalogSpec(
            modelID: "test/tiny-4bit",
            displayName: "Tiny 2B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 1.5,
            kvBytesPerTokenFP16: 16384
        )
        let swapBlocked = ModelFitCalculator.assess(model: tiny, hardware: highSwapHW, now: now)
        #expect(swapBlocked.category == .doesNotFit)
        #expect(swapBlocked.reason.contains("2.0 GB"))

        // Unsupported architecture -> Does not fit
        let unsupported = ModelFitCatalogSpec(
            modelID: "test/unsupported",
            displayName: "Unsupported Model",
            quantization: "4-bit",
            estimatedMemoryGB: 2.0,
            supportedMLXArchitecture: false
        )
        let hw24 = makeHardware(ramGB: 24, metalGB: 17.28, availGB: 20.0, timestamp: now)
        let archBlocked = ModelFitCalculator.assess(model: unsupported, hardware: hw24, now: now)
        #expect(archBlocked.category == .doesNotFit)
        #expect(archBlocked.reason.contains("Unsupported"))

        // Already-loaded model counted only once when reassessing the same model
        let hwAlreadyLoaded = makeHardware(
            ramGB: 24,
            metalGB: 17.28,
            availGB: 8.0,
            timestamp: now,
            loadedModelID: "test/loaded-10gb",
            loadedModelGB: 10.0
        )
        let budgetSame = ModelFitCalculator.usableBudgetGB(hardware: hwAlreadyLoaded, reassessingModelID: "test/loaded-10gb")
        let budgetOther = ModelFitCalculator.usableBudgetGB(hardware: hwAlreadyLoaded, reassessingModelID: "test/other")
        #expect(budgetSame > budgetOther)
        #expect(budgetSame >= 15.0)

        // Exact 80% boundary check
        let customSpec = ModelFitCatalogSpec(
            modelID: "test/exact",
            displayName: "Exact",
            quantization: "4-bit",
            estimatedMemoryGB: 8.0,
            weightsBytes: UInt64(8.0 * gib),
            kvBytesPerTokenFP16: 0
        )
        // usable budget = 11.52 GB on 16 GB Mac -> 8.0 + 0.32 workspace = 8.32 GB <= 9.216 GB (80%) -> fits
        let hw16 = makeHardware(ramGB: 16, metalGB: 11.52, availGB: 14.0, timestamp: now)
        #expect(ModelFitCalculator.assess(model: customSpec, hardware: hw16, contextTokens: 4096, kvBits: 4, now: now).category == .fits)
    }

    @Test("MoE vs dense speed & memory, quantization variants, unknown chip fallback, and calibration blending")
    func moeQuantizationAndCalibration() {
        let now = Date()
        let hw = makeHardware(chipName: "Apple M4 Pro", ramGB: 64, metalGB: 46, availGB: 50, timestamp: now)

        let dense30B = ModelFitCatalogSpec(
            modelID: "test/dense-30b-4bit",
            displayName: "Dense 30B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 17.0,
            totalParametersBillions: 30,
            activeParametersBillions: 30,
            isMoE: false
        )
        let moe30B = ModelFitCatalogSpec(
            modelID: "test/moe-30b-a3b-4bit",
            displayName: "MoE 30B-A3B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 17.0,
            totalParametersBillions: 30,
            activeParametersBillions: 3,
            isMoE: true
        )
        let denseRes = ModelFitCalculator.assess(model: dense30B, hardware: hw, contextTokens: 8192, kvBits: 4, now: now)
        let moeRes = ModelFitCalculator.assess(model: moe30B, hardware: hw, contextTokens: 8192, kvBits: 4, now: now)

        // Both require full weights in memory (MoE includes all experts)
        #expect(abs(denseRes.weightsGB - moeRes.weightsGB) < 0.01)
        // MoE decodes significantly faster because only active parameters are read per token
        #expect((moeRes.speedEstimate?.minTokPerSec ?? 0) > (denseRes.speedEstimate?.maxTokPerSec ?? 0))

        // Quantization variant: 8-bit KV cache uses more memory than 4-bit KV cache
        let kv4 = ModelFitCalculator.assess(model: dense30B, hardware: hw, contextTokens: 16384, kvBits: 4, now: now)
        let kv8 = ModelFitCalculator.assess(model: dense30B, hardware: hw, contextTokens: 16384, kvBits: 8, now: now)
        #expect(kv8.kvCacheGB > kv4.kvCacheGB)

        // Unknown chip falls back to catalog range marked as rough estimate
        let unknownChipHW = makeHardware(chipName: "Future Silicon X99", ramGB: 64, metalGB: 46, availGB: 50, timestamp: now)
        let fallbackModel = ModelFitCatalogSpec(
            modelID: "test/fallback",
            displayName: "Fallback 7B · 4-bit",
            quantization: "4-bit",
            estimatedMemoryGB: 4.5,
            fallbackMinTokPerSec: 40,
            fallbackMaxTokPerSec: 60
        )
        let unknownSpeed = ModelFitCalculator.estimateSpeed(model: fallbackModel, hardware: unknownChipHW, contextTokens: 8192)
        #expect(unknownSpeed.isRoughEstimate)
        #expect(unknownSpeed.source == .estimated)
        #expect(unknownSpeed.sourceLabel == "Estimated (rough)")

        // Thermal throttling lowers expected speed
        let seriousHW = makeHardware(chipName: "Apple M4 Pro", ramGB: 64, metalGB: 46, availGB: 50, thermal: .serious, timestamp: now)
        let nominalSpeed = ModelFitCalculator.estimateSpeed(model: dense30B, hardware: hw, contextTokens: 8192)
        let hotSpeed = ModelFitCalculator.estimateSpeed(model: dense30B, hardware: seriousHW, contextTokens: 8192)
        #expect(hotSpeed.maxTokPerSec < nominalSpeed.maxTokPerSec)

        // SpeedCalibrationStore: blends after >= 3 samples and caps at 20 samples
        let store = SpeedCalibrationStore(storageURL: nil)
        store.record(chipName: "Apple M4 Pro", modelID: dense30B.modelID, quantization: "4-bit", contextTokens: 8192, decodeTokPerSec: 31.0)
        store.record(chipName: "Apple M4 Pro", modelID: dense30B.modelID, quantization: "4-bit", contextTokens: 8192, decodeTokPerSec: 33.0)
        // Still only 2 samples -> Estimated
        let preBlend = ModelFitCalculator.estimateSpeed(model: dense30B, hardware: hw, contextTokens: 8192, calibrationStore: store)
        #expect(preBlend.source == .estimated)

        store.record(chipName: "Apple M4 Pro", modelID: dense30B.modelID, quantization: "4-bit", contextTokens: 8192, decodeTokPerSec: 35.0)
        let postBlend = ModelFitCalculator.estimateSpeed(model: dense30B, hardware: hw, contextTokens: 8192, calibrationStore: store)
        #expect(postBlend.source == .basedOnRecentReplies)
        #expect(postBlend.sampleCount == 3)

        // Cap at 20 samples
        for i in 0..<25 {
            store.record(chipName: "Apple M4 Pro", modelID: dense30B.modelID, quantization: "4-bit", contextTokens: 8192, decodeTokPerSec: 30.0 + Double(i % 5))
        }
        #expect(store.totalSampleCount == 20)
        store.clear()
        #expect(store.totalSampleCount == 0)
    }

    @Test("LoadGatePolicy: runtime guard remains authoritative; advisor can only be more conservative")
    func loadGateConservatism() {
        let now = Date()
        let hw = makeHardware(ramGB: 24, metalGB: 17.28, availGB: 20.0, timestamp: now)
        let small = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen3.5-4B-MLX-4bit").toFitCatalogSpec()
        let fitOK = ModelFitCalculator.assess(model: small, hardware: hw, now: now)
        #expect(fitOK.category == .fits)

        // Runtime guard blocks -> MUST stay blocked even when advisor says Fits
        let guardBlocks = LoadGatePolicy.evaluate(
            runtimeGuardAllowed: false,
            runtimeGuardReason: "Blocked by runtime guard",
            fitResult: fitOK
        )
        #expect(!guardBlocks.allowed)
        #expect(guardBlocks.blockedByRuntimeGuard)

        // Runtime guard allows, but advisor says Does not fit -> blocked conservatively
        let giant = MLXModelDescriptor.descriptor(for: "mlx-community/Llama-3.3-70B-Instruct-4bit").toFitCatalogSpec()
        let fitBlocked = ModelFitCalculator.assess(model: giant, hardware: hw, now: now)
        let advisorBlocks = LoadGatePolicy.evaluate(
            runtimeGuardAllowed: true,
            runtimeGuardReason: "Guard allowed",
            fitResult: fitBlocked
        )
        #expect(!advisorBlocks.allowed)
        #expect(advisorBlocks.blockedByFitAdvisor)

        // Runtime guard allows, but capability flag is off -> blocked conservatively
        let disabledHW = makeHardware(localModelsEnabled: false, timestamp: now)
        let fitExcluded = ModelFitCalculator.assess(model: small, hardware: disabledHW, now: now)
        let policyBlocks = LoadGatePolicy.evaluate(
            runtimeGuardAllowed: true,
            runtimeGuardReason: "Guard allowed",
            fitResult: fitExcluded
        )
        #expect(!policyBlocks.allowed)
        #expect(policyBlocks.blockedByFitAdvisor)
    }

    @Test("ChatTurnMetrics backward-compatible old-format decode and formatting edge cases")
    func chatTurnMetricsDecodeAndFormatting() throws {
        // Old-format JSON without schemaVersion, contextUsedTokens, contextLimitTokens, status
        let oldJSON = """
        {
          "decodeTokPerSec": 48.2,
          "prefillTokPerSec": 350.0,
          "tokensGenerated": 52,
          "prefixCacheHitRate": 0.65,
          "deviceName": "Apple M4 Pro",
          "ttftMs": 140,
          "wiredVRAMPercent": 55,
          "kvCacheMB": 192
        }
        """.data(using: .utf8)!

        let decodedOld = try JSONDecoder().decode(ChatTurnMetrics.self, from: oldJSON)
        #expect(decodedOld.decodeTokPerSec == 48.2)
        #expect(decodedOld.tokensGenerated == 52)
        #expect(decodedOld.contextUsedTokens == nil)
        #expect(decodedOld.contextLimitTokens == nil)
        #expect(decodedOld.formattedContextUsage == "—")
        #expect(decodedOld.formattedTokPerSec == "48.2 tok/s")
        #expect(decodedOld.formattedTTFT == "140 ms TTFT")

        // New-format JSON matching PLAN.md schema
        let planJSON = """
        {
          "schemaVersion": 1,
          "decodeTokensPerSecond": 42.6,
          "prefillTokensPerSecond": 310.0,
          "timeToFirstTokenMs": 480,
          "queueMs": 0,
          "loadMs": 0,
          "promptTokens": 2140,
          "generatedTokens": 386,
          "contextUsedTokens": 2526,
          "contextLimitTokens": 8192,
          "truncatedTokens": 0,
          "status": "completed"
        }
        """.data(using: .utf8)!

        let decodedPlan = try JSONDecoder().decode(ChatTurnMetrics.self, from: planJSON)
        #expect(decodedPlan.schemaVersion == 1)
        #expect(decodedPlan.decodeTokPerSec == 42.6)
        #expect(decodedPlan.ttftMs == 480)
        #expect(decodedPlan.contextUsedTokens == 2526)
        #expect(decodedPlan.contextLimitTokens == 8192)
        #expect(decodedPlan.status == .completed)
        #expect(decodedPlan.formattedContextUsage == "2,526 / 8,192 ctx (31%)")

        // Fewer than 2 generated tokens -> "—" (never divide by zero)
        let singleToken = ChatTurnMetrics(
            decodeTokPerSec: 99.0,
            prefillTokPerSec: 120.0,
            tokensGenerated: 1,
            prefixCacheHitRate: 0,
            deviceName: "Apple M4",
            ttftMs: 95
        )
        #expect(singleToken.formattedTokPerSec == "—")
    }

    @Test("SwarmNode backward-compatible decode defaults localModelsEnabled to true")
    func swarmNodeBackwardCompatibleDecode() throws {
        let node = SwarmNode(
            displayName: "Node-Legacy",
            chipName: "Apple M4",
            memoryTotalGB: 24,
            hostAddress: "node-legacy.local"
        )
        let data = try JSONEncoder().encode(node)
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        obj.removeValue(forKey: "localModelsEnabled")
        let strippedData = try JSONSerialization.data(withJSONObject: obj)
        let decoded = try JSONDecoder().decode(SwarmNode.self, from: strippedData)
        #expect(decoded.localModelsEnabled == true)
    }
}
