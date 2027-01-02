import Foundation
import HiveDeckCore

/// Pure, UI-independent Apple Silicon model-fit and speed estimator.
/// Designed so it can move into a shared Swift package without HiveDeck UI or MLX dependencies.
public enum ModelFitCalculator {
    /// Telemetry older than 60 seconds is treated as stale -> Unknown.
    public static let maxTelemetryAgeSeconds: TimeInterval = 60.0
    /// Swap hard ceiling (2.0 GB).
    public static let maxSwapGB: Double = 2.0
    /// Fits threshold: peak memory <= 80% of usable budget.
    public static let fitsBudgetFraction: Double = 0.80

    /// Computes usable unified memory budget in GB:
    /// smallest of:
    /// 1) Metal recommendedMaxWorkingSetSize
    /// 2) 72% of physical RAM
    /// 3) currently available memory minus an OS/app reserve
    /// minus memory-pressure and swap penalties.
    /// If the assessed model is already loaded by HiveDeck on this Mac, its footprint is counted only once.
    public static func usableBudgetGB(
        hardware: ModelFitHardwareSnapshot,
        reassessingModelID: String? = nil
    ) -> Double {
        let physGB = max(0, hardware.physicalRAMGB)
        guard physGB > 0 else { return 0 }

        let cap72 = physGB * 0.72
        let metalCap = hardware.metalWorkingSetGB > 0 ? hardware.metalWorkingSetGB : cap72
        let osReserveGB = min(2.0, max(1.0, physGB * 0.08))

        var availGB = hardware.availableMemoryGB
        if let loadedID = hardware.currentlyLoadedModelID,
           let targetID = reassessingModelID,
           loadedID == targetID,
           let loadedGB = hardware.currentlyLoadedModelMemoryGB,
           loadedGB > 0 {
            availGB += loadedGB
        }
        let availCap = max(0, availGB - osReserveGB)

        let baseBudget = min(metalCap, cap72, availCap)

        let swapPenalty = max(0.0, hardware.swapUsedGB - 2.0) * 0.5
        let pressurePenalty: Double
        switch hardware.memoryPressure {
        case .normal: pressurePenalty = 0.0
        case .warn: pressurePenalty = 1.5
        case .critical: pressurePenalty = 4.0
        }

        let finalBudget = max(0.0, baseBudget - swapPenalty - pressurePenalty)
        return (finalBudget * 100).rounded() / 100.0
    }

    /// Runtime activation / graph workspace overhead in GB.
    public static func runtimeWorkspaceGB(for weightsGB: Double) -> Double {
        let raw = max(0.15, min(0.45, weightsGB * 0.015))
        return (raw * 100).rounded() / 100.0
    }

    /// Assesses a single model on a single Mac.
    public static func assess(
        model: ModelFitCatalogSpec,
        hardware: ModelFitHardwareSnapshot,
        contextTokens: Int? = nil,
        kvBits: Int = 4,
        draftModel: ModelFitCatalogSpec? = nil,
        catalog: [ModelFitCatalogSpec] = [],
        calibrationStore: SpeedCalibrationStore? = nil,
        now: Date = Date()
    ) -> ModelFitResult {
        let ctx = max(512, min(contextTokens ?? model.recommendedContextTokens, model.maxContextTokens))
        let weightsGB = (model.resolvedWeightsGB * 100).rounded() / 100.0
        let kvGB = (model.estimatedKVCacheGB(contextTokens: ctx, kvBits: kvBits) * 100).rounded() / 100.0
        let draftGB = ((draftModel?.resolvedWeightsGB ?? 0.0) * 100).rounded() / 100.0
        let workspaceGB = runtimeWorkspaceGB(for: weightsGB)
        let peakGB = ((weightsGB + kvGB + draftGB + workspaceGB) * 100).rounded() / 100.0

        // 1. Policy exclusion (capability flag only, never hostnames)
        if !hardware.localModelsEnabled {
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .excludedByPolicy,
                usableBudgetGB: 0,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: 0,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: nil,
                reason: "Local models are disabled on this Mac.",
                suggestions: []
            )
        }

