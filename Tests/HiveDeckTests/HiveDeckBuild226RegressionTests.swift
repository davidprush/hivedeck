import Foundation
import Testing
@testable import HiveDeckCore
@testable import HiveDeckMLX
@testable import HiveDeckModelFit
@testable import HiveDeckUI

private final class BundleToken {}

@Suite("HiveDeck Build 226 Regression Tests")
struct HiveDeckBuild226RegressionTests {

    private func makeFakeHangingWorker(pidFile: URL) throws -> URL {
        let dir = pidFile.deletingLastPathComponent()
        let scriptURL = dir.appendingPathComponent("fake-hanging-worker.sh")
        let script = """
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        echo '{"ready":{"stubMode":true}}'
        while true; do sleep 60; done
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    @Test("1a. Stalled worker hits first-token timeout cleanly and gets SIGKILLed")
    func testWorkerTimeoutKillsStalledFakeWorkerAndThrowsCleanly() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hd-worker-timeout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let pidFile = tmp.appendingPathComponent("worker.pid")
        let fakeWorker = try makeFakeHangingWorker(pidFile: pidFile)
        let client = HiveDeckWorkerClient(
            executableURL: fakeWorker,
            firstTokenTimeoutSeconds: 0.35,
            overallTimeoutSeconds: 5.0
        )

        let req = InferenceRequest(
            prompt: "Hello",
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            maxTokens: 16,
            deterministic: true,
            kvBits: 4,
            maxContextTokens: 4096
        )

        let start = CFAbsoluteTimeGetCurrent()
        var caughtMessage: String?
        do {
            let stream = client.streamInference(request: req, memoryLimitBytes: 2 * 1_073_741_824, cacheLimitBytes: 256 * 1_048_576)
            for try await _ in stream {}
        } catch {
            caughtMessage = error.localizedDescription
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        #expect(caughtMessage != nil)
        #expect(caughtMessage?.localizedCaseInsensitiveContains("timed out") == true)
        #expect(elapsed < 3.0)

        // Give OS a brief moment to reap SIGKILLed process and verify PID is dead.
        try await Task.sleep(nanoseconds: 150_000_000)
        if let pidStr = try? String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let pid = Int32(pidStr), pid > 0 {
            let alive = Darwin.kill(pid, 0) == 0
            #expect(!alive, "Fake hanging worker PID \(pid) should have been terminated on timeout")
        }
    }

    @Test("1b. MLXRuntimeEngine falls back cleanly to in-process path when isolated worker times out")
    func testWorkerTimeoutTriggersInProcessFallbackAttempt() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hd-worker-fallback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let pidFile = tmp.appendingPathComponent("worker.pid")
        let fakeWorker = try makeFakeHangingWorker(pidFile: pidFile)
        let client = HiveDeckWorkerClient(
            executableURL: fakeWorker,
            firstTokenTimeoutSeconds: 0.3,
            overallTimeoutSeconds: 5.0
        )
        let engine = MLXRuntimeEngine(workerClient: client)

        let local = SwarmNode(
            id: "local-test",
            displayName: "Test Mac",
            chipName: "Apple M5",
            memoryTotalGB: 24,
            hostAddress: "127.0.0.1",
            port: 9443,
            linkType: .loopback,
            linkRTTMs: 0.2,
            linkGoodputGbps: 40,
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: true, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:test",
            isLocal: true,
            localModelsEnabled: true
        )
        let plan = SwarmPlan(
            modelID: "example/uncached-nonexistent-model-for-fallback-test",
            estimatedModelGB: 0.27,
            distributionMode: .singleNode,
            nodes: [local],
            revision: 1
        )
        let req = InferenceRequest(
            prompt: "Test fallback",
            modelID: "example/uncached-nonexistent-model-for-fallback-test",
            maxTokens: 8,
            deterministic: true,
            kvBits: 4,
            maxContextTokens: 4096
        )
        let profile = HardwareMemoryProfile(
            physicalRAMBytes: 24 * 1_073_741_824,
            recommendedMaxWorkingSetBytes: 17 * 1_073_741_824,
            availableMemoryBytes: 16 * 1_073_741_824,
            swapUsedBytes: 0,
            memoryPressure: .normal
        )

        do {
            _ = try await engine.runStreamingInference(request: req, plan: plan, profile: profile)
        } catch {
            // Expected in offline mode because the dummy model isn't cached; the key assertion is
            // that the worker timed out cleanly and the engine entered the in-process fallback path.
        }
        #expect(engine.lastWorkerFallbackReason?.localizedCaseInsensitiveContains("timed out") == true)
        #expect(engine.lastExecutionPath == .inProcessFallback)
    }

    @Test("1c. Real HiveDeckWorker --stub pumps MainActor without deadlocking while stdin is open")
    func testRealWorkerStubPumpsMainActorWithoutDeadlock() async throws {
        // Locate built HiveDeckWorker relative to the test bundle or package root (zero hardcoded paths).
        let pkgRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundleDir = Bundle(for: BundleToken.self).bundleURL.deletingLastPathComponent()
        let candidates: [URL] = [
            bundleDir.appendingPathComponent("HiveDeckWorker"),
            pkgRoot.appendingPathComponent(".build/out/Products/Debug/HiveDeckWorker"),
            pkgRoot.appendingPathComponent(".build/debug/HiveDeckWorker"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("HiveDeckWorker"),
        ].compactMap { $0 }
        let workerURL = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        let resolved = try #require(workerURL, "Built HiveDeckWorker binary must exist for stub MainActor test")

        let client = HiveDeckWorkerClient(
            executableURL: resolved,
            extraArguments: ["--stub"],
            firstTokenTimeoutSeconds: 5.0,
            overallTimeoutSeconds: 10.0
        )
        let req = InferenceRequest(
            prompt: "Verify MainActor pumping",
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            maxTokens: 8,
            deterministic: true,
            kvBits: 4,
            maxContextTokens: 4096
        )
        var completed: InferenceResult?
        let stream = client.streamInference(request: req, memoryLimitBytes: 2 * 1_073_741_824, cacheLimitBytes: 256 * 1_048_576)
        for try await event in stream {
            if case .completed(let res) = event {
                completed = res
            }
        }
        #expect(completed != nil)
        #expect((completed?.tokensGenerated ?? 0) > 0)
    }

    @Test("2. Disabling local models on this Mac persists across SwarmViewModel restart")
    @MainActor
    func testLocalModelsEnabledPersistsAcrossRestart() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hd-persist-local-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = FleetPersistenceStore(storeURL: tmp.appendingPathComponent("fleet.json"))
        let vm1 = SwarmViewModel(
            useFixtureSwarm: false,
            persistenceStore: store,
            autoStartNetworking: false
        )
        defer { vm1.stopTimers() }

        let localID = try #require(vm1.plan.nodes.first(where: { $0.isLocal })?.id)
        #expect(vm1.plan.nodes.first(where: { $0.id == localID })?.localModelsEnabled == true)

        vm1.setLocalModelsEnabled(false, for: localID)
        #expect(vm1.plan.nodes.first(where: { $0.id == localID })?.localModelsEnabled == false)

        let vm2 = SwarmViewModel(
            useFixtureSwarm: false,
            persistenceStore: store,
            autoStartNetworking: false
        )
        defer { vm2.stopTimers() }

        let reloadedLocal = try #require(vm2.plan.nodes.first(where: { $0.isLocal }))
        #expect(reloadedLocal.localModelsEnabled == false)
    }

    @Test("3. Adopting a synced roster keeps local Mac flag authoritative and preserves peer disabled flag")
    func testRosterAdoptionPreservesLocalAndPeerDisabledFlags() throws {
        let local = SwarmNode(
            id: "node-local",
            displayName: "Local Mac",
            chipName: "Apple M5",
            memoryTotalGB: 24,
            hostAddress: "127.0.0.1",
            port: 9443,
            linkType: .loopback,
            linkRTTMs: 0.2,
            linkGoodputGbps: 40,
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: true, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:local",
            isLocal: true,
            localModelsEnabled: false
        )
        let peer = SwarmNode(
            id: "node-peer",
            displayName: "Paired Mac",
            chipName: "Apple M4",
            memoryTotalGB: 24,
            hostAddress: "100.64.0.20",
            port: 9443,
            linkType: .ethernet,
            linkRTTMs: 1.0,
            linkGoodputGbps: 2.5,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:peer",
            isLocal: false,
            localModelsEnabled: false
        )
        let plan = SwarmPlan(modelID: MLXModelDescriptor.defaultModelID, estimatedModelGB: 15.0, distributionMode: .pipeline, nodes: [local, peer], revision: 2)

        // Round-trip roster through JSON and also simulate a remote roster trying to re-enable local.
        var roster = plan.toClusterRoster(clusterID: "cluster-test")
        roster.epoch = 5
        if let idx = roster.members.firstIndex(where: { $0.nodeID == "node-local" }) {
            roster.members[idx].localModelsEnabled = true
        }
        let encoded = try JSONEncoder().encode(roster)
        let decoded = try JSONDecoder().decode(ClusterRosterSnapshot.self, from: encoded)

        let adopted = plan.merging(roster: decoded, localNodeID: "node-local", forceAdopt: true)
        let adoptedLocal = try #require(adopted.nodes.first(where: { $0.id == "node-local" }))
        let adoptedPeer = try #require(adopted.nodes.first(where: { $0.id == "node-peer" }))

        #expect(adoptedLocal.localModelsEnabled == false, "Local Mac's own localModelsEnabled flag must remain authoritative across roster adoption")
        #expect(adoptedPeer.localModelsEnabled == false, "Paired Mac's localModelsEnabled=false flag must survive roster adoption")
    }

    @Test("4. Runtime excludes disabled paired Macs from sharding, pooling, and speculative drafting")
    func testRuntimeExcludesDisabledPairedMacsFromShardingAndDrafting() {
        let local = SwarmNode(
            id: "node-local",
            displayName: "Local Mac",
            chipName: "Apple M5",
            memoryTotalGB: 24,
            hostAddress: "127.0.0.1",
            port: 9443,
            linkType: .loopback,
            linkRTTMs: 0.2,
            linkGoodputGbps: 40,
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: true, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:local",
            isLocal: true,
            localModelsEnabled: true
        )
        let disabledWorker = SwarmNode(
            id: "node-worker-disabled",
            displayName: "Disabled Worker",
            chipName: "Apple M4",
            memoryTotalGB: 32,
            hostAddress: "100.64.0.21",
            port: 9443,
            linkType: .thunderbolt,
            linkRTTMs: 0.4,
            linkGoodputGbps: 32,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            tlsFingerprint: "sha256:worker",
            isLocal: false,
            localModelsEnabled: false
        )
        let disabledDrafter = SwarmNode(
            id: "node-drafter-disabled",
            displayName: "Disabled Drafter",
            chipName: "Apple M3",
            memoryTotalGB: 16,
            hostAddress: "100.64.0.22",
            port: 9443,
            linkType: .ethernet,
            linkRTTMs: 0.9,
            linkGoodputGbps: 2.5,
            computeRole: .draftSpeculator,
            resilience: ResilienceFlags(owner: false, doctor: false, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "sha256:drafter",
            isLocal: false,
            localModelsEnabled: false
        )

        var plan = SwarmPlan(
            modelID: MLXModelDescriptor.defaultModelID,
            estimatedModelGB: 15.0,
            distributionMode: .pipeline,
            nodes: [local, disabledWorker, disabledDrafter],
            revision: 1
        )

        let eligible = MLXRuntimeEngine.eligibleComputeNodes(in: plan)
        #expect(eligible.map(\.id) == ["node-local"])
        #expect(plan.shardCount == 1)
        #expect(!eligible.contains(where: { $0.computeRole == .draftSpeculator }))

        // Re-enabling the paired worker makes it eligible for sharding again.
        plan.nodes[1].localModelsEnabled = true
        let eligibleAfter = MLXRuntimeEngine.eligibleComputeNodes(in: plan)
        #expect(eligibleAfter.map(\.id) == ["node-local", "node-worker-disabled"])
        #expect(plan.shardCount == 2)
    }

    @Test("5. Unmeasured queueMs, loadMs, and truncatedTokens stay nil rather than 0")
    func testUnmeasuredMetricsStoredAsNil() throws {
        let metrics = ChatTurnMetrics(
            decodeTokPerSec: 42.5,
            prefillTokPerSec: 310.0,
            tokensGenerated: 64,
            prefixCacheHitRate: 0.0,
            deviceName: "Apple M5",
            ttftMs: 420.0,
            wiredVRAMPercent: 22.0,
            kvCacheMB: 32.0,
            schemaVersion: 1,
            queueMs: nil,
            loadMs: nil,
            promptTokens: 32,
            contextUsedTokens: 96,
            contextLimitTokens: 8192,
            truncatedTokens: nil,
            status: .completed,
            isStubWorker: false
        )
        let data = try JSONEncoder().encode(metrics)
        let decoded = try JSONDecoder().decode(ChatTurnMetrics.self, from: data)
        #expect(decoded.queueMs == nil)
        #expect(decoded.loadMs == nil)
        #expect(decoded.truncatedTokens == nil)
    }

    @Test("6. Chat context restores each model's recommended default (16K for 16K models, 8K for 8K models)")
    @MainActor
    func testChatContextRestoresPerModelRecommendedDefaults() {
        let vm = SwarmViewModel(useFixtureSwarm: true, autoStartNetworking: false)
        defer { vm.stopTimers() }

        let models16K = MLXModelDescriptor.curatedCatalog.filter { $0.recommendedContextTokens == 16384 }.map(\.modelID)
        #expect(models16K.count == 3)
        for id in models16K {
            let desc = MLXModelDescriptor.descriptor(for: id)
            #expect(desc.recommendedContextTokens == 16384)
            #expect(vm.effectiveChatContextTokens(for: desc) == 16384)
        }

        let model8K = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen3.5-4B-MLX-4bit")
        #expect(vm.effectiveChatContextTokens(for: model8K) == 8192)

        // Explicit user override still applies when chosen.
        vm.setAdvisorContextTokens(4096)
        #expect(vm.effectiveChatContextTokens(for: MLXModelDescriptor.descriptor(for: models16K[0])) == 4096)
    }

    @Test("7a. Uncatalogued cached model inspects on-disk safetensors and config.json")
    func testUncataloguedModelInspectsOnDiskWeightsAndConfig() throws {
        let tmpHub = FileManager.default.temporaryDirectory.appendingPathComponent("hd-hf-cache-\(UUID().uuidString)", isDirectory: true)
        let snapDir = tmpHub
            .appendingPathComponent("models--example--TinyCustom-0.6B-4bit", isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
            .appendingPathComponent("rev1", isDirectory: true)
        try FileManager.default.createDirectory(at: snapDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpHub) }

        // Create a sparse 512 MiB safetensors file (0.50 GB) + realistic config.json
        let weightsURL = snapDir.appendingPathComponent("model.safetensors")
        FileManager.default.createFile(atPath: weightsURL.path, contents: nil)
        let fh = try FileHandle(forWritingTo: weightsURL)
        try fh.truncate(atOffset: 536_870_912)
        try fh.close()

        let cfg = """
        {
          "num_hidden_layers": 24,
          "num_key_value_heads": 2,
          "num_attention_heads": 14,
          "hidden_size": 896,
          "max_position_embeddings": 32768,
          "quantization": { "bits": 4, "group_size": 64 }
        }
        """
        try cfg.write(to: snapDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let desc = MLXModelDescriptor.descriptor(for: "example/TinyCustom-0.6B-4bit", huggingFaceCacheRoot: tmpHub)
        #expect(abs(desc.estimatedMemoryGB - 0.50) < 0.02, "Expected ~0.50 GB from on-disk weights, got \(desc.estimatedMemoryGB)")
        #expect(desc.quantization == "4-bit")
        #expect(desc.kvBytesPerTokenFP16 == 12288)
        #expect(desc.maxContextTokens == 32768)
    }

    @Test("7b. Qwen2.5-0.5B-Instruct-4bit is in catalog and app fit prediction is accurate")
    func testQwen05BDescriptorAndAppFitPrediction() {
        let desc = MLXModelDescriptor.descriptor(for: "mlx-community/Qwen2.5-0.5B-Instruct-4bit")
        #expect(MLXModelDescriptor.curatedCatalog.contains(where: { $0.modelID == "mlx-community/Qwen2.5-0.5B-Instruct-4bit" }))
        #expect(abs(desc.estimatedMemoryGB - 0.27) < 0.02)

        let hw = ModelFitHardwareSnapshot(
            nodeID: "m5-test",
            displayName: "Test M5",
            chipName: "Apple M5",
            metalDeviceName: "Apple M5",
            physicalRAMBytes: 24 * 1_073_741_824,
            metalRecommendedWorkingSetBytes: 17 * 1_073_741_824,
            availableMemoryBytes: 12 * 1_073_741_824,
            swapUsedBytes: 215 * 1_048_576,
            memoryPressure: .normal,
            thermalState: .nominal,
            localModelsEnabled: true,
            isOnline: true
        )
        let fit = ModelFitCalculator.assess(model: desc.toFitCatalogSpec(), hardware: hw, contextTokens: 8192, kvBits: 4)
        #expect(fit.category == .fits)
        #expect(fit.estimatedPeakMemoryGB < 0.7)
        #expect((fit.speedEstimate?.minTokPerSec ?? 0) > 150)
    }
}
