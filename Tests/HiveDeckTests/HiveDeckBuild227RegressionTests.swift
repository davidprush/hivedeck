import Foundation
import Testing
@testable import HiveDeckCore
@testable import HiveDeckModelFit
@testable import HiveDeckMLX
@testable import HiveDeckUI

@Suite("HiveDeck Build 227 Regression Tests")
struct HiveDeckBuild227RegressionTests {

    private func member(id: String, enabled: Bool?) -> ClusterRosterMember {
        ClusterRosterMember(
            nodeID: id,
            displayName: id,
            chipName: "Apple M5",
            memoryTotalGB: 24,
            hostAddress: "127.0.0.1",
            port: 9443,
            linkType: .loopback,
            linkRTTMs: 0.2,
            linkGoodputGbps: 40,
            computeRole: id == "local" ? .coordinator : .shardedWorker,
            resilience: ResilienceFlags(owner: id == "local", doctor: true, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:test",
            localModelsEnabled: enabled
        )
    }

    private func node(id: String, local: Bool, enabled: Bool) -> SwarmNode {
        SwarmNode(
            id: id,
            displayName: id,
            chipName: "Apple M5",
            memoryTotalGB: 24,
            hostAddress: "127.0.0.1",
            port: 9443,
            linkType: .loopback,
            linkRTTMs: 0.2,
            linkGoodputGbps: 40,
            computeRole: local ? .coordinator : .shardedWorker,
            resilience: ResilienceFlags(owner: local, doctor: true, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:test",
            isLocal: local,
            localModelsEnabled: enabled
        )
    }

    @Test("Legacy roster without localModelsEnabled keeps a disabled paired Mac disabled")
    func legacyRosterKeepsDisabledPairedMac() throws {
        let encoded = try JSONEncoder().encode(member(id: "peer", enabled: false))
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "localModelsEnabled")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ClusterRosterMember.self, from: legacy)
        #expect(decoded.localModelsEnabled == nil)

        let plan = SwarmPlan(
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            estimatedModelGB: 0.27,
            distributionMode: .pipeline,
            nodes: [node(id: "local", local: true, enabled: true), node(id: "peer", local: false, enabled: false)],
            revision: 1
        )
        let roster = ClusterRosterSnapshot(
            clusterID: "cluster",
            epoch: 4,
            modelID: plan.modelID,
            estimatedModelGB: 0.27,
            distributionMode: .pipeline,
            members: [member(id: "local", enabled: nil), decoded]
        )
        let merged = plan.merging(roster: roster, localNodeID: "local", forceAdopt: true)
        #expect(merged.nodes.first(where: { $0.id == "peer" })?.localModelsEnabled == false)

        let unknownPlan = SwarmPlan(
            modelID: plan.modelID,
            estimatedModelGB: 0.27,
            distributionMode: .singleNode,
            nodes: [node(id: "local", local: true, enabled: true)],
            revision: 1
        )
        let unknown = unknownPlan.merging(roster: roster, localNodeID: "local", forceAdopt: true)
        #expect(unknown.nodes.first(where: { $0.id == "peer" })?.localModelsEnabled == true)
    }

    @Test("Real-turn output policy refuses existing files and removes the throwaway directory")
    func realTurnOutputPolicyRefusesOverwriteAndCleansTemp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hivedeck-real-turn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = dir.appendingPathComponent("identity.json")
        try Data("throwaway".utf8).write(to: key)
        let existing = dir.appendingPathComponent("out.png")
        try Data("old".utf8).write(to: existing)
        #expect(RealTurnOutputPolicy.canWrite(to: existing.path) == false)
        #expect(RealTurnOutputPolicy.canWrite(to: dir.appendingPathComponent("new.png").path) == true)
        RealTurnOutputPolicy.removeTemporaryDirectory(dir)
        #expect(FileManager.default.fileExists(atPath: dir.path) == false)
    }

    @Test("Advisor fit uses each model's recommended context unless the user overrides it")
    @MainActor
    func advisorUsesRecommendedContext() {
        let vm = SwarmViewModel(useFixtureSwarm: true, initialTab: .settings)
        let model = MLXModelDescriptor.curatedCatalog.first(where: { $0.recommendedContextTokens == 16384 })!
        let node = vm.plan.nodes.first!
        #expect(vm.advisorContextOverrideTokens == nil)
        let fit = vm.modelFitResult(for: model, node: node)
        let expected = ModelFitCalculator.assess(
            model: model.toFitCatalogSpec(),
            hardware: ModelFitHardwareSnapshot.from(node: node),
            contextTokens: model.recommendedContextTokens,
            kvBits: vm.preferredKVBits ?? 4,
            catalog: MLXModelDescriptor.curatedCatalog.map { $0.toFitCatalogSpec() },
            calibrationStore: vm.speedCalibrationStore
        )
        let at8k = ModelFitCalculator.assess(
            model: model.toFitCatalogSpec(),
            hardware: ModelFitHardwareSnapshot.from(node: node),
            contextTokens: 8192,
            kvBits: vm.preferredKVBits ?? 4,
            catalog: MLXModelDescriptor.curatedCatalog.map { $0.toFitCatalogSpec() },
            calibrationStore: vm.speedCalibrationStore
        )
        #expect(fit.kvCacheGB == expected.kvCacheGB)
        #expect(fit.kvCacheGB != at8k.kvCacheGB)
        #expect(vm.effectiveChatContextTokens(for: model) == model.recommendedContextTokens)
    }

    @Test("Small-model speed estimate covers the quiet M5 range and is labeled rough")
    func smallModelSpeedRangeIsRoughAndWide() {
        let model = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen2.5-0.5B-Instruct-4bit").toFitCatalogSpec()
        let gib: Double = 1_073_741_824.0
        let hw = ModelFitHardwareSnapshot(
            schemaVersion: 1,
            nodeID: "m5",
            displayName: "M5",
            chipName: "Apple M5",
            metalDeviceName: "Apple M5",
            physicalRAMBytes: UInt64(24 * gib),
            metalRecommendedWorkingSetBytes: UInt64(17 * gib),
            availableMemoryBytes: UInt64(20 * gib),
            swapUsedBytes: 0,
            memoryPressure: .normal,
            thermalState: .nominal,
            localModelsEnabled: true,
            isOnline: true,
            timestamp: Date()
        )
        let speed = ModelFitCalculator.estimateSpeed(model: model, hardware: hw, contextTokens: 8192, calibrationStore: nil)
        #expect(speed.isRoughEstimate)
        #expect(speed.sourceLabel.contains("Estimated (rough)"))
        #expect(speed.sourceLabel.contains("130"))
        #expect(speed.minTokPerSec <= 235)
        #expect(speed.maxTokPerSec >= 337)
    }
}