        // 2. Offline or stale telemetry (> 60s) -> Unknown
        let age = now.timeIntervalSince(hardware.timestamp)
        if !hardware.isOnline {
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .unknown,
                usableBudgetGB: 0,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: 0,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: nil,
                reason: "Mac is offline.",
                suggestions: []
            )
        }

        if age > maxTelemetryAgeSeconds || hardware.physicalRAMBytes == 0 {
            let reason = hardware.physicalRAMBytes == 0
                ? "Hardware telemetry unavailable."
                : "Telemetry is older than 60s (\(Int(age))s ago)."
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .unknown,
                usableBudgetGB: 0,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: 0,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: nil,
                reason: reason,
                suggestions: []
            )
        }

        let budgetGB = usableBudgetGB(hardware: hardware, reassessingModelID: model.modelID)
        let headroomGB = ((budgetGB - peakGB) * 100).rounded() / 100.0

        // 3. Unsupported MLX architecture -> Does not fit
        if !model.supportedMLXArchitecture {
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .doesNotFit,
                usableBudgetGB: budgetGB,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: headroomGB,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: nil,
                reason: "Unsupported MLX architecture.",
                suggestions: buildSuggestions(model: model, hardware: hardware, budgetGB: budgetGB, ctx: ctx, kvBits: kvBits, draftGB: draftGB, catalog: catalog)
            )
        }

        // 4. Swap at or above 2.0 GB cap -> Does not fit
        if hardware.swapUsedGB >= maxSwapGB {
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .doesNotFit,
                usableBudgetGB: budgetGB,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: headroomGB,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: nil,
                reason: String(format: "Swap reached %.2f GB (2.0 GB limit).", hardware.swapUsedGB),
                suggestions: []
            )
        }

        let speed = estimateSpeed(
            model: model,
            hardware: hardware,
            contextTokens: ctx,
            calibrationStore: calibrationStore
        )

        // 5. Peak exceeds usable budget -> Does not fit (no 1.15 GB over-budget allowance)
        if peakGB > budgetGB {
            let reason = String(
                format: "Needs %.1f GB peak vs %.1f GB usable budget (%.1f GB short).",
                peakGB, budgetGB, abs(headroomGB)
            )
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .doesNotFit,
                usableBudgetGB: budgetGB,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: headroomGB,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: speed,
                reason: reason,
                suggestions: buildSuggestions(model: model, hardware: hardware, budgetGB: budgetGB, ctx: ctx, kvBits: kvBits, draftGB: draftGB, catalog: catalog)
            )
        }

        // 6. Peak > 80% of usable budget -> Tight
        if peakGB > budgetGB * fitsBudgetFraction {
            let pct = Int(((peakGB / max(0.1, budgetGB)) * 100).rounded())
            let reason = String(
                format: "Tight fit: %.1f GB peak is %d%% of %.1f GB budget. Consider shorter context or a smaller model.",
                peakGB, pct, budgetGB
            )
            return ModelFitResult(
                modelID: model.modelID,
                nodeID: hardware.nodeID,
                nodeDisplayName: hardware.displayName,
                category: .tight,
                usableBudgetGB: budgetGB,
                weightsGB: weightsGB,
                kvCacheGB: kvGB,
                draftWeightsGB: draftGB,
                runtimeWorkspaceGB: workspaceGB,
                estimatedPeakMemoryGB: peakGB,
                headroomGB: headroomGB,
                contextTokens: ctx,
                kvBits: kvBits,
                speedEstimate: speed,
                reason: reason,
                suggestions: buildSuggestions(model: model, hardware: hardware, budgetGB: budgetGB, ctx: ctx, kvBits: kvBits, draftGB: draftGB, catalog: catalog)
            )
        }

        // 7. Peak <= 80% of usable budget -> Fits
        let reason = String(
            format: "Fits comfortably: %.1f GB peak vs %.1f GB usable budget (%.1f GB headroom).",
            peakGB, budgetGB, headroomGB
        )
        return ModelFitResult(
            modelID: model.modelID,
            nodeID: hardware.nodeID,
            nodeDisplayName: hardware.displayName,
            category: .fits,
            usableBudgetGB: budgetGB,
            weightsGB: weightsGB,
            kvCacheGB: kvGB,
            draftWeightsGB: draftGB,
            runtimeWorkspaceGB: workspaceGB,
            estimatedPeakMemoryGB: peakGB,
            headroomGB: headroomGB,
            contextTokens: ctx,
            kvBits: kvBits,
            speedEstimate: speed,
            reason: reason,
            suggestions: []
        )
    }

    /// Computes expected decode tokens/second range from chip bandwidth and active weights,
    /// blending recent measurements once >= 3 real replies exist.
    public static func estimateSpeed(
        model: ModelFitCatalogSpec,
        hardware: ModelFitHardwareSnapshot,
        contextTokens: Int,
        calibrationStore: SpeedCalibrationStore? = nil
    ) -> SpeedEstimate {
        // Long-context attention overhead factor
        let contextFactor: Double
        if contextTokens <= 8192 {
            contextFactor = 1.0
        } else if contextTokens <= 16384 {
            contextFactor = 0.90
        } else if contextTokens <= 32768 {
            contextFactor = 0.80
        } else {
            contextFactor = 0.70
        }

        // Thermal throttling widens/lowers the range
        let thermalLow: Double
        let thermalHigh: Double
        switch hardware.thermalState {
        case .nominal:
            thermalLow = 1.0; thermalHigh = 1.0
        case .fair:
            thermalLow = 0.92; thermalHigh = 0.98
        case .serious:
            thermalLow = 0.70; thermalHigh = 0.88
        case .critical:
            thermalLow = 0.50; thermalHigh = 0.72
        }

        let baseMin: Double
        let baseMax: Double
        let isRough: Bool

        let smallModel = model.resolvedWeightsGB <= 1.0
        if let chip = ChipBandwidthTable.lookup(chipName: hardware.chipName) {
            let activeBytes = max(0.35, model.resolvedWeightsGB * model.activeParameterFraction) * 1_073_741_824.0
            let rawTokPerSec = (chip.memoryBandwidthGBs * 1_000_000_000.0) / activeBytes
            let calibrated = rawTokPerSec * 0.72 * contextFactor
            // Small models vary widely between Chat and the CLI/worker path; keep a wider rough band.
            let lowFactor = smallModel ? 0.75 : 0.82
            let highFactor = smallModel ? 1.20 : 1.15
            baseMin = max(1.0, calibrated * lowFactor * thermalLow)
            baseMax = max(baseMin + 1.0, calibrated * highFactor * thermalHigh)
            isRough = smallModel
        } else if let lo = model.fallbackMinTokPerSec, let hi = model.fallbackMaxTokPerSec, lo > 0, hi >= lo {
            baseMin = max(1.0, lo * contextFactor * thermalLow)
            baseMax = max(baseMin + 1.0, hi * contextFactor * thermalHigh)
            isRough = true
        } else {
            // Conservative rough fallback when both chip and catalog speed are unknown
            let est = max(4.0, (100.0 / max(1.0, model.resolvedWeightsGB * model.activeParameterFraction)) * 0.65 * contextFactor)
            baseMin = max(1.0, est * 0.75 * thermalLow)
            baseMax = max(baseMin + 1.0, est * 1.25 * thermalHigh)
            isRough = true
        }

        if let stats = calibrationStore?.stats(
            chipName: hardware.chipName,
            modelID: model.modelID,
            quantization: model.quantization,
            contextTokens: contextTokens
        ), stats.sampleCount >= SpeedCalibrationStore.minSamplesForBlend {
            // Blend 70% observed median/spread with 30% analytical estimate
            let obsMin = max(1.0, min(stats.p25TokPerSec, stats.medianTokPerSec * 0.90))
            let obsMax = max(obsMin + 0.5, max(stats.p75TokPerSec, stats.medianTokPerSec * 1.10))
            let blendedMin = (obsMin * 0.70 + baseMin * 0.30) * thermalLow
            let blendedMax = (obsMax * 0.70 + baseMax * 0.30) * thermalHigh
            return SpeedEstimate(
                minTokPerSec: blendedMin,
                maxTokPerSec: blendedMax,
                source: .basedOnRecentReplies,
                isRoughEstimate: false,
                sampleCount: stats.sampleCount
            )
        }

        return SpeedEstimate(
            minTokPerSec: baseMin,
            maxTokPerSec: baseMax,
            source: .estimated,
            isRoughEstimate: isRough,
            sampleCount: 0,
            note: smallModel ? "small-model estimate; a busy Mac can drop to about 130 tok/s" : nil
        )
    }

    private static func buildSuggestions(
        model: ModelFitCatalogSpec,
        hardware: ModelFitHardwareSnapshot,
        budgetGB: Double,
        ctx: Int,
        kvBits: Int,
        draftGB: Double,
        catalog: [ModelFitCatalogSpec]
    ) -> [ModelFitSuggestion] {
        var result: [ModelFitSuggestion] = []

        // 1. Shorter context suggestion if reducing context brings peak within budget
        if model.supportedMLXArchitecture && ctx > 4096 {
            let candidateCtx = ctx > 8192 ? 8192 : 4096
            let shorterKV = model.estimatedKVCacheGB(contextTokens: candidateCtx, kvBits: kvBits)
            let shorterPeak = model.resolvedWeightsGB + shorterKV + draftGB + runtimeWorkspaceGB(for: model.resolvedWeightsGB)
            if shorterPeak <= budgetGB {
                result.append(.shorterContext(tokens: candidateCtx))
            }
        }

        // 2. Lower quantization or smaller model already in catalog that fits comfortably
        let modelFamily = model.displayName.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        let fittingAlternatives = catalog
            .filter { $0.modelID != model.modelID && $0.supportedMLXArchitecture }
            .filter { alt in
                let altPeak = alt.resolvedWeightsGB + alt.estimatedKVCacheGB(contextTokens: min(ctx, alt.maxContextTokens), kvBits: kvBits) + runtimeWorkspaceGB(for: alt.resolvedWeightsGB)
                return altPeak <= budgetGB * fitsBudgetFraction
            }
            .sorted { $0.resolvedWeightsGB > $1.resolvedWeightsGB }

        if let lowerQuant = fittingAlternatives.first(where: {
            !modelFamily.isEmpty &&
            $0.displayName.lowercased().hasPrefix(modelFamily) &&
            $0.quantization.lowercased() != model.quantization.lowercased()
        }) {
            result.append(.lowerQuantization(modelID: lowerQuant.modelID, displayName: lowerQuant.displayName, quantization: lowerQuant.quantization))
        }

        if let smaller = fittingAlternatives.first(where: { $0.resolvedWeightsGB < model.resolvedWeightsGB }) {
            result.append(.smallerModel(modelID: smaller.modelID, displayName: smaller.displayName))
        }

        return result
    }
}
