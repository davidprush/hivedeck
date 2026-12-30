import Foundation
import HiveDeckCore
import HiveDeckMLX

public enum RolePreset: String, CaseIterable, Identifiable, Sendable {
    case balanced = "Balanced"
    case singleHost = "Single-Host"
    case draftAndShard = "Draft+Shard"

    public var id: String { rawValue }
}

/// Rolling 60-second ring buffer for Telemetry Topology sparklines (1 Hz sampled, zero powermetrics).
public struct TelemetryHistoryBuffer: Equatable, Sendable {
    public static let capacity: Int = 60
    public var swarmDecode: [Double] = []
    public var pooledVRAM: [Double] = []
    public var interMacRTT: [Double] = []
    public var tbRTT: [Double] = []
    public var wifiRTT: [Double] = []

    public init() {}

    public mutating func append(
        swarmDecode: Double,
        pooledVRAM: Double,
        interMacRTT: Double,
        tbRTT: Double,
        wifiRTT: Double
    ) {
        Self.push(&self.swarmDecode, swarmDecode)
        Self.push(&self.pooledVRAM, pooledVRAM)
        Self.push(&self.interMacRTT, interMacRTT)
        Self.push(&self.tbRTT, tbRTT)
        Self.push(&self.wifiRTT, wifiRTT)
    }

    private static func push(_ arr: inout [Double], _ value: Double) {
        arr.append(value)
        if arr.count > capacity {
            arr.removeFirst(arr.count - capacity)
        }
    }

    public static func seededFixture(
        baseDecode: Double = 48.4,
        baseVRAM: Double = 40.1,
        tbRTT: Double = 0.18,
        wifiRTT: Double = 2.40
    ) -> TelemetryHistoryBuffer {
        var buf = TelemetryHistoryBuffer()
        for i in 0..<capacity {
            let t = Double(i) / Double(capacity - 1)
            let wave = sin(Double(i) * 0.35)
            let dec = (baseDecode * (0.68 + 0.32 * t) + wave * 1.4).roundedTo1()
            let vram = (baseVRAM * (0.82 + 0.18 * min(1.0, t * 1.4)) + wave * 0.3).roundedTo1()
            let tb = max(0.12, (tbRTT + sin(Double(i) * 0.25) * 0.03).roundedTo2())
            let wf = max(1.20, (wifiRTT + cos(Double(i) * 0.42) * 0.32).roundedTo2())
            let avg = ((tb + wf) / 2.0).roundedTo2()
            buf.append(swarmDecode: dec, pooledVRAM: vram, interMacRTT: avg, tbRTT: tb, wifiRTT: wf)
        }
        return buf
    }
}

private extension Double {
    func roundedTo1() -> Double { (self * 10.0).rounded() / 10.0 }
    func roundedTo2() -> Double { (self * 100.0).rounded() / 100.0 }
}

extension SwarmViewModel {
    // MARK: - HiveDeck 2.1.0: Unified Swarm Budget, Transport Parallelism & Role Presets

    public var pooledSwarmBudgetGB: Double {
        MemoryGuardrail.pooledSwarmBudgetGB(
            for: plan.visibleNodes,
            localSingleMacBudgetGB: hardwareMemoryProfile.safeSingleMacGPUBudgetGB
        )
    }

    public var effectiveHardwareProfile: HardwareMemoryProfile {
        let activeCount = plan.activeNodes.count
        let pooled: Double? = activeCount > 1 ? pooledSwarmBudgetGB : nil
        return hardwareMemoryProfile.withPooledSwarmBudget(pooled)
    }

    public var parallelismSelection: TransportParallelismSelection {
        TransportParallelismSelector.select(nodes: plan.visibleNodes)
    }

    public var activeKVDecision: KVQuantizationDecision {
        AdaptiveKVController.select(
            model: selectedModelDescriptor,
            profile: effectiveHardwareProfile,
            scope: modelAdvisorScope
        )
    }

    public func setModelAdvisorScope(_ scope: ModelAdvisorScope) {
        modelAdvisorScope = scope
        let check = selectedModelAssessment
        if !check.allowed {
            inferenceErrorMessage = "\(check.badgeText): \(check.reason)"
        } else {
            inferenceErrorMessage = nil
        }
    }

    public func recordTelemetryHistorySample() {
        let active = plan.activeNodes
        let decode = max(liveTelemetry.decodeTokPerSec, active.map(\.telemetry.decodeTokPerSec).max() ?? 0)
        let pooledUsed = active.map(\.telemetry.memoryUsedGB).reduce(0, +)
        let remotes = active.filter { !$0.isLocal }
        let tbNodes = remotes.filter { $0.linkType == .thunderbolt }
        let wifiNodes = remotes.filter { $0.linkType == .wifi }
        let tbAvg = tbNodes.isEmpty ? 0.18 : tbNodes.map(\.linkRTTMs).reduce(0, +) / Double(tbNodes.count)
        let wifiAvg = wifiNodes.isEmpty ? 2.40 : wifiNodes.map(\.linkRTTMs).reduce(0, +) / Double(wifiNodes.count)
        let avgRTT = remotes.isEmpty ? 0.0 : remotes.map(\.linkRTTMs).reduce(0, +) / Double(remotes.count)
        telemetryHistory.append(
            swarmDecode: decode,
            pooledVRAM: pooledUsed,
            interMacRTT: avgRTT,
            tbRTT: tbAvg,
            wifiRTT: wifiAvg
        )
    }

    /// Applies a one-click Fleet Role Preset (Balanced, Single-Host, Draft+Shard) with Undo support.
    public func applyRolePreset(_ preset: RolePreset) {
        let previous = plan
        undoStack.append(UndoRecord(description: "Role Preset: \(preset.rawValue)", previousPlan: previous))
        if undoStack.count > 12 { undoStack.removeFirst() }

        let visibleIndices = plan.nodes.indices.filter {
            plan.nodes[$0].lifecycleState != .removed && plan.nodes[$0].lifecycleState != .offline
        }
        guard !visibleIndices.isEmpty else { return }

        let coordIdx = visibleIndices.first(where: { plan.nodes[$0].isLocal }) ?? visibleIndices[0]

        for idx in visibleIndices {
            let isCoord = idx == coordIdx
            switch preset {
            case .balanced:
                plan.nodes[idx].computeRole = isCoord ? .coordinator : .shardedWorker
                plan.nodes[idx].lifecycleState = .active
            case .singleHost:
                plan.nodes[idx].computeRole = isCoord ? .coordinator : .standby
                plan.nodes[idx].lifecycleState = isCoord ? .active : .standby
            case .draftAndShard:
                if isCoord {
                    plan.nodes[idx].computeRole = .coordinator
                    plan.nodes[idx].lifecycleState = .active
                } else {
                    let nonCoord = visibleIndices.filter { $0 != coordIdx }
                    let isLast = idx == nonCoord.last
                    plan.nodes[idx].computeRole = (nonCoord.count >= 1 && isLast) ? .draftSpeculator : .shardedWorker
                    plan.nodes[idx].lifecycleState = .active
                }
            }
        }

        plan.revision += 1
        activeRolePreset = preset
        if preset == .singleHost {
            modelAdvisorScope = .singleMac
        } else if plan.activeNodes.count > 1 {
            modelAdvisorScope = .pooledSwarm
        }
        statusBanner = "Applied role preset: \(preset.rawValue) (epoch \(plan.revision))"
        appendFeed(kind: .audit, roleTag: "OWNER", message: "Applied Fleet role preset '\(preset.rawValue)' across \(visibleIndices.count) Macs")
    }
}
