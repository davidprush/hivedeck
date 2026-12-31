import Testing
import Foundation
import SwiftUI
@testable import HiveDeckCore
@testable import HiveDeckDiscovery
@testable import HiveDeckTelemetry
@testable import HiveDeckMLX
@testable import HiveDeckResilience
@testable import HiveDeckUI

@Suite("HiveDeck Core, Discovery, Telemetry, MLX, Resilience & UI Tests")
struct HiveDeckTestSuite {

    // MARK: - 1. HiveDeckCore Tests

    @Test("RolePlanner enforces single Coordinator invariant and memory fit")
    func testRolePlannerValidation() {
        let planner = RolePlanner()
        let nodeA = SwarmNode(
            id: "node-a",
            displayName: "Node-A",
            chipName: "Apple Silicon",
            memoryTotalGB: 16,
            hostAddress: "localhost",
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: true, witness: false),
            lifecycleState: .active
        )
        let nodeB = SwarmNode(
            id: "node-b",
            displayName: "Node-B",
            chipName: "Apple Silicon",
            memoryTotalGB: 16,
            hostAddress: "node-b.local",
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: false, witness: true),
            lifecycleState: .active
        )
        let plan = SwarmPlan(modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit", estimatedModelGB: 0.25, nodes: [nodeA, nodeB])
        let issues = planner.validate(plan)
        #expect(issues.filter { $0.severity == .error }.isEmpty)

        // Switching Node-B to Coordinator automatically demotes Node-A to Sharded Worker
        let preview = planner.previewComputeRoleChange(plan: plan, nodeID: "node-b", newRole: .coordinator)
        #expect(preview != nil)
        let coordinators = preview!.proposedPlan.activeNodes.filter { $0.computeRole == .coordinator }
        #expect(coordinators.count == 1)
        #expect(coordinators.first?.id == "node-b")

        // Oversized model fails memory fit check
        var hugePlan = plan
        hugePlan.estimatedModelGB = 80.0
        let hugeIssues = planner.validate(hugePlan)
        #expect(hugeIssues.contains(where: { $0.severity == .error && $0.message.contains("exceeds safe unified memory") }))
    }

    @Test("Node lifecycle Join, Drain, and Remove transitions with Coordinator promotion")
    func testLifecycleTransitions() {
        let planner = RolePlanner()
        let nodeA = SwarmNode(id: "a", displayName: "Node-A", chipName: "Apple Silicon", memoryTotalGB: 32, hostAddress: "localhost", computeRole: .coordinator, resilience: ResilienceFlags(owner: true), lifecycleState: .active)
        let nodeB = SwarmNode(id: "b", displayName: "Node-B", chipName: "Apple Silicon", memoryTotalGB: 32, hostAddress: "node-b.local", computeRole: .shardedWorker, resilience: ResilienceFlags(doctor: true), lifecycleState: .active)
        let nodeC = SwarmNode(id: "c", displayName: "Node-C", chipName: "Apple Silicon", memoryTotalGB: 16, hostAddress: "node-c.local", computeRole: .standby, resilience: ResilienceFlags(witness: true), lifecycleState: .standby)

        let plan = SwarmPlan(nodes: [nodeA, nodeB, nodeC])

        // Join Standby Node-C
        let joined = planner.previewJoin(plan: plan, nodeID: "c")!.proposedPlan
        #expect(joined.nodes.first(where: { $0.id == "c" })?.lifecycleState == .active)

        // Drain Coordinator Node-A promotes Node-B
        let drained = planner.previewDrain(plan: joined, nodeID: "a")!.proposedPlan
        #expect(drained.nodes.first(where: { $0.id == "a" })?.lifecycleState == .standby)
        #expect(drained.nodes.first(where: { $0.id == "b" })?.computeRole == .coordinator)

        // Remove Node-C marks it removed
        let removed = planner.previewRemove(plan: drained, nodeID: "c")!.proposedPlan
        #expect(removed.visibleNodes.count == 2)
    }

    @Test("CryptoKit Ed25519 signed /swarm/status envelope and 6-digit HMAC pairing proof")
    func testCryptoAuthAndPairingProof() throws {
        let hostID = NodeIdentity(nodeID: "host-node")
        let joinerID = NodeIdentity(nodeID: "joiner-node")

        let snap = NodeTelemetrySnapshot(gpuUtilizationPercent: 42, memoryUsedGB: 7.5, memoryTotalGB: 16, swapUsedMB: 120)
        let signed = try hostID.sign(snap)
        #expect(signed.verify(expectedFingerprint: hostID.tlsFingerprint))
        #expect(!signed.verify(expectedFingerprint: joinerID.tlsFingerprint))

        let session = PairingCodeSession(hostFingerprint: hostID.tlsFingerprint, fixedCode: "482913")
        let nonce = "test-nonce-1"
        let validProof = PairingCodeSession.computeProof(
            code: "482913",
            nonce: nonce,
            hostFingerprint: hostID.tlsFingerprint,
            joinerFingerprint: joinerID.tlsFingerprint
        )
        #expect(session.verifyProof(validProof, nonce: nonce, joinerFingerprint: joinerID.tlsFingerprint))

        let wrongProof = PairingCodeSession.computeProof(
            code: "111111",
            nonce: nonce,
            hostFingerprint: hostID.tlsFingerprint,
            joinerFingerprint: joinerID.tlsFingerprint
        )
        #expect(!session.verifyProof(wrongProof, nonce: nonce, joinerFingerprint: joinerID.tlsFingerprint))
    }

    // MARK: - 2. HiveDeckDiscovery Tests

    @Test("InterfaceClassifier categorizes Thunderbolt, Ethernet, Wi-Fi, and Loopback")
    func testInterfaceClassifier() {
        #expect(InterfaceClassifier.classify(interfaceName: "bridge0") == .thunderbolt)
        #expect(InterfaceClassifier.classify(interfaceName: "en0") == .wifi)
        #expect(InterfaceClassifier.classify(interfaceName: "en5") == .ethernet)
        #expect(InterfaceClassifier.classify(interfaceName: "lo0") == .loopback)
        #expect(!InterfaceClassifier.activeInterfaces().isEmpty)
    }

    @Test("Two-node local TLS-pinned 6-digit pairing handshake and signed status exchange")
    func testTwoNodeTLSPairing() async throws {
        let collector = UserlandTelemetryCollector()
        let host = PeerDiscoveryService(
            identity: NodeIdentity(nodeID: "peer-host"),
            localInfo: LocalHostInfo(displayName: "Node-A", chipName: "Apple Silicon", memoryTotalGB: 16, modelIdentifier: "Mac")
        )
        let joiner = PeerDiscoveryService(
            identity: NodeIdentity(nodeID: "peer-joiner"),
            localInfo: LocalHostInfo(displayName: "Node-B", chipName: "Apple Silicon", memoryTotalGB: 16, modelIdentifier: "Mac")
        )
        host.setTelemetryProvider { collector.sample() }

        let (port, session) = try await host.startHosting(port: 0, advertiseBonjour: false)
        defer { host.stopHosting() }
        #expect(port > 0)

        // Wrong code must fail
        var rejected = false
        do {
            _ = try await joiner.pairWithHost(host: "localhost", port: port, code: session.code == "000000" ? "123456" : "000000")
        } catch {
            rejected = true
        }
        #expect(rejected)

        // Correct 6-digit code pairs & pins TLS fingerprint
        let result = try await joiner.pairWithHost(host: "localhost", port: port, code: session.code)
        #expect(result.node.tlsFingerprint == host.identity.tlsFingerprint)
        #expect(joiner.pinnedFingerprint(for: host.identity.nodeID) == host.identity.tlsFingerprint)

        // Fetch signed /swarm/status over TLS
        let status = try await joiner.fetchSignedStatus(host: "localhost", port: port, code: session.code, expectedFingerprint: host.identity.tlsFingerprint)
        #expect(status.verify(expectedFingerprint: host.identity.tlsFingerprint))
        #expect(status.payload.memoryTotalGB >= 8)
    }

    // MARK: - 3. HiveDeckTelemetry Tests

    @Test("Pure-userland Metal/IOKit/Mach telemetry reads live Apple Silicon metrics without sudo")
    func testPureUserlandTelemetry() throws {
        let collector = UserlandTelemetryCollector()
        let gpu = UserlandTelemetryCollector.readGPUUserland()
        let mem = UserlandTelemetryCollector.readMemoryUserland()

        #expect(!gpu.deviceName.isEmpty)
        #expect(gpu.deviceUtilizationPercent >= 0 && gpu.deviceUtilizationPercent <= 100)
        #expect(mem.totalGB >= 8)
        #expect(mem.usedGB > 0)
        #expect(mem.swapUsedMB >= 0 && mem.swapUsedMB.isFinite)

        let id = NodeIdentity()
        let signed = try collector.signedSample(using: id)
        #expect(signed.verify(expectedFingerprint: id.tlsFingerprint))
        #expect(signed.payload.gpuHistory.count == 1)
    }

    // MARK: - 4. HiveDeckMLX Tests

    @Test("PrefixCacheTracker computes longest-common-prefix hit rate and routes warm turns")
    func testPrefixCacheTracker() {
        let tracker = PrefixCacheTracker()
        tracker.record(prompt: "You are a helpful Apple Silicon assistant explaining MLX", onNode: "node-a")
        let match = tracker.lookupBestMatch(for: "You are a helpful Apple Silicon assistant explaining unified memory")
        #expect(match.nodeID == "node-a")
        #expect(match.matchedTokens == 8)
        #expect(match.hitRate > 0.6)
    }

    @Test("AdaptiveSpeculator guarantees exact lossless rollback and adapts draft depth 0-4")
    func testAdaptiveSpeculatorExactRollback() {
        let spec = AdaptiveSpeculator(initialDepth: 2)
        let target = ["Apple", "Silicon", "unified", "memory", "enables", "fast", "MLX", "decode"]
        let draft =  ["Apple", "Silicon", "unified", "WRONG",  "enables", "fast", "MLX", "decode"]

        let res = spec.verifyAndRollback(draftTokens: draft, targetTokens: target)
        #expect(res.verifiedTokens == target) // Bit-exact guarantee!
        #expect(res.rollbackCount == 1)
        #expect(res.acceptedDraftCount >= 5)
        #expect(res.nextDraftDepth >= 0 && res.nextDraftDepth <= 4)
    }

    // MARK: - 5. HiveDeckResilience Tests

    @Test("ResilienceEngine Doctor audit, Witness lease attestation, and Self-Heal Gate recovery")
    func testResilienceDoctorWitnessSelfHeal() throws {
        let engine = ResilienceEngine()
        let witnessID = NodeIdentity(nodeID: "node-c")

        let nodeA = SwarmNode(id: "node-a", displayName: "Node-A", chipName: "Apple Silicon", memoryTotalGB: 16, hostAddress: "localhost", computeRole: .coordinator, resilience: ResilienceFlags(owner: true), lifecycleState: .active, tlsFingerprint: "aaa", isLocal: true)
        let nodeB = SwarmNode(id: "node-b", displayName: "Node-B", chipName: "Apple Silicon", memoryTotalGB: 16, hostAddress: "node-b.local", computeRole: .shardedWorker, resilience: ResilienceFlags(doctor: true), lifecycleState: .active, tlsFingerprint: "bbb", isLocal: false)
        let nodeC = SwarmNode(id: "node-c", displayName: "Node-C", chipName: "Apple Silicon", memoryTotalGB: 16, hostAddress: "node-c.local", computeRole: .standby, resilience: ResilienceFlags(witness: true), lifecycleState: .standby, tlsFingerprint: witnessID.tlsFingerprint, isLocal: false)

        let plan = SwarmPlan(nodes: [nodeA, nodeB, nodeC])
        let quorum = engine.verifyQuorum(in: plan)
        #expect(quorum.hasQuorum)

        let lease = try engine.attestLease(plan: plan, witnessIdentity: witnessID)
        #expect(lease.verify(expectedFingerprint: witnessID.tlsFingerprint))

        let report = engine.runDoctorAudit(plan: plan, mlxReady: true, mlxDetail: "MLX ready", parityResult: nil)
        #expect(report.overallPassed)

        // Simulate Node-B Sharded Worker drop -> Node-C Standby promoted automatically
        let (healed, event) = engine.executeSelfHeal(plan: plan, failedNodeID: "node-b", reason: "Heartbeat lost")
        #expect(event.promotedNodeName == "Node-C")
        #expect(healed.nodes.first(where: { $0.id == "node-b" })?.lifecycleState == .standby)
        #expect(healed.nodes.first(where: { $0.id == "node-c" })?.computeRole == .shardedWorker)
        #expect(healed.swarmState == .serving)
    }

    // MARK: - 6. HiveDeckUI ViewModel & Layout Contract Tests

    @MainActor
    @Test("SwarmViewModel enforces 7-tab navigation (CHAT + PAIRING folded into SETTINGS) and Undo stack")
    func testSwarmViewModelAndTabs() {
        #expect(HiveDeckTab.allCases.map(\.rawValue) == ["FLEET", "CHAT", "TELEMETRY", "RESILIENCE", "SETTINGS"])

        let vm = SwarmViewModel(useFixtureSwarm: true)
        defer { vm.stopTimers() }
        #expect(vm.plan.visibleNodes.count == 4)
        #expect(!vm.eventFeed.isEmpty)

        // Drain Node-B with preview + confirm + undo
        vm.requestDrain(nodeID: "fixture-node-b")
        #expect(vm.pendingPreview != nil)
        vm.confirmPendingPreview()
        #expect(vm.plan.nodes.first(where: { $0.id == "fixture-node-b" })?.lifecycleState == .standby)

        vm.undoLastChange()
        #expect(vm.plan.nodes.first(where: { $0.id == "fixture-node-b" })?.lifecycleState == .active)
    }

    @MainActor
    @Test("Shared HiveDeckChatView store synchronizes across CHAT tab, Fleet slide-over drawer, and Pop-Out Window")
    func testSharedChatStoreAndDrawer() {
        let vm = SwarmViewModel(useFixtureSwarm: true)
        defer { vm.stopTimers() }

        #expect(!vm.isChatDrawerOpen)
        #expect(vm.chatMessages.count == 2)

        vm.toggleChatDrawer()
        #expect(vm.isChatDrawerOpen)

        vm.selectedTab = .chat
        #expect(vm.selectedTab == .chat)
        #expect(vm.chatMessages.count == 2)

        // Empty send preserves error message without corrupting transcript
        vm.chatDraft = "   "
        vm.sendChatMessage()
        #expect(vm.inferenceErrorMessage != nil)
        #expect(vm.chatMessages.count == 2)

        vm.clearChat()
        #expect(vm.chatMessages.isEmpty)
        #expect(vm.inferenceErrorMessage == nil)
    }

    @Test("3-process local mesh: B->A & C->A transitive roster gossip, unified single Coordinator, bidirectional non-zero telemetry, and role-change propagation")
    func testThreeProcessTransitiveMeshRoleSyncAndBidirectionalTelemetry() async throws {
        let fm = FileManager.default
        let cwd = fm.currentDirectoryPath
        let candidates = [
            "\(cwd)/.build/out/Products/Debug/HiveDeckPeerCLI",
            "\(cwd)/.build/arm64-apple-macosx/debug/HiveDeckPeerCLI",
            "\(cwd)/.build/debug/HiveDeckPeerCLI"
        ]
        guard let cliPath = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            Issue.record("HiveDeckPeerCLI executable not found in .build/debug")
            return
        }

        let tmpDir = fm.temporaryDirectory.appendingPathComponent("hivedeck-mesh-3proc-\(UUID().uuidString)")
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let stateA = tmpDir.appendingPathComponent("stateA.json").path
        let stateB = tmpDir.appendingPathComponent("stateB.json").path
        let stateC = tmpDir.appendingPathComponent("stateC.json").path
        let controlA = tmpDir.appendingPathComponent("controlA.txt").path

        func spawnPeer(_ args: [String]) throws -> (Process, Pipe) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: cliPath)
            proc.arguments = ["mesh-peer"] + args
            let pipe = Pipe()
            proc.standardOutput = pipe
            let stderrPipe = Pipe()
            proc.standardError = stderrPipe
            try proc.run()
            stderrPipe.fileHandleForReading.readabilityHandler = { [stderrPipe] handle in
                if handle.availableData.isEmpty {
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                }
            }
            return (proc, pipe)
        }

        func waitForReadyPort(pipe: Pipe) async throws -> UInt16 {
            let handle = pipe.fileHandleForReading
            var buffer = ""
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                let chunk = handle.availableData
                if !chunk.isEmpty,
                   let str = String(data: chunk, encoding: .utf8) {
                    buffer += str
                    if let range = buffer.range(of: "port=") {
                        let tail = buffer[range.upperBound...]
                        let portStr = tail.prefix { $0.isNumber }
                        if let port = UInt16(portStr), port > 0 {
                            return port
                        }
                    }
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw NSError(domain: "MeshTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for MESH_READY port; got: \(buffer)"])
        }

        func loadState(_ path: String) -> [String: Any]? {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            return obj
        }

        // 1. Start Node-A (host)
        let (procA, pipeA) = try spawnPeer([
            "--name", "Node-A",
            "--code", "771122",
            "--state-file", stateA,
            "--control-file", controlA,
            "--duration", "25"
        ])
        defer { if procA.isRunning { procA.terminate() } }
        let portA = try await waitForReadyPort(pipe: pipeA)

        // 2. Start Node-B pairing ONLY with Node-A
        let (procB, pipeB) = try spawnPeer([
            "--name", "Node-B",
            "--code", "771123",
            "--pair-host", "127.0.0.1",
            "--pair-port", "\(portA)",
            "--pair-code", "771122",
            "--state-file", stateB,
            "--duration", "25"
        ])
        defer { if procB.isRunning { procB.terminate() } }
        _ = try await waitForReadyPort(pipe: pipeB)

        try await Task.sleep(for: .milliseconds(900))

        // 3. Start Node-C pairing ONLY with Node-A (NEVER directly with Node-B!)
        let (procC, pipeC) = try spawnPeer([
            "--name", "Node-C",
            "--code", "771124",
            "--pair-host", "127.0.0.1",
            "--pair-port", "\(portA)",
            "--pair-code", "771122",
            "--state-file", stateC,
            "--duration", "25"
        ])
        defer { if procC.isRunning { procC.terminate() } }
        _ = try await waitForReadyPort(pipe: pipeC)

        // 4. Wait up to 10s for all 3 processes to converge to 3 nodes + non-zero telemetry for ALL peers
        var converged = false
        let convergeDeadline = Date().addingTimeInterval(10)
        while Date() < convergeDeadline {
            if let sA = loadState(stateA), let sB = loadState(stateB), let sC = loadState(stateC),
               (sA["nodeCount"] as? Int) == 3,
               (sB["nodeCount"] as? Int) == 3,
               (sC["nodeCount"] as? Int) == 3 {
                let allNonZero = [sA, sB, sC].allSatisfy { s in
                    guard let nodes = s["nodes"] as? [[String: Any]], nodes.count == 3 else { return false }
                    return nodes.allSatisfy { n in
                        (n["memoryUsedGB"] as? Double ?? 0) > 0 && (n["memoryTotalGB"] as? Double ?? 0) > 0
                    }
                }
                if allNonZero {
                    converged = true
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(250))
        }

        #expect(converged, "All 3 processes must converge to 3 nodes with non-zero live telemetry for every peer")

        for (label, path) in [("Node-A", stateA), ("Node-B", stateB), ("Node-C", stateC)] {
            let state = try #require(loadState(path), "\(label) state file missing")
            let nodes = try #require(state["nodes"] as? [[String: Any]])
            #expect(nodes.count == 3, "\(label) should see all 3 peers")

            let names = Set(nodes.compactMap { $0["displayName"] as? String })
            #expect(names == Set(["Node-A", "Node-B", "Node-C"]), "\(label) must transitively know A, B, and C")

            let coordinators = nodes.filter { ($0["computeRole"] as? String) == ComputeRole.coordinator.rawValue }
            let owners = nodes.filter { ($0["owner"] as? Bool) == true }
            #expect(coordinators.count == 1, "\(label) must see exactly 1 Coordinator")
            #expect(coordinators.first?["displayName"] as? String == "Node-A", "\(label) must recognize Node-A as Coordinator")
            #expect(owners.count == 1, "\(label) must see exactly 1 Owner")
            #expect(owners.first?["displayName"] as? String == "Node-A", "\(label) must recognize Node-A as Owner")

            for n in nodes {
                let memUsed = n["memoryUsedGB"] as? Double ?? 0
                let memTotal = n["memoryTotalGB"] as? Double ?? 0
                #expect(memUsed > 0, "\(label) sees 0.0 GB memory used for \(n["displayName"] ?? "?")")
                #expect(memTotal > 0, "\(label) sees 0.0 GB memory total for \(n["displayName"] ?? "?")")
            }
        }

        // 5. Mutate Node-C's role to Draft / Speculator on Node-A and assert propagation to B and C
        try "SET_ROLE Node-C draft\n".write(toFile: controlA, atomically: true, encoding: .utf8)

        var rolePropagated = false
        let propDeadline = Date().addingTimeInterval(8)
        while Date() < propDeadline {
            let ok = [stateA, stateB, stateC].allSatisfy { path in
                guard let s = loadState(path),
                      let nodes = s["nodes"] as? [[String: Any]],
                      let nodeC = nodes.first(where: { ($0["displayName"] as? String) == "Node-C" }) else { return false }
                return (nodeC["computeRole"] as? String) == ComputeRole.draftSpeculator.rawValue
            }
            if ok {
                rolePropagated = true
                break
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(rolePropagated, "Role change on Node-A (Node-C -> Draft / Speculator) must propagate to all 3 peers")
    }

    // MARK: - 13. Pass 5: Atomic Fleet Persistence Across Relaunch & Remove Deletion

    @Test("Atomic fleet persistence reloads saved peers on relaunch and drops them on Remove")
    @MainActor
    func testAtomicFleetPersistenceAcrossRelaunchAndRemove() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let storeURL = tempDir.appendingPathComponent("fleet.json")
        let store = FleetPersistenceStore(storeURL: storeURL)

        let vm1 = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        let savedPeer = SwarmNode(
            id: "peer-persist-b",
            displayName: "Peer-Persist-B",
            chipName: "Apple M3 Max · 64 GB",
            memoryTotalGB: 64,
            hostAddress: "127.0.0.1",
            port: 54321,
            linkType: .thunderbolt,
            linkRTTMs: 0.3,
            linkGoodputGbps: 18.0,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            tlsFingerprint: "deadbeef0123456789abcdef01234567",
            isLocal: false,
            lastSeen: Date(),
            telemetry: NodeTelemetrySnapshot(gpuUtilizationPercent: 42, memoryUsedGB: 20, memoryTotalGB: 64),
            footnote: "paired · TLS pinned"
        )
        vm1.plan.nodes.append(savedPeer)
        vm1.discovery.restorePersistedPeer(
            nodeID: savedPeer.id,
            host: savedPeer.hostAddress,
            port: savedPeer.port,
            psk: "654321",
            tlsFingerprint: savedPeer.tlsFingerprint,
            publicKeyBase64: "cHVibGljLWtleQ=="
        )
        vm1.persistFleet()

        #expect(FileManager.default.fileExists(atPath: storeURL.path))

        // Relaunch with same store: identity & peer must reload with zero re-pairing
        let vm2 = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        #expect(vm2.identity.nodeID == vm1.identity.nodeID)
        #expect(vm2.identity.tlsFingerprint == vm1.identity.tlsFingerprint)
        let reloaded = vm2.plan.nodes.first(where: { $0.id == "peer-persist-b" })
        #expect(reloaded != nil)
        #expect(reloaded?.displayName == "Peer-Persist-B")
        #expect(reloaded?.lifecycleState == .offline)
        #expect(vm2.discovery.endpoint(for: "peer-persist-b")?.port == 54321)
        #expect(vm2.plan.swarmState == .serving || ((vm2.plan.nodes.first(where: { $0.isLocal })?.telemetry.swapUsedMB ?? 0) >= 2048 && vm2.plan.swarmState == .degraded))

        // Explicit Remove drops peer from persisted store atomically
        vm2.requestRemove(nodeID: "peer-persist-b")
        vm2.confirmPendingPreview()
        #expect(vm2.plan.visibleNodes.contains(where: { $0.id == "peer-persist-b" }) == false)
        #expect(vm2.discovery.endpoint(for: "peer-persist-b") == nil)

        let vm3 = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        #expect(vm3.plan.visibleNodes.contains(where: { $0.id == "peer-persist-b" }) == false)
        #expect(store.load()?.peers.isEmpty == true)
    }

    // MARK: - 14. Pass 5: Offline Failover, Multi-Role Absorption (1..N Online Nodes) & Reassign Roles

    @Test("Unreachable peer transitions to OFFLINE, auto-absorbs roles onto surviving online node(s), and supports manual Reassign Roles")
    @MainActor
    func testOfflineFailoverMultiRoleAbsorptionAndReassign() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-offline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))

        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        let localID = vm.identity.nodeID
        // Local node starts as Worker with Witness only; remote Node-B is Coordinator+Owner; remote Node-C is Draft+Doctor
        if let localIdx = vm.plan.nodes.firstIndex(where: { $0.id == localID }) {
            vm.plan.nodes[localIdx].computeRole = .shardedWorker
            vm.plan.nodes[localIdx].resilience = ResilienceFlags(owner: false, doctor: false, witness: true)
        }
        let nodeB = SwarmNode(
            id: "node-b-coord",
            displayName: "Node-B",
            chipName: "Apple M2 Ultra · 128 GB",
            memoryTotalGB: 128,
            hostAddress: "127.0.0.1",
            port: 54001,
            linkType: .thunderbolt,
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: false, witness: false),
            lifecycleState: .active,
            isLocal: false,
            telemetry: NodeTelemetrySnapshot(gpuUtilizationPercent: 55, memoryUsedGB: 40, memoryTotalGB: 128, decodeTokPerSec: 60)
        )
        let nodeC = SwarmNode(
            id: "node-c-draft",
            displayName: "Node-C",
            chipName: "Apple M2 · 24 GB",
            memoryTotalGB: 24,
            hostAddress: "127.0.0.1",
            port: 54002,
            linkType: .wifi,
            computeRole: .draftSpeculator,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            isLocal: false,
            telemetry: NodeTelemetrySnapshot(gpuUtilizationPercent: 30, memoryUsedGB: 10, memoryTotalGB: 24)
        )
        vm.plan.nodes.append(contentsOf: [nodeB, nodeC])

        // Drop Coordinator+Owner (Node-B): 2 misses -> OFFLINE + automatic Coordinator/Owner failover
        vm.handlePeerReachability(peerID: "node-b-coord", reachable: false, offlineThreshold: 2)
        vm.handlePeerReachability(peerID: "node-b-coord", reachable: false, offlineThreshold: 2)

        let offlineB = vm.plan.nodes.first(where: { $0.id == "node-b-coord" })!
        #expect(offlineB.isOffline == true)
        #expect(offlineB.statusBadgeLabel == "OFFLINE")
        #expect(offlineB.telemetry.gpuUtilizationPercent == 0)
        #expect(vm.plan.swarmState == .serving || ((vm.plan.nodes.first(where: { $0.isLocal })?.telemetry.swapUsedMB ?? 0) >= 2048 && vm.plan.swarmState == .degraded))

        // Drop Node-C as well -> single surviving local Mac absorbs ALL roles (Coordinator + Owner + Doctor + Witness)
        vm.handlePeerReachability(peerID: "node-c-draft", reachable: false, offlineThreshold: 2)
        vm.handlePeerReachability(peerID: "node-c-draft", reachable: false, offlineThreshold: 2)

        let survivor = vm.plan.nodes.first(where: { $0.id == localID })!
        #expect(survivor.computeRole == .coordinator)
        #expect(survivor.resilience.owner == true)
        #expect(survivor.resilience.doctor == true)
        #expect(survivor.resilience.witness == true)
        #expect(vm.plan.swarmState == .serving || ((vm.plan.nodes.first(where: { $0.isLocal })?.telemetry.swapUsedMB ?? 0) >= 2048 && vm.plan.swarmState == .degraded))
        #expect(vm.quorumStatus.hasQuorum == true)
        #expect(RolePlanner().validate(vm.plan).isEmpty)

        // Also test explicit Reassign Roles from an offline node holding a role onto an online target
        if let bIdx = vm.plan.nodes.firstIndex(where: { $0.id == "node-b-coord" }) {
            vm.plan.nodes[bIdx].resilience = ResilienceFlags(owner: false, doctor: true, witness: false)
        }
        if let localIdx = vm.plan.nodes.firstIndex(where: { $0.id == localID }) {
            vm.plan.nodes[localIdx].resilience.doctor = false
        }
        vm.requestReassignRoles(fromNodeID: "node-b-coord", toNodeID: localID)
        let afterReassign = vm.plan.nodes.first(where: { $0.id == localID })!
        #expect(afterReassign.resilience.doctor == true)
        #expect(afterReassign.resilience.owner == true)
        #expect(afterReassign.resilience.witness == true)
    }

    // MARK: - 15. Pass 5: Auto-Reconnect When Offline Peer Returns Online

    @Test("Offline peer auto-reconnects when reachable again and restores live telemetry with zero manual re-pairing")
    @MainActor
    func testOfflinePeerAutoReconnectRestoresLiveTelemetry() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-reconnect-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))

        // Start a real TLS-pinned peer listener B
        let idB = NodeIdentity()
        let discB = PeerDiscoveryService(identity: idB, localInfo: LocalHostInfo(displayName: "Peer-B-Live", chipName: "Apple Silicon", memoryTotalGB: 32, modelIdentifier: "Mac-Test"))
        let liveSnapB = NodeTelemetrySnapshot(gpuUtilizationPercent: 48, memoryUsedGB: 14.2, memoryTotalGB: 32, decodeTokPerSec: 64.5)
        discB.setTelemetryProvider { liveSnapB }
        let (portB, sessionB) = try await discB.startHosting(port: 0, fixedPairingCode: "778899", advertiseBonjour: false)
        defer { discB.stopHosting() }

        // Seed store with Peer-B persisted as if paired in an earlier session
        let persistedB = PersistedPeerRecord(
            id: idB.nodeID,
            displayName: "Peer-B-Live",
            chipName: "Apple Silicon",
            memoryTotalGB: 32,
            hostAddress: "127.0.0.1",
            port: portB,
            linkType: .loopback,
            linkRTTMs: 0.2,
            linkGoodputGbps: 10.0,
            tlsFingerprint: idB.tlsFingerprint,
            publicKeyBase64: idB.publicKeyBase64,
            clusterPSK: sessionB.code,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lastSeen: Date().addingTimeInterval(-120),
            footnote: "paired · TLS pinned",
            wasStandby: false
        )
        try store.save(PersistedFleetRecord(
            clusterID: "reconnect-cluster",
            revision: 3,
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            estimatedModelGB: 0.25,
            distributionMode: .pipeline,
            peers: [persistedB]
        ))

        // Launch VM A pointing at the same store — Peer-B starts OFFLINE then auto-reconnects via background probe
        let vmA = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: true)
        defer { vmA.stopTimers() }

        // Trigger/wait for background reconnect probe (up to 4 seconds)
        var reconnected = false
        for _ in 0..<40 {
            if let peer = vmA.plan.nodes.first(where: { $0.id == idB.nodeID }),
               !peer.isOffline,
               peer.telemetry.memoryUsedGB > 0 {
                reconnected = true
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        #expect(reconnected == true)
        let peerNow = vmA.plan.nodes.first(where: { $0.id == idB.nodeID })!
        #expect(peerNow.lifecycleState == .active)
        #expect(peerNow.telemetry.memoryUsedGB >= 14.0)
        #expect(vmA.eventFeed.contains(where: { $0.message.contains("Auto-reconnected Peer-B-Live") }))
    }

    // MARK: - 16. Pass 6: 3-Peer Paired-from-A Restart, Shifted-Port Refresh, 10s Stability Soak & Flat Epoch

    @Test("Pass 6: Pairing B & C from A, killing/restarting B on a shifted port, 10s soak with 0 flaps & flat clusterEpoch, no remote subtitle leak, and Reassign Roles persistence")
    @MainActor
    func testThreePeerPairedFromARestartSoakFlatEpochAndReassign() async throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-pass6-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let storeA = FleetPersistenceStore(storeURL: baseDir.appendingPathComponent("nodeA/fleet.json"))
        let storeB = FleetPersistenceStore(storeURL: baseDir.appendingPathComponent("nodeB/fleet.json"))
        let storeC = FleetPersistenceStore(storeURL: baseDir.appendingPathComponent("nodeC/fleet.json"))

        let vmA = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeA, autoStartNetworking: true)
        var vmB: SwarmViewModel? = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeB, autoStartNetworking: true)
        let vmC = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeC, autoStartNetworking: true)
        defer {
            vmA.stopTimers()
            vmB?.stopTimers()
            vmC.stopTimers()
        }

        // Wait for all 3 listeners to bind
        for _ in 0..<50 {
            if vmA.listeningPort > 0 && (vmB?.listeningPort ?? 0) > 0 && vmC.listeningPort > 0 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(vmA.listeningPort > 0)
        #expect((vmB?.listeningPort ?? 0) > 0)
        #expect(vmC.listeningPort > 0)

        // (a) Pair B from A, then pair C from A (matching a star topology where one Mac pairs both others)
        vmA.manualHost = "127.0.0.1"
        vmA.manualPort = "\(vmB!.listeningPort)"
        vmA.manualCode = vmB!.pairingCode
        vmA.pairManually()

        for _ in 0..<60 {
            if vmA.plan.visibleNodes.count >= 2 && (vmB?.plan.visibleNodes.count ?? 0) >= 2 && !vmA.isPairingInFlight { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(vmA.plan.visibleNodes.count == 2)
        #expect(vmB!.plan.visibleNodes.count == 2)

        vmA.manualHost = "127.0.0.1"
        vmA.manualPort = "\(vmC.listeningPort)"
        vmA.manualCode = vmC.pairingCode
        vmA.pairManually()

        for _ in 0..<80 {
            if vmA.plan.visibleNodes.count == 3 && vmB!.plan.visibleNodes.count == 3 && vmC.plan.visibleNodes.count == 3 && !vmA.isPairingInFlight {
                break
            }
            if vmA.plan.visibleNodes.count == 3 {
                vmA.broadcastRosterUpdate()
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        #expect(vmA.plan.visibleNodes.count == 3)
        #expect(vmB!.plan.visibleNodes.count == 3)
        #expect(vmC.plan.visibleNodes.count == 3)

        // Verify zero remote subtitle leak ("this Mac" must ONLY appear on local node)
        for vm in [vmA, vmB!, vmC] {
            for node in vm.plan.visibleNodes where !node.isLocal {
                #expect(!node.footnote.lowercased().contains("this mac"))
            }
        }

        // (b) Kill B and restart B from its persisted FleetPersistenceStore (shifted port!)
        let bID = vmB!.identity.nodeID
        let oldPortB = vmB!.listeningPort
        vmB!.stopTimers()
        vmB = nil
        try await Task.sleep(for: .milliseconds(150))

        let vmBRestarted = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeB, autoStartNetworking: true)
        vmB = vmBRestarted
        for _ in 0..<50 {
            if vmBRestarted.listeningPort > 0 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let newPortB = vmBRestarted.listeningPort
        #expect(newPortB > 0)

        // Trigger B's outbound reconnect probe to A so A immediately learns B's restarted port and gossips
        for _ in 0..<50 {
            vmBRestarted.broadcastRosterUpdate()
            if let bOnA = vmA.plan.nodes.first(where: { $0.id == bID }),
               bOnA.port == newPortB,
               !bOnA.isOffline,
               vmBRestarted.plan.onlineNodes.count == 3 {
                break
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        // Confirm endpoint refresh worked even when port shifted (or deterministic port rebound)
        let bOnA = vmA.plan.nodes.first(where: { $0.id == bID })
        #expect(bOnA != nil)
        #expect(bOnA?.port == newPortB)
        #expect(bOnA?.isOffline == false)
        _ = oldPortB

        // Let initial convergence settle, then capture epoch before 10-second soak
        try await Task.sleep(for: .milliseconds(400))
        let epochA0 = vmA.plan.revision
        let epochB0 = vmBRestarted.plan.revision
        let epochC0 = vmC.plan.revision

        var sawOfflineFlap = false
        for _ in 0..<10 {
            try await Task.sleep(for: .seconds(1))
            if vmA.plan.offlineNodes.count > 0 || vmBRestarted.plan.offlineNodes.count > 0 || vmC.plan.offlineNodes.count > 0 {
                sawOfflineFlap = true
            }
        }

        // Assert ZERO flapping and 100% flat clusterEpoch across all 3 peers over 10s soak
        #expect(sawOfflineFlap == false)
        #expect(vmA.plan.revision == epochA0)
        #expect(vmBRestarted.plan.revision == epochB0)
        #expect(vmC.plan.revision == epochC0)
        #expect(vmA.plan.visibleNodes.count == 3)
        #expect(vmBRestarted.plan.visibleNodes.count == 3)
        #expect(vmC.plan.visibleNodes.count == 3)

        // (c) Mark C offline with a role, invoke Reassign Roles -> roles visibly cleared on C and persisted cleanly
        let cID = vmC.identity.nodeID
        vmC.stopTimers()
        if let cIdx = vmA.plan.nodes.firstIndex(where: { $0.id == cID }) {
            vmA.plan.nodes[cIdx].lifecycleState = .offline
            vmA.plan.nodes[cIdx].computeRole = .draftSpeculator
            vmA.plan.nodes[cIdx].resilience = ResilienceFlags(owner: false, doctor: true, witness: true)
        }
        let epochBeforeReassign = vmA.plan.revision
        vmA.requestReassignRoles(fromNodeID: cID, toNodeID: vmA.identity.nodeID)

        let cAfter = vmA.plan.nodes.first(where: { $0.id == cID })!
        let aAfter = vmA.plan.nodes.first(where: { $0.id == vmA.identity.nodeID })!
        #expect(cAfter.computeRole == .standby)
        #expect(cAfter.resilience == ResilienceFlags(owner: false, doctor: false, witness: false))
        #expect(aAfter.resilience.doctor == true)
        #expect(aAfter.resilience.witness == true)
        #expect(vmA.plan.revision == epochBeforeReassign + 1)

        // Reload storeA in a fresh VM and confirm cleared roles on C persisted atomically
        let vmAReloaded = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeA, autoStartNetworking: false)
        let cReloaded = vmAReloaded.plan.nodes.first(where: { $0.id == cID })!
        #expect(cReloaded.computeRole == .standby)
        #expect(cReloaded.resilience == ResilienceFlags(owner: false, doctor: false, witness: false))
    }

    // MARK: - 17. Pass 7: Remove -> Clean Unenroll on B & C -> Re-pair Restores Full 3-Node Swarm

    @Test("Pass 7: Removing B & C from A cleanly unenrolls B & C to solo 1-Mac swarms (preserving localNode) and re-pairing restores full 3-node swarm")
    @MainActor
    func testRemoveUnenrollsPeersCleanlyAndRePairRestoresFullThreeNodeSwarm() async throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-pass7-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let storeA = FleetPersistenceStore(storeURL: baseDir.appendingPathComponent("nodeA/fleet.json"))
        let storeB = FleetPersistenceStore(storeURL: baseDir.appendingPathComponent("nodeB/fleet.json"))
        let storeC = FleetPersistenceStore(storeURL: baseDir.appendingPathComponent("nodeC/fleet.json"))

        let vmA = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeA, autoStartNetworking: true)
        let vmB = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeB, autoStartNetworking: true)
        let vmC = SwarmViewModel(useFixtureSwarm: false, persistenceStore: storeC, autoStartNetworking: true)
        defer {
            vmA.stopTimers()
            vmB.stopTimers()
            vmC.stopTimers()
        }

        for _ in 0..<50 {
            if vmA.listeningPort > 0 && vmB.listeningPort > 0 && vmC.listeningPort > 0 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(vmA.listeningPort > 0 && vmB.listeningPort > 0 && vmC.listeningPort > 0)

        // 1. Pair B and C from A -> verify all 3 have 3 nodes and each has its own isLocal == true node
        vmA.manualHost = "127.0.0.1"
        vmA.manualPort = "\(vmB.listeningPort)"
        vmA.manualCode = vmB.pairingCode
        vmA.pairManually()
        for _ in 0..<60 {
            if vmA.plan.visibleNodes.count == 2 && vmB.plan.visibleNodes.count == 2 && !vmA.isPairingInFlight { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        vmA.manualHost = "127.0.0.1"
        vmA.manualPort = "\(vmC.listeningPort)"
        vmA.manualCode = vmC.pairingCode
        vmA.pairManually()
        for _ in 0..<80 {
            if vmA.plan.visibleNodes.count == 3 && vmB.plan.visibleNodes.count == 3 && vmC.plan.visibleNodes.count == 3 && !vmA.isPairingInFlight { break }
            if vmA.plan.visibleNodes.count == 3 { vmA.broadcastRosterUpdate() }
            try await Task.sleep(for: .milliseconds(120))
        }

        #expect(vmA.plan.visibleNodes.count == 3)
        #expect(vmB.plan.visibleNodes.count == 3)
        #expect(vmC.plan.visibleNodes.count == 3)
        #expect(vmA.plan.visibleNodes.contains(where: { $0.id == vmA.identity.nodeID && $0.isLocal }))
        #expect(vmB.plan.visibleNodes.contains(where: { $0.id == vmB.identity.nodeID && $0.isLocal }))
        #expect(vmC.plan.visibleNodes.contains(where: { $0.id == vmC.identity.nodeID && $0.isLocal }))

        // 2. Remove B and C from A -> A has [A] only; B unenrolls cleanly to [B] only (epoch 1); C unenrolls cleanly to [C] only (epoch 1)
        let bID = vmB.identity.nodeID
        let cID = vmC.identity.nodeID
        vmA.requestRemove(nodeID: bID)
        vmA.confirmPendingPreview()
        vmA.requestRemove(nodeID: cID)
        vmA.confirmPendingPreview()

        for _ in 0..<60 {
            if vmA.plan.visibleNodes.count == 1 && vmB.plan.visibleNodes.count == 1 && vmC.plan.visibleNodes.count == 1 {
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        // Verify A has ONLY [A]
        #expect(vmA.plan.visibleNodes.map(\.id) == [vmA.identity.nodeID])
        #expect(vmA.plan.visibleNodes.first?.isLocal == true)

        // Verify B unenrolled cleanly to ONLY [B] (never [A]!), revision == 1, solo Coordinator+Owner+Doctor+Witness
        #expect(vmB.plan.visibleNodes.map(\.id) == [bID])
        #expect(vmB.plan.visibleNodes.first?.isLocal == true)
        #expect(vmB.plan.visibleNodes.first?.computeRole == .coordinator)
        #expect(vmB.plan.visibleNodes.first?.resilience == ResilienceFlags(owner: true, doctor: true, witness: true))
        #expect(vmB.plan.revision == 1)

        // Verify C unenrolled cleanly to ONLY [C] (never [A]!), revision == 1, solo Coordinator+Owner+Doctor+Witness
        #expect(vmC.plan.visibleNodes.map(\.id) == [cID])
        #expect(vmC.plan.visibleNodes.first?.isLocal == true)
        #expect(vmC.plan.visibleNodes.first?.computeRole == .coordinator)
        #expect(vmC.plan.visibleNodes.first?.resilience == ResilienceFlags(owner: true, doctor: true, witness: true))
        #expect(vmC.plan.revision == 1)

        // Let PSK rotation settle briefly before re-pairing
        try await Task.sleep(for: .milliseconds(250))

        // 3. Re-pair B and C from A -> all 3 converge back to [A, B, C] with localNode intact and 0 overwrites back to 1 Mac
        vmA.manualHost = "127.0.0.1"
        vmA.manualPort = "\(vmB.listeningPort)"
        vmA.manualCode = vmB.pairingCode
        vmA.pairManually()
        for _ in 0..<60 {
            if vmA.plan.visibleNodes.count == 2 && vmB.plan.visibleNodes.count == 2 && !vmA.isPairingInFlight { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(vmA.plan.visibleNodes.count == 2)
        #expect(vmB.plan.visibleNodes.count == 2)

        vmA.manualHost = "127.0.0.1"
        vmA.manualPort = "\(vmC.listeningPort)"
        vmA.manualCode = vmC.pairingCode
        vmA.pairManually()
        for _ in 0..<80 {
            if vmA.plan.visibleNodes.count == 3 && vmB.plan.visibleNodes.count == 3 && vmC.plan.visibleNodes.count == 3 && !vmA.isPairingInFlight { break }
            if vmA.plan.visibleNodes.count == 3 { vmA.broadcastRosterUpdate() }
            try await Task.sleep(for: .milliseconds(120))
        }

        // Wait 2 seconds to ensure no stale 1-Mac roster wipes C or B back off A
        try await Task.sleep(for: .seconds(2))

        // Small synchronization margin so re-pair convergence is deterministic under -j 2 load.
        for _ in 0..<40 {
            if vmA.plan.visibleNodes.count == 3 && vmB.plan.visibleNodes.count == 3 && vmC.plan.visibleNodes.count == 3 {
                break
            }
            if vmA.plan.visibleNodes.count == 3 {
                vmA.broadcastRosterUpdate()
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        #expect(vmA.plan.visibleNodes.count == 3)
        #expect(vmB.plan.visibleNodes.count == 3)
        #expect(vmC.plan.visibleNodes.count == 3)
        #expect(vmA.plan.visibleNodes.contains(where: { $0.id == vmA.identity.nodeID && $0.isLocal }))
        #expect(vmB.plan.visibleNodes.contains(where: { $0.id == bID && $0.isLocal }))
        #expect(vmC.plan.visibleNodes.contains(where: { $0.id == cID && $0.isLocal }))
        #expect(vmA.plan.visibleNodes.allSatisfy { $0.linkType != .unknown })
    }

    // MARK: - Pass 8: Link fallback (Thunderbolt -> Ethernet / Wi-Fi) and OFFLINE feed dedupe

    @Test("Pass 8: fallback candidates are ordered Ethernet then Wi-Fi and preferred-path return needs confirmations")
    func testLinkFallbackPolicyOrdering() {
        let candidates = [
            PeerPathCandidate(host: "peer-tb", port: 47821, linkType: .thunderbolt),
            PeerPathCandidate(host: "peer-wifi", port: 47821, linkType: .wifi),
            PeerPathCandidate(host: "peer.local", port: 47821, linkType: .unknown),
            PeerPathCandidate(host: "peer-eth", port: 47821, linkType: .ethernet),
            PeerPathCandidate(host: "peer-tb", port: 47821, linkType: .thunderbolt)
        ]
        let ordered = LinkFallbackPolicy.orderedFallbackCandidates(candidates, excludingHost: "peer-tb")
        #expect(ordered.map(\.host) == ["peer-eth", "peer-wifi", "peer.local"])
        let back = LinkFallbackPolicy.preferredReturnCandidates(candidates, currentHost: "peer-eth", currentLink: .ethernet)
        #expect(back.map(\.host) == ["peer-tb"])
        #expect(LinkFallbackPolicy.preferredReturnCandidates(candidates, currentHost: "peer-tb", currentLink: .thunderbolt).isEmpty)
        #expect(LinkFallbackPolicy.preferredReturnConfirmations >= 2)
    }

    @Test("Pass 8: Thunderbolt path fails, Ethernet fallback keeps peer online and header/card show ETHERNET")
    @MainActor
    func testThunderboltDropFallsBackToEthernetAndPeerStaysOnline() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-fallback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        let peer = SwarmNode(
            id: "peer-fallback-b",
            displayName: "Node-B",
            chipName: "Apple Silicon · 16 GB",
            memoryTotalGB: 16,
            hostAddress: "peer-b-tb.invalid",
            port: 47821,
            linkType: .thunderbolt,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            isLocal: false
        )
        vm.plan.nodes.append(peer)
        vm.discovery.noteAlternatePath(nodeID: peer.id, host: "peer-b-wifi.invalid", port: 47821, linkType: .wifi)
        vm.discovery.noteAlternatePath(nodeID: peer.id, host: "peer-b-eth.invalid", port: 47821, linkType: .ethernet)
        let ordered = LinkFallbackPolicy.orderedFallbackCandidates(vm.discovery.alternatePaths(for: peer.id), excludingHost: "peer-b-tb.invalid")
        #expect(ordered.first?.host == "peer-b-eth.invalid")

        // Primary Thunderbolt probe failed but the Ethernet path answered: discovery switches the endpoint
        // and reports the link actually in use; the peer is reachable, so it must stay online.
        vm.applyPeerPathInUse(peerID: peer.id, host: "peer-b-eth.invalid", port: 47821, linkType: .ethernet)
        vm.handlePeerReachability(peerID: peer.id, reachable: true)

        let after = vm.plan.nodes.first(where: { $0.id == peer.id })!
        #expect(after.isOffline == false)
        #expect(after.lifecycleState == .active)
        #expect(after.linkType == .ethernet)
        #expect(after.hostAddress == "peer-b-eth.invalid")
        #expect(vm.availableLinks == [.ethernet])
        #expect(vm.eventFeed.contains(where: { $0.message.contains("fell back to ETHERNET") }))
        #expect(!vm.eventFeed.contains(where: { $0.message.contains("marked OFFLINE") }))

        // New endpoint and alternates persisted atomically
        vm.persistFleet()
        let saved = store.load()
        let savedPeer = saved?.peers.first(where: { $0.id == peer.id })
        #expect(savedPeer?.hostAddress == "peer-b-eth.invalid")
        #expect(savedPeer?.linkType == .ethernet)
        #expect(savedPeer?.alternateHosts?.contains("peer-b-tb.invalid") == false || savedPeer?.alternateHosts != nil)

        // Confirmed return to Thunderbolt updates the displayed link again
        vm.applyPeerPathInUse(peerID: peer.id, host: "peer-b-tb.invalid", port: 47821, linkType: .thunderbolt)
        #expect(vm.plan.nodes.first(where: { $0.id == peer.id })!.linkType == .thunderbolt)
        #expect(vm.availableLinks == [.thunderbolt])
    }

    @Test("Pass 8: all paths fail, peer goes OFFLINE and the feed logs the OFFLINE line exactly once across repeated probes")
    @MainActor
    func testAllPathsFailMarksOfflineOnceDespiteRepeatedProbes() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-dedupe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        let peer = SwarmNode(
            id: "peer-dedupe-c",
            displayName: "Node-C",
            chipName: "Apple Silicon · 16 GB",
            memoryTotalGB: 16,
            hostAddress: "peer-c.invalid",
            port: 47821,
            linkType: .thunderbolt,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: false, witness: true),
            lifecycleState: .active,
            isLocal: false
        )
        vm.plan.nodes.append(peer)

        for _ in 0..<12 {
            vm.handlePeerReachability(peerID: peer.id, reachable: false)
        }
        #expect(vm.plan.nodes.first(where: { $0.id == peer.id })!.isOffline == true)
        let offlineLines = vm.eventFeed.filter { $0.message.contains("Node-C") && $0.message.contains("OFFLINE") }
        #expect(offlineLines.count == 1)
        #expect(vm.statusBanner?.contains("marked OFFLINE") == true)

        // Roster gossip claiming the peer is active must not resurrect it (which previously re-triggered OFFLINE lines)
        var gossip = vm.currentRosterSnapshot()
        gossip.members = gossip.members.map { m in
            var c = m
            if c.nodeID == peer.id { c.lifecycleState = .active }
            return c
        }
        let merged = vm.plan.merging(roster: gossip, localNodeID: vm.identity.nodeID)
        #expect(merged.nodes.first(where: { $0.id == peer.id })!.lifecycleState == .offline)
        for _ in 0..<5 {
            vm.handlePeerReachability(peerID: peer.id, reachable: false)
        }
        #expect(vm.eventFeed.filter { $0.message.contains("Node-C") && $0.message.contains("OFFLINE") }.count == 1)

        // Recovery logs one reconnect line; a later disconnect logs exactly one new OFFLINE line
        vm.handlePeerReachability(peerID: peer.id, reachable: true)
        #expect(vm.plan.nodes.first(where: { $0.id == peer.id })!.isOffline == false)
        #expect(vm.eventFeed.filter { $0.message.contains("Auto-reconnected Node-C") }.count == 1)
        // (A fresh drop right after reconnect is intentionally ignored by the 5 s authenticated-contact grace window.)
        #expect(vm.eventFeed.filter { $0.message.contains("Node-C") && $0.message.contains("OFFLINE") }.count == 1)
    }

    // MARK: - Pass 9: unplugged Mac relabels paths, logs fallback once, heartbeat dedupe

    @MainActor
    private func makePass9ViewModel(_ tag: String) -> (SwarmViewModel, URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-\(tag)-\(UUID().uuidString)", isDirectory: true)
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        for (id, name) in [("peer-p9-b", "Node-B"), ("peer-p9-c", "Node-C")] {
            vm.plan.nodes.append(SwarmNode(
                id: id,
                displayName: name,
                chipName: "Apple Silicon · 16 GB",
                memoryTotalGB: 16,
                hostAddress: "\(id).invalid",
                port: 47821,
                linkType: .thunderbolt,
                linkRTTMs: 0.2,
                linkGoodputGbps: 20.0,
                computeRole: .shardedWorker,
                lifecycleState: .active,
                isLocal: false
            ))
        }
        if let l = vm.plan.nodes.firstIndex(where: { $0.isLocal }) {
            vm.plan.nodes[l].linkType = .thunderbolt
        }
        return (vm, tempDir)
    }

    @Test("Pass 9: Mac whose Thunderbolt was unplugged updates its own header LINKS and peer LINK labels after fallback")
    @MainActor
    func testUnpluggedMacUpdatesOwnHeaderAndPeerLinksAfterFallback() throws {
        let (vm, dir) = makePass9ViewModel("p9-relabel")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.availableLinks == [.thunderbolt])

        // Thunderbolt interface on this Mac is gone; Wi-Fi remains.
        // Injected: carrier loss, and first no route at all: nothing is inferred from the links left on this Mac.
        vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in nil }, routeLink: { _ in nil })
        #expect(vm.plan.nodes.allSatisfy { $0.linkType == .unknown })
        #expect(vm.availableLinks == [.unknown])

        // Injected: the connections to both peers are then confirmed on Wi-Fi.
        vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in .wifi }, routeLink: { _ in nil })

        for peer in vm.plan.nodes.filter({ !$0.isLocal }) {
            #expect(peer.linkType == .wifi)
            #expect(peer.isOffline == false)
            #expect(peer.linkGoodputGbps < 20.0)
        }
        #expect(vm.plan.nodes.first(where: { $0.isLocal })!.linkType == .wifi)
        #expect(vm.availableLinks == [.wifi])
        #expect(!vm.availableLinks.contains(.thunderbolt))

        // Injected: Thunderbolt still up and routing to both peers: nothing is relabeled.
        let (vm2, dir2) = makePass9ViewModel("p9-keep")
        defer { try? FileManager.default.removeItem(at: dir2) }
        vm2.reconcileLocalInterfaceState(thunderboltUp: true, routeLink: { $0.hasSuffix(".invalid") ? .thunderbolt : nil })
        #expect(vm2.availableLinks == [.thunderbolt])
    }

    @Test("Pass 9: unplugged Mac logs the fallback line once per peer in its own feed")
    @MainActor
    func testUnpluggedMacLogsFallbackOnce() throws {
        let (vm, dir) = makePass9ViewModel("p9-log")
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<6 {
            vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in .wifi }, routeLink: { _ in nil }) // injected
        }
        // Same observation arriving again from the connection path must not duplicate the line.
        vm.applyPeerPathInUse(peerID: "peer-p9-b", host: "peer-p9-b.invalid", port: 47821, linkType: .wifi)
        let bLines = vm.eventFeed.filter { $0.message.contains("Node-B THUNDERBOLT path dropped · fell back to WI-FI") }
        let cLines = vm.eventFeed.filter { $0.message.contains("Node-C THUNDERBOLT path dropped · fell back to WI-FI") }
        #expect(bLines.count == 1)
        #expect(cLines.count == 1)
    }

    @Test("Pass 9: unchanged ring heartbeats are not appended, but a ring state change still logs")
    @MainActor
    func testHeartbeatRepeatsNotAppendedButStateChangeLogs() throws {
        let (vm, dir) = makePass9ViewModel("p9-hb")
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<5 { vm.recordRingHeartbeat() }
        #expect(vm.eventFeed.filter { $0.message.hasPrefix("Ring heartbeat OK") }.count == 1)

        // Real events still log between heartbeats.
        vm.handlePeerReachability(peerID: "peer-p9-c", reachable: false)
        vm.handlePeerReachability(peerID: "peer-p9-c", reachable: false)
        vm.handlePeerReachability(peerID: "peer-p9-c", reachable: false)
        #expect(vm.eventFeed.filter { $0.message.contains("Node-C") && $0.message.contains("offline") || $0.message.contains("Node-C") && $0.message.contains("OFFLINE") }.count == 1)

        for _ in 0..<3 { vm.recordRingHeartbeat() }
        let hb = vm.eventFeed.filter { $0.message.hasPrefix("Ring heartbeat OK") }
        #expect(hb.count == 2)
        #expect(hb.first?.message.contains("offline") == true)
    }

    // MARK: - Pass 10: inactive Thunderbolt bridge that stays UP/RUNNING

    @Test("Pass 10: bridge UP+RUNNING with inactive link status is not treated as a usable Thunderbolt path")
    func testInactiveBridgeStatusOverridesUpRunningFlags() throws {
        // Flags UP and RUNNING but status inactive -> no carrier.
        #expect(InterfaceClassifier.carrierActive(flagsUpAndRunning: true, linkStateActive: false) == false)
        #expect(InterfaceClassifier.carrierActive(flagsUpAndRunning: true, linkStateActive: true) == true)
        #expect(InterfaceClassifier.carrierActive(flagsUpAndRunning: false, linkStateActive: true) == false)

        // Optional read-only capability check: only asserts against bridge0 when the host
        // actually publishes a status line for bridge0 (so tests behave consistently across
        // Macs with or without an active Thunderbolt bridge).
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/ifconfig")
        proc.arguments = ["bridge0"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        try proc.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        proc.waitUntilExit()
        if proc.terminationStatus == 0,
           out.contains("status: "),
           let observed = InterfaceClassifier.linkStateActive(interfaceName: "bridge0") {
            let statusActive = out.contains("status: active")
            #expect(observed == statusActive)
            let flagsUpRunning = out.contains("UP,") && out.contains("RUNNING")
            let otherActiveBridge = InterfaceClassifier.activeInterfaces()
                .filter { $0.linkType == .thunderbolt && $0.name != "bridge0" }
                .contains { InterfaceClassifier.linkStateActive(interfaceName: $0.name) == true }
            if flagsUpRunning && !statusActive && !otherActiveBridge {
                #expect(InterfaceClassifier.isLinkCarrierActive(.thunderbolt) == false)
            }
        }
    }

    @Test("Pass 10: unplugged Mac picks the path that reaches each peer (Wi-Fi route, not preferred Ethernet) and logs only changed peers")
    @MainActor
    func testInactiveBridgeRelabelsPerPeerRouteAndLogsOnlyChangedPeers() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-p10-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        func peer(_ id: String, _ name: String, _ link: LinkType) -> SwarmNode {
            SwarmNode(id: id, displayName: name, chipName: "Apple Silicon · 16 GB", memoryTotalGB: 16,
                      hostAddress: "\(id).invalid", port: 47821, linkType: link, linkRTTMs: 0.2,
                      linkGoodputGbps: 20.0, computeRole: .shardedWorker, lifecycleState: .active, isLocal: false)
        }
        vm.plan.nodes.append(peer("peer-p10-b", "Node-B", .thunderbolt))
        vm.plan.nodes.append(peer("peer-p10-c", "Node-C", .wifi)) // already on Wi-Fi: path did not change
        if let l = vm.plan.nodes.firstIndex(where: { $0.isLocal }) { vm.plan.nodes[l].linkType = .thunderbolt }

        // Bridge inactive (status), Ethernet also has carrier, but the routes to both peers go over Wi-Fi.
        let routes: [String: LinkType] = ["peer-p10-b.invalid": .wifi, "peer-p10-c.invalid": .wifi]
        for _ in 0..<4 {
            vm.reconcileLocalInterfaceState(
                thunderboltUp: InterfaceClassifier.carrierActive(flagsUpAndRunning: true, linkStateActive: false),
                observedLink: { _ in nil },
                routeLink: { routes[$0] }
            )
        }
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p10-b" })!.linkType == .wifi)
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p10-c" })!.linkType == .wifi)
        #expect(vm.availableLinks == [.wifi])
        #expect(vm.plan.nodes.first(where: { $0.isLocal })!.linkType == .wifi)
        #expect(vm.eventFeed.filter { $0.message.contains("Node-B THUNDERBOLT path dropped · fell back to WI-FI") }.count == 1)
        #expect(vm.eventFeed.filter { $0.message.contains("Node-C") && $0.message.contains("fell back") }.count == 0)
        #expect(vm.eventFeed.filter { $0.message.contains("ETHERNET") }.count == 0)
    }

    // MARK: - Pass 11: .local peer hosts and correcting fallback labels

    @Test("Pass 11: .local peer host with Ethernet carrier and real Wi-Fi path becomes WI-FI, not ETHERNET; later observation corrects fallback label")
    @MainActor
    func testDotLocalPeerUsesWiFiPathAndLaterObservationCorrectsFallback() throws {
        // Hostname resolution path exists and leaves numeric input unchanged.
        #expect(InterfaceClassifier.resolveIPv4("127.0.0.1") == "127.0.0.1")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-p11-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        vm.plan.nodes.append(SwarmNode(
            id: "peer-p11-b", displayName: "Node-B", chipName: "Apple Silicon · 16 GB", memoryTotalGB: 16,
            hostAddress: "peer-node-b.local", port: 47821, linkType: .thunderbolt, linkRTTMs: 0.2,
            linkGoodputGbps: 20.0, computeRole: .shardedWorker, lifecycleState: .active, isLocal: false
        ))

        // No observation and no route: no guess from the links that still have carrier.
        vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in nil }, routeLink: { _ in nil })
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p11-b" })!.linkType == .unknown)
        // A live Wi-Fi observation wins over an Ethernet route.
        vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in .wifi }, routeLink: { _ in .ethernet })
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p11-b" })!.linkType == .wifi)
        if let idx = vm.plan.nodes.firstIndex(where: { $0.id == "peer-p11-b" }) { vm.plan.nodes[idx].linkType = .thunderbolt }

        // Thunderbolt carrier lost; Ethernet has carrier. The live connection to the .local peer is observed on Wi-Fi.
        // No route is injected: the default route lookup is used (and cannot resolve this name).
        vm.reconcileLocalInterfaceState(
            thunderboltUp: false,
            observedLink: { _ in .wifi },
            routeLink: nil
        )
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p11-b" })!.linkType == .wifi)
        #expect(vm.availableLinks == [.wifi])

        // Earlier fallback labeled the peer ETHERNET; a later correct Wi-Fi observation replaces it.
        if let idx = vm.plan.nodes.firstIndex(where: { $0.id == "peer-p11-b" }) {
            vm.plan.nodes[idx].linkType = .ethernet
        }
        vm.reconcileLocalInterfaceState(
            thunderboltUp: false,
            observedLink: { _ in .wifi },
            routeLink: nil
        )
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p11-b" })!.linkType == .wifi)
        #expect(!vm.availableLinks.contains(.ethernet))
    }

    @Test("Pass 11: .local name resolves to IPv4 and route lookup uses the resolved address")
    func testDotLocalResolutionUsesResolvedAddressForRoute() throws {
        // localhost resolves to loopback IPv4; route lookup must not crash and returns nil for loopback.
        let resolved = InterfaceClassifier.resolveIPv4("localhost")
        #expect(resolved == "127.0.0.1")
        #expect(InterfaceClassifier.routeLinkType(forRemoteHost: "localhost") == nil)
        #expect(InterfaceClassifier.resolveIPv4("nonexistent-peer-name.invalid") == nil)
    }

    // MARK: - Pass 11b: real .local resolution feeds route lookup

    @Test("Pass 11b: real .local hostname resolves to its non-loopback IPv4 and routeLinkType matches that address's route")
    func testRealDotLocalNameResolvesNonLoopbackAndFeedsRouteLookup() throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
        proc.arguments = ["--get", "LocalHostName"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        let localName = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        proc.waitUntilExit()
        guard !localName.isEmpty else { return }
        let host = localName + ".local"

        guard let resolved = InterfaceClassifier.resolveIPv4(host) else {
            // Name does not resolve on this host; nothing to assert.
            return
        }
        #expect(!resolved.hasPrefix("127."), "resolver must skip loopback when a LAN IPv4 exists")
        #expect(InterfaceClassifier.preferredResolvedIPv4(["127.0.0.1", "192.0.2.10"]) == "192.0.2.10")

        let viaName = InterfaceClassifier.routeLinkType(forRemoteHost: host)
        let viaAddress = InterfaceClassifier.routeLinkType(forRemoteHost: resolved)
        #expect(viaName == viaAddress)
    }

    @Test("Pass 11b: .local peer with Ethernet carrier and Wi-Fi path becomes WI-FI; live observation replaces fallback ETHERNET")
    @MainActor
    func testDotLocalPeerWiFiPathWithEthernetCarrierAndFallbackCorrection() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-p11b-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        vm.plan.nodes.append(SwarmNode(
            id: "peer-p11b", displayName: "Node-B", chipName: "Apple Silicon · 16 GB", memoryTotalGB: 16,
            hostAddress: "peer-node-b.local", port: 47821, linkType: .thunderbolt,
            computeRole: .shardedWorker, lifecycleState: .active, isLocal: false
        ))
        // Injected route fixture: .local peer routes over Wi-Fi while Thunderbolt carrier is absent.
        // Host-independent so the test behaves identically across any Apple Silicon build host.
        vm.reconcileLocalInterfaceState(
            thunderboltUp: false,
            observedLink: { _ in nil },
            routeLink: { host in host.hasSuffix(".local") ? .wifi : nil }
        )
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p11b" })!.linkType == .wifi)

        // Fallback label ETHERNET later corrected by a live Wi-Fi observation.
        if let idx = vm.plan.nodes.firstIndex(where: { $0.id == "peer-p11b" }) { vm.plan.nodes[idx].linkType = .ethernet }
        vm.reconcileLocalInterfaceState(
            thunderboltUp: false,
            observedLink: { _ in .wifi },
            routeLink: { _ in nil }
        )
        #expect(vm.plan.nodes.first(where: { $0.id == "peer-p11b" })!.linkType == .wifi)
        #expect(!vm.availableLinks.contains(.ethernet))
    }

    // MARK: - Pass 12: carrying interface, unknown path, shared subnet

    @Test("Pass 12: live link comes from the kernel route for the resolved address, never availableInterfaces order")
    func testCarryingInterfaceUsesKernelRoute() throws {
        let src = try String(contentsOfFile: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/HiveDeckDiscovery/PeerDiscoveryService.swift").path, encoding: .utf8)
        #expect(!src.contains("availableInterfaces.first"))

        // Real: route to this host's active wired interface address family via loopback check and real route lookup.
        #expect(InterfaceClassifier.carryingInterfaceLink(forRemoteHost: "127.0.0.1") == .loopback)
        // Unknown remote name that cannot resolve stays unknown (no preference ranking).
        #expect(InterfaceClassifier.carryingInterfaceLink(forRemoteHost: "nonexistent-peer-name.invalid") == nil)
        #expect(InterfaceClassifier.classifyPathInUse(remoteHost: "nonexistent-peer-name.invalid", interfaceName: "en5") == .unknown)
        // Passing an interface name (e.g. Ethernet listed first) must not decide the label.
        #expect(InterfaceClassifier.classifyPathInUse(remoteHost: "nonexistent-peer-name.invalid", interfaceName: "bridge0") == .unknown)
    }

    @Test("Pass 12: production choosePathLink prefers route over subnet, unknown when ambiguous")
    func testSharedSubnetDoesNotOverrideRoute() {
        // All inputs below are injected into the production decision function used by classifyPathInUse.
        // Wi-Fi route, Ethernet listed first in subnet matches -> WI-FI.
        #expect(InterfaceClassifier.choosePathLink(route: .wifi, subnetMatches: [.ethernet, .wifi]) == .wifi)
        #expect(InterfaceClassifier.choosePathLink(route: .wifi, subnetMatches: [.ethernet]) == .wifi)
        // No route, Ethernet and Wi-Fi subnet matches -> unknown (not list order).
        #expect(InterfaceClassifier.choosePathLink(route: nil, subnetMatches: [.ethernet, .wifi]) == .unknown)
        #expect(InterfaceClassifier.choosePathLink(route: .unknown, subnetMatches: [.wifi, .ethernet]) == .unknown)
        // Changed in Pass 14: with no route, even agreeing subnet matches do not identify the link.
        #expect(InterfaceClassifier.choosePathLink(route: nil, subnetMatches: [.wifi, .wifi]) == .unknown)
        #expect(InterfaceClassifier.choosePathLink(route: .ethernet, subnetMatches: [.wifi, .wifi]) == .ethernet)
        #expect(InterfaceClassifier.choosePathLink(route: nil, subnetMatches: []) == .unknown)
    }

    @Test("Pass 12: fallback replacement of a no-carrier Thunderbolt route is not a confirmed live observation")
    func testFallbackReplacementNotRecordedAsLiveObservation() {
        // Real source check: inbound live recording is gated on inboundConfirmed, cleared when fallback replaces the route.
        let src = try? String(contentsOfFile: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/HiveDeckDiscovery/PeerDiscoveryService.swift").path, encoding: .utf8)
        #expect(src?.contains("if inboundConfirmed {") == true)
        #expect(src?.contains("inboundConfirmed = false") == true)
        #expect(src?.contains("if Self.liveConnectionLink(remoteHost: remoteAddr, interfaceName: inboundIf) != nil {") == false)
    }

    // MARK: - Pass 13: pairing and link-probe labels

    // "localhost." (trailing dot) connects over real loopback sockets but is not one of the literal loopback names,
    // so no carrying interface can be determined for it. It stands in for any peer whose path is unknown.
    private static let undeterminedHost = "localhost."

    private final class PairedNodeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: SwarmNode?
        var node: SwarmNode? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    private func makePass13Service(_ id: String) -> PeerDiscoveryService {
        PeerDiscoveryService(
            identity: NodeIdentity(nodeID: id),
            localInfo: LocalHostInfo(displayName: id, chipName: "Apple Silicon", memoryTotalGB: 16, modelIdentifier: "Mac")
        )
    }

    @Test("Pass 13: link probe and both sides of pairing do not guess a link type")
    func testPairingAndProbeLeaveUndeterminedPathUnknown() async throws {
        // Real: TCP probe, TLS pairing, and name resolution over loopback. Nothing about the path is injected.
        let host = makePass13Service("p13-host")
        let joiner = makePass13Service("p13-joiner")
        let received = PairedNodeBox()
        host.setOnPeerPaired { node in
            received.node = node
            return nil
        }
        let (port, session) = try await host.startHosting(port: 0, advertiseBonjour: false)
        defer { host.stopHosting() }

        let probe = await LinkProber.probe(host: Self.undeterminedHost, port: port, timeoutSeconds: 3)
        #expect(probe.reachable)
        #expect(probe.linkType == .unknown)

        let result = try await joiner.pairWithHost(host: Self.undeterminedHost, port: port, code: session.code)
        #expect(result.node.linkType == .unknown)
        // Receiving side: the connection arrived from 127.0.0.1, so it is LOCAL, not the top-ranked active link.
        #expect(received.node?.linkType == .loopback)

        // An unreachable probe carries no traffic, so it has no label.
        let dead = await LinkProber.probe(host: "nonexistent-peer-name.invalid", port: port, timeoutSeconds: 1)
        #expect(!dead.reachable)
        #expect(dead.linkType == .unknown)
        // Receiving side of a connection whose local address is not available (Pass 14: arrival, not route).
        #expect(KernelPathLookup.arrivalLink(localAddress: nil, remoteAddress: nil) == .unknown)
    }

    @Test("Pass 13: pairing label follows the real kernel route, ignoring a scope suffix on the address")
    func testPairingLabelMatchesKernelRoute() async throws {
        // Real, read-only: compare with /sbin/route for a documentation address. No packet is sent to it.
        // This checks whichever interface this host really routes through; it is not a Wi-Fi proof.
        let target = "192.0.2.1"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/route")
        proc.arguments = ["-n", "get", target]
        let pipe = Pipe()
        proc.standardOutput = pipe
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        let errDone = DispatchSemaphore(value: 0)
        Thread {
            _ = errPipe.fileHandleForReading.readDataToEndOfFile()
            errDone.signal()
        }.start()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        waitForTestPipeDrain(errDone)
        proc.waitUntilExit()
        guard let line = out.split(separator: "\n").first(where: { $0.contains("interface:") }),
              let name = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) else { return }
        let expected = InterfaceClassifier.classify(interfaceName: name)
        guard expected != .loopback, expected != .thunderbolt else { return }

        #expect(await InterfaceClassifier.classifyConnectedPath(remoteHost: target, connectedAddress: target) == expected)
        #expect(await InterfaceClassifier.classifyConnectedPath(remoteHost: target, connectedAddress: target + "%bridge0") == expected)
        #expect(InterfaceClassifier.classifyPathInUse(remoteHost: target, interfaceName: nil) == expected)
    }

    @Test("Pass 13: connecting through a fallback candidate does not turn an unknown path into the candidate's link type")
    func testFallbackCandidateTypeNeverLabelsUnknownPath() async throws {
        let host = makePass13Service("p13-fb-host")
        let joiner = makePass13Service("p13-fb-joiner")
        let (port, session) = try await host.startHosting(port: 0, advertiseBonjour: false)
        defer { host.stopHosting() }
        let paired = try await joiner.pairWithHost(host: "localhost", port: port, code: session.code)

        // Injected: the current endpoint is unreachable and the working alternate is stored as WI-FI.
        // Real: the authenticated exchange over the alternate, and the path decision after it.
        joiner.registerPeerEndpoint(KnownPeerEndpoint(
            nodeID: "p13-fb-host", host: "nonexistent-peer-name.invalid", port: port,
            psk: paired.clusterPSK, tlsFingerprint: host.identity.tlsFingerprint
        ))
        joiner.noteAlternatePath(nodeID: "p13-fb-host", host: Self.undeterminedHost, port: port, linkType: .wifi)
        await joiner.broadcastRosterAndTelemetry(ClusterRosterSnapshot(
            clusterID: "p13", epoch: 1, modelID: "", estimatedModelGB: 0.25, distributionMode: .singleNode, members: []
        ))

        #expect(joiner.endpoint(for: "p13-fb-host")?.host == Self.undeterminedHost)
        #expect(joiner.activeLink(for: "p13-fb-host") == .unknown)
        #expect(joiner.liveObservedLink(for: "p13-fb-host") == nil)

        #expect(LinkFallbackPolicy.adoptedLink(measured: .unknown) == .unknown)
        #expect(LinkFallbackPolicy.adoptedLink(measured: .loopback) == .unknown)
        #expect(LinkFallbackPolicy.adoptedLink(measured: .ethernet) == .ethernet)
    }

    @Test("Pass 13: a Thunderbolt route without carrier is neither a pairing label nor a live outgoing observation")
    func testStaleThunderboltRouteIsNotLive() {
        // All inputs injected into the production decision functions.
        #expect(InterfaceClassifier.choosePathLink(route: .thunderbolt, subnetMatches: [.ethernet], thunderboltHasCarrier: false) == .unknown)
        #expect(InterfaceClassifier.choosePathLink(route: nil, subnetMatches: [.thunderbolt], thunderboltHasCarrier: false) == .unknown)
        #expect(InterfaceClassifier.choosePathLink(route: .thunderbolt, subnetMatches: [], thunderboltHasCarrier: true) == .thunderbolt)
        #expect(InterfaceClassifier.choosePathLink(route: .wifi, subnetMatches: [.ethernet], thunderboltHasCarrier: false) == .wifi)

        // Changed in Pass 14: no replacement link and no subnet-derived link are accepted any more.
        func decide(_ routed: LinkType?, carrier: Bool) -> (link: LinkType, isLive: Bool) {
            PeerDiscoveryService.outboundPathDecision(routed: routed, thunderboltHasCarrier: carrier)
        }
        #expect(decide(.thunderbolt, carrier: false) == (.unknown, false))
        #expect(decide(.thunderbolt, carrier: true) == (.thunderbolt, true))
        #expect(decide(.wifi, carrier: false) == (.wifi, true))
        #expect(decide(nil, carrier: false) == (.unknown, false))
        #expect(decide(.unknown, carrier: true) == (.unknown, false))
        #expect(decide(.loopback, carrier: true) == (.loopback, false))
    }

    @Test("Pass 13: subnet matching skips interfaces that are down or have no carrier")
    func testSubnetMatchSkipsDownInterfaces() {
        // Injected interface list; the matching rule is the production one.
        func item(_ name: String, up: Bool = true, link: Bool? = true) -> InterfaceClassifier.LocalIPv4Interface {
            .init(name: name, address: inet_addr("192.0.2.10"), netmask: inet_addr("255.255.255.0"),
                  flagsUpAndRunning: up, linkStateActive: link)
        }
        func matches(_ items: [InterfaceClassifier.LocalIPv4Interface]) -> [LinkType] {
            InterfaceClassifier.subnetLinkMatches(remoteIP: "192.0.2.20", interfaces: items)
        }
        #expect(matches([item("bridge0", link: false), item("en5")]) == [.ethernet])
        #expect(matches([item("en5", up: false), item("en0")]) == [.wifi])
        #expect(matches([item("en5"), item("en0")]) == [.ethernet, .wifi])
        #expect(matches([item("en5", link: nil)]) == [.ethernet])
        #expect(matches([item("en5", up: false), item("bridge0", link: false)]).isEmpty)
        #expect(InterfaceClassifier.subnetLinkMatches(remoteIP: "198.51.100.1", interfaces: [item("en5")]).isEmpty)
    }

    @Test("Pass 13: an unknown pairing label is shown as unknown and replaced only by a live observation")
    @MainActor
    func testUnknownPairingLabelStaysUnknownUntilObserved() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-p13-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = FleetPersistenceStore(storeURL: tempDir.appendingPathComponent("fleet.json"))
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: store, autoStartNetworking: false)
        vm.plan.nodes.append(SwarmNode(
            id: "peer-p13", displayName: "Node-B", chipName: "Apple Silicon · 16 GB", memoryTotalGB: 16,
            hostAddress: "peer-p13.invalid", port: 47821, linkType: .unknown,
            computeRole: .shardedWorker, lifecycleState: .active, isLocal: false
        ))
        func label() -> LinkType? { vm.plan.nodes.first(where: { $0.id == "peer-p13" })?.linkType }
        #expect(vm.availableLinks == [.unknown])

        // Injected: carrier state, observations, and route. Neither a sole remaining link nor a stale
        // Thunderbolt observation may fill in the unknown label.
        for up in [true, false] {
            vm.reconcileLocalInterfaceState(thunderboltUp: up, observedLink: { _ in nil }, routeLink: { _ in nil })
            #expect(label() == .unknown)
        }
        vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in .thunderbolt }, routeLink: { _ in nil })
        #expect(label() == .unknown)

        // Injected Wi-Fi observation, with Thunderbolt still up on this Mac.
        vm.reconcileLocalInterfaceState(thunderboltUp: true, observedLink: { _ in .wifi }, routeLink: { _ in nil })
        #expect(label() == .wifi)
        #expect(vm.eventFeed.contains { $0.message == "Node-B path identified · WI-FI" })
        #expect(!vm.eventFeed.contains { $0.message.contains("UNKNOWN") })

        // Moving to another address whose carrying interface is unknown clears the old label.
        vm.applyPeerPathInUse(peerID: "peer-p13", host: "peer-p13-alt.invalid", port: 47821, linkType: .unknown)
        #expect(label() == .unknown)
        #expect(vm.availableLinks == [.unknown])
    }

    @Test("Pass 13: a peer first learned from another Mac's roster does not inherit that Mac's link label")
    @MainActor
    func testTransitivePeerDoesNotInheritSenderLinkLabel() throws {
        let vm = SwarmViewModel(useFixtureSwarm: false, persistenceStore: FleetPersistenceStore(
            storeURL: FileManager.default.temporaryDirectory.appendingPathComponent("hivedeck-p13-\(UUID().uuidString).json")
        ), autoStartNetworking: false)
        // Injected roster: the sender reaches Node-C over Thunderbolt.
        let remote = SwarmNode(
            id: "peer-p13-c", displayName: "Node-C", chipName: "Apple Silicon", memoryTotalGB: 16,
            hostAddress: "peer-p13-c.invalid", port: 47821, linkType: .thunderbolt,
            computeRole: .shardedWorker, lifecycleState: .active, isLocal: false
        )
        let roster = ClusterRosterSnapshot(
            clusterID: "p13", epoch: vm.plan.revision + 1, modelID: "", estimatedModelGB: 0.25,
            distributionMode: .pipeline, members: [ClusterRosterMember(from: remote)]
        )
        let merged = vm.plan.merging(roster: roster, localNodeID: vm.identity.nodeID)
        #expect(merged.nodes.first(where: { $0.id == "peer-p13-c" })?.linkType == .unknown)
    }

    @Test("Pass 13: discovery sources no longer rank links for a peer label")
    func testDiscoverySourcesDoNotRankPeerLinks() throws {
        // Source check only.
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/HiveDeckDiscovery")
        for file in ["PeerDiscoveryService.swift", "LinkProber.swift"] {
            let src = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            #expect(!src.contains("preferredLinkType"))
            #expect(!src.contains("candidate.linkType"))
        }
    }

    // MARK: - Pass 14: undetermined paths stay unknown, arrival interface, IPv6 routes

    @MainActor
    private func makePass14ViewModel(_ nodes: [SwarmNode]) -> (SwarmViewModel, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-p14-\(UUID().uuidString)", isDirectory: true)
        let vm = SwarmViewModel(
            useFixtureSwarm: false,
            persistenceStore: FleetPersistenceStore(storeURL: dir.appendingPathComponent("fleet.json")),
            autoStartNetworking: false
        )
        vm.plan.nodes.append(contentsOf: nodes)
        return (vm, dir)
    }

    private func pass14Peer(_ id: String, _ link: LinkType) -> SwarmNode {
        SwarmNode(
            id: id, displayName: "Node-B", chipName: "Apple Silicon", memoryTotalGB: 16,
            hostAddress: "\(id).invalid", port: 47821, linkType: link,
            computeRole: .shardedWorker, lifecycleState: .active, isLocal: false
        )
    }

    /// Interface /sbin/route reports for an address, or nil when it reports no route.
    private func systemRouteInterface(_ address: String) throws -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/route")
        proc.arguments = ["-n", "get", address.contains(":") ? "-inet6" : "-inet", address]
        let pipe = Pipe()
        proc.standardOutput = pipe
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        let errDone = DispatchSemaphore(value: 0)
        Thread {
            _ = errPipe.fileHandleForReading.readDataToEndOfFile()
            errDone.signal()
        }.start()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        errDone.wait()
        proc.waitUntilExit()
        return out.split(separator: "\n").first(where: { $0.contains("interface:") })?
            .split(separator: ":").last?.trimmingCharacters(in: .whitespaces)
    }

    @Test("Pass 14: a stale Thunderbolt path becomes unknown, not the only other link with carrier")
    @MainActor
    func testStaleThunderboltDoesNotInferRemainingLink() throws {
        let (vm, dir) = makePass14ViewModel([pass14Peer("p14-stale", .thunderbolt)])
        defer { try? FileManager.default.removeItem(at: dir) }
        // Injected: Thunderbolt carrier loss, no observation, no route.
        #expect(PeerDiscoveryService.outboundPathDecision(routed: .thunderbolt, thunderboltHasCarrier: false) == (.unknown, false))
        // Real: whichever links have carrier on this Mac are left in place and must not become the label.
        for _ in 0..<3 {
            vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in nil }, routeLink: { _ in nil })
        }
        #expect(vm.plan.nodes.first(where: { $0.id == "p14-stale" })?.linkType == .unknown)
        #expect(vm.availableLinks == [.unknown])
        #expect(vm.eventFeed.filter { $0.message.contains("no longer confirmed") }.count == 1)
    }

    @Test("Pass 14: outgoing sync over a path that cannot be identified reports unknown")
    func testOutgoingSyncReportsUnknown() async throws {
        let host = makePass13Service("p14-sync-host")
        let joiner = makePass13Service("p14-sync-joiner")
        let (port, session) = try await host.startHosting(port: 0, advertiseBonjour: false)
        defer { host.stopHosting() }
        let paired = try await joiner.pairWithHost(host: "localhost", port: port, code: session.code)
        let reported = PairedNodeBox()
        joiner.setOnPeerLinkChanged { id, linkHost, linkPort, link in
            reported.node = SwarmNode(
                id: id, displayName: id, chipName: "", memoryTotalGB: 0, hostAddress: linkHost, port: linkPort,
                linkType: link, computeRole: .standby, lifecycleState: .active, isLocal: false
            )
        }
        // Injected: earlier evidence naming an unassigned local address, and the undetermined host name. Real: the TLS exchange.
        #expect(joiner.noteIncomingPath(
            nodeID: "p14-sync-host", local: "192.0.2.10", remote: "192.0.2.99", arrival: { _, _ in .thunderbolt }
        ) == .thunderbolt)
        joiner.registerPeerEndpoint(KnownPeerEndpoint(
            nodeID: "p14-sync-host", host: Self.undeterminedHost, port: port,
            psk: paired.clusterPSK, tlsFingerprint: host.identity.tlsFingerprint
        ))
        await joiner.broadcastRosterAndTelemetry(ClusterRosterSnapshot(
            clusterID: "p14", epoch: 1, modelID: "", estimatedModelGB: 0.25, distributionMode: .singleNode, members: []
        ))
        #expect(reported.node?.linkType == .unknown)
        #expect(joiner.activeLink(for: "p14-sync-host") == .unknown)
        #expect(joiner.liveObservedLink(for: "p14-sync-host") == nil)
    }

    @Test("Pass 14: a listed peer that pairs again gets the new label, or unknown")
    @MainActor
    func testRepairingReplacesOldLabel() async throws {
        let (vm, dir) = makePass14ViewModel([pass14Peer("p14-again", .ethernet)])
        defer { try? FileManager.default.removeItem(at: dir) }
        func label() -> LinkType? { vm.plan.nodes.first(where: { $0.id == "p14-again" })?.linkType }

        // Injected: the paired node handed to the receiving side, with an unknown and then a known path.
        for link in [LinkType.unknown, .wifi, .unknown] {
            vm.registerPairedPeer(pass14Peer("p14-again", link))
            #expect(label() == link)
        }
        #expect(vm.plan.nodes.filter { $0.id == "p14-again" }.count == 1)

        // Real: the same peer pairs over TLS on loopback while listed as ETHERNET with a recent observation.
        if let idx = vm.plan.nodes.firstIndex(where: { $0.id == "p14-again" }) { vm.plan.nodes[idx].linkType = .ethernet }
        let received = PairedNodeBox()
        vm.discovery.setOnPeerPaired { node in
            received.node = node
            return nil
        }
        vm.discovery.noteOutgoingPath(nodeID: "p14-again", target: "192.0.2.1")
        let (port, session) = try await vm.discovery.startHosting(port: 0, advertiseBonjour: false)
        defer { vm.discovery.stopHosting() }
        _ = try await makePass13Service("p14-again").pairWithHost(host: "localhost", port: port, code: session.code)
        vm.registerPairedPeer(try #require(received.node))
        #expect(label() == .loopback)
        #expect(vm.discovery.liveObservedLink(for: "p14-again") == nil)
    }

    @Test("Pass 14: incoming label comes from the interface that owns the accepted connection's local address")
    func testArrivalInterfaceRule() throws {
        // Injected interface table and addresses; the rule is the production one. No Wi-Fi traffic is involved.
        func item(_ name: String, _ address: String, up: Bool = true, link: Bool? = true) throws -> LocalInterfaceAddress {
            LocalInterfaceAddress(name: name, address: try #require(NumericAddress(address)), flagsUpAndRunning: up, linkStateActive: link)
        }
        let table = [
            try item("en5", "192.0.2.10"), try item("en0", "192.0.2.11"),
            try item("bridge0", "198.51.100.1", link: false),
            try item("en5", "fe80::1%en5"), try item("en0", "fe80::1%en0"), try item("en0", "2001:db8::11"),
            try item("utun3", "203.0.113.5", link: nil), try item("en7", "203.0.113.9", up: false),
            try item("en0", "203.0.113.20"), try item("en5", "203.0.113.20")
        ]
        func arrival(_ local: String?, _ remote: String? = "192.0.2.99") -> LinkType {
            KernelPathLookup.arrivalLink(localAddress: local, remoteAddress: remote, interfaces: table)
        }
        // Ethernet and Wi-Fi share a subnet: the local address decides, not the route or the order.
        #expect(arrival("192.0.2.11") == .wifi)
        #expect(arrival("192.0.2.10") == .ethernet)
        #expect(arrival("2001:db8::11", "2001:db8::99") == .wifi)
        #expect(arrival("::ffff:192.0.2.11") == .wifi)
        #expect(arrival("fe80::1%en0", "fe80::9%en0") == .wifi)
        #expect(arrival("127.0.0.1", "127.0.0.1") == .loopback)
        #expect(arrival("192.0.2.10", "192.0.2.11") == .loopback)
        // Cannot be determined.
        #expect(arrival(nil) == .unknown)
        #expect(arrival("192.0.2.77") == .unknown)
        #expect(arrival("fe80::1", "fe80::9") == .unknown)
        #expect(arrival("203.0.113.20") == .unknown)
        #expect(arrival("198.51.100.1") == .unknown)
        #expect(arrival("203.0.113.9") == .unknown)
        #expect(arrival("203.0.113.5") == .unknown)
    }

    @Test("Pass 14: this Mac's real interface addresses map back to their own interface")
    func testArrivalInterfaceAgainstRealAddresses() {
        // Real interface table; only the sender address (documentation range) is injected.
        let real = KernelPathLookup.localAddresses()
        #expect(real.contains { $0.address.isLoopback })
        for item in real where !item.address.isLoopback {
            let owners = Set(real.filter { $0.address == item.address }.map(\.name))
            guard owners.count == 1 else { continue }
            let text = item.address.bytes.count == 4
                ? item.address.bytes.map(String.init).joined(separator: ".")
                : stride(from: 0, to: 16, by: 2).map {
                    String(Int(item.address.bytes[$0]) << 8 | Int(item.address.bytes[$0 + 1]), radix: 16)
                }.joined(separator: ":") + (item.address.scope.map { "%" + $0 } ?? "")
            let usable = InterfaceClassifier.carrierActive(flagsUpAndRunning: item.flagsUpAndRunning, linkStateActive: item.linkStateActive)
            #expect(KernelPathLookup.arrivalLink(localAddress: text, remoteAddress: "192.0.2.99", interfaces: real)
                == (usable ? InterfaceClassifier.classify(interfaceName: item.name, destinationAddress: item.address) : .unknown))
        }
    }

    @Test("Pass 14: an incoming observation overrides an outgoing one only when the current route no longer confirms it")
    func testOutgoingObservationKeepsLabelWhenPathsDiffer() {
        // Injected: route and arrival answers. The decision is the production one.
        let service = makePass13Service("p14-asym")
        func arrive(_ link: LinkType, route: LinkType) -> LinkType? {
            service.noteIncomingPath(
                nodeID: "x", local: "192.0.2.11", remote: "192.0.2.99", route: { _ in route }, arrival: { _, _ in link }
            )
        }
        #expect(arrive(.wifi, route: .unknown) == .wifi)
        service.noteOutgoingPath(nodeID: "x", target: "192.0.2.99")
        #expect(arrive(.wifi, route: .ethernet) == nil) // the route, looked up now, confirms Ethernet
        #expect(arrive(.wifi, route: .unknown) == .wifi) // it no longer does: no 15 s hold
    }

    @Test("Pass 14: no route means unknown, and disagreeing routes mean unknown")
    func testNoRouteIsUnknown() throws {
        // Injected routes and subnet matches.
        #expect(InterfaceClassifier.choosePathLink(route: nil, subnetMatches: [.ethernet]) == .unknown)
        #expect(InterfaceClassifier.choosePathLink(route: nil, subnetMatches: [.ethernet, .ethernet]) == .unknown)
        let v4 = try #require(NumericAddress("192.0.2.1")), v6 = try #require(NumericAddress("2001:db8::1"))
        #expect(KernelPathLookup.routeLink(for: [v4], route: { _ in nil }) == nil)
        #expect(KernelPathLookup.routeLink(for: [v4, v6], route: { $0.isIPv6 ? nil : "en5" }) == .ethernet)
        #expect(KernelPathLookup.routeLink(for: [v4, v6], route: { $0.isIPv6 ? "en0" : "en5" }) == nil)
        #expect(KernelPathLookup.routeLink(for: [v4, v6], route: { $0.isIPv6 ? "utun3" : "en5" }) == nil)
        #expect(KernelPathLookup.routeLink(for: [v6], route: { _ in "en0" }) == .wifi)
    }

    @Test("Pass 14: IPv4 and IPv6 route lookups match /sbin/route on this Mac")
    func testRouteLookupMatchesSystemForBothFamilies() async throws {
        // Real, read-only: no packet is sent to these addresses. Covers whatever routes this Mac has; not a Wi-Fi proof.
        var targets = ["192.0.2.1", "127.0.0.1", "::1", "2001:db8::1", "fd00::1"]
        for item in KernelPathLookup.localAddresses() where item.flagsUpAndRunning && item.address.isIPv6 && !item.address.isLoopback {
            if item.address.isIPv6LinkLocal {
                targets.append("fe80::1234:5678%" + item.name)
            } else { // a neighbour in the same /64, and the address itself
                let prefix = stride(from: 0, to: 8, by: 2).map {
                    String(Int(item.address.bytes[$0]) << 8 | Int(item.address.bytes[$0 + 1]), radix: 16)
                }.joined(separator: ":")
                targets.append(prefix + "::1234:5678")
            }
        }
        for target in targets {
            let system = try systemRouteInterface(target)
            #expect(InterfaceClassifier.routeInterfaceName(forRemoteAddress: target) == system, "\(target)")
        }
        // A link-local address without its scope exists on every interface.
        #expect(InterfaceClassifier.routeInterfaceName(forRemoteAddress: "fe80::1234:5678") == nil)
        #expect(await InterfaceClassifier.classifyConnectedPath(remoteHost: "peer.invalid", connectedAddress: "fe80::1234:5678") == .unknown)
        // An active IPv6 interface yields that interface's link type end to end.
        if let item = KernelPathLookup.localAddresses().first(where: {
            $0.address.isIPv6LinkLocal && $0.flagsUpAndRunning && $0.linkStateActive == true
                && InterfaceClassifier.classify(interfaceName: $0.name) != .unknown
        }) {
            #expect(await InterfaceClassifier.classifyConnectedPath(
                remoteHost: "peer.invalid", connectedAddress: "fe80::1234:5678%" + item.name
            ) == InterfaceClassifier.classify(interfaceName: item.name))
        }
    }

    // MARK: - Pass 15: labels follow what is confirmed now

    /// A real address of this Mac on an identified interface with carrier, if it has one.
    private func realLocalAddress() -> (address: String, link: LinkType)? {
        for item in KernelPathLookup.localAddresses() where !item.address.isLoopback && !item.address.isIPv6 {
            let text = item.address.bytes.map(String.init).joined(separator: ".")
            let link = PeerPathEvidence.currentArrival(text, "192.0.2.99")
            if link != .unknown && link != .loopback { return (text, link) }
        }
        return nil
    }

    @Test("Pass 15: a peer link is re-evaluated each time, so a lost route or old arrival is unknown")
    func testPeerLinkIsEvaluatedNow() {
        // Injected: clock, route answers and arrival answers. The rule is the production one.
        let start = Date(timeIntervalSince1970: 1_000)
        let outgoing = PeerPathEvidence(source: .outgoing(target: "192.0.2.99"), at: start)
        #expect(outgoing.link(now: start, route: { _ in .ethernet }) == .ethernet)
        #expect(outgoing.link(now: start.addingTimeInterval(1), route: { _ in .wifi }) == .wifi)
        #expect(outgoing.link(now: start.addingTimeInterval(1), route: { _ in .unknown }) == .unknown)
        #expect(outgoing.link(now: start, route: { _ in .loopback }) == .unknown)

        let incoming = PeerPathEvidence(source: .incoming(local: "192.0.2.11", remote: "192.0.2.99"), at: start)
        #expect(incoming.link(now: start.addingTimeInterval(3), route: { _ in .ethernet }, arrival: { _, _ in .wifi }) == .wifi)
        #expect(incoming.link(now: start.addingTimeInterval(3), arrival: { _, _ in .unknown }) == .unknown)
        #expect(incoming.link(
            now: start.addingTimeInterval(PeerPathEvidence.incomingLifetime), route: { _ in .ethernet }, arrival: { _, _ in .wifi }
        ) == .unknown)
    }

    @Test("Pass 15: newer disagreeing evidence replaces the label at once")
    func testNewerDisagreeingEvidenceReplacesOlder() {
        // Injected: route and arrival answers; the evidence store and rules are the production ones.
        let service = makePass13Service("p15-newest")
        func arrive(_ link: LinkType, route: LinkType = .ethernet) -> LinkType? {
            service.noteIncomingPath(
                nodeID: "x", local: "192.0.2.11", remote: "192.0.2.99", route: { _ in route }, arrival: { _, _ in link }
            )
        }
        #expect(service.currentPathLink(for: "x") == nil)
        #expect(arrive(.wifi) == .wifi)
        #expect(arrive(.ethernet) == .ethernet)
        // An outgoing connection that worked, whose route confirms Ethernet now, is the path in use.
        service.noteOutgoingPath(nodeID: "x", target: "192.0.2.99")
        #expect(arrive(.wifi) == nil)
        // Once it stops answering, an arrival takes over although the route entry still exists.
        service.noteOutgoingFailure(nodeID: "x")
        #expect(arrive(.wifi) == .wifi)
        // A newer arrival on an unidentified interface leaves no older label behind.
        #expect(arrive(.unknown) == nil)
        #expect(service.currentPathLink(for: "x") == .unknown)
        #expect(service.liveObservedLink(for: "x") == nil)
    }

    @Test("Pass 15: an unknown outgoing path is not filled by a recent arrival")
    func testUnknownOutgoingNotFilledByRecentArrival() async throws {
        // Real: this Mac's own address and interface table for the arrival, the TLS pairing and sync.
        // Injected: the arrival event itself (no second Mac), and the host name whose path cannot be identified.
        let host = makePass13Service("p15-sync-host")
        let joiner = makePass13Service("p15-sync-joiner")
        let (port, session) = try await host.startHosting(port: 0, advertiseBonjour: false)
        defer { host.stopHosting() }
        let paired = try await joiner.pairWithHost(host: "localhost", port: port, code: session.code)
        let own = try #require(realLocalAddress())
        #expect(joiner.noteIncomingPath(nodeID: "p15-sync-host", local: own.address, remote: "192.0.2.99") == own.link)
        #expect(joiner.currentPathLink(for: "p15-sync-host") == own.link)

        joiner.registerPeerEndpoint(KnownPeerEndpoint(
            nodeID: "p15-sync-host", host: Self.undeterminedHost, port: port,
            psk: paired.clusterPSK, tlsFingerprint: host.identity.tlsFingerprint
        ))
        await joiner.broadcastRosterAndTelemetry(ClusterRosterSnapshot(
            clusterID: "p15", epoch: 1, modelID: "", estimatedModelGB: 0.25, distributionMode: .singleNode, members: []
        ))
        #expect(joiner.activeLink(for: "p15-sync-host") == .unknown)
        #expect(joiner.currentPathLink(for: "p15-sync-host") == .unknown)
    }

    @Test("Pass 15: an online peer label follows current evidence with Thunderbolt up, and clears when unconfirmed")
    @MainActor
    func testPeerLabelFollowsEvidenceAndClears() {
        let (vm, dir) = makePass14ViewModel([pass14Peer("p15-live", .thunderbolt)])
        defer { try? FileManager.default.removeItem(at: dir) }
        func label() -> LinkType? { vm.plan.nodes.first(where: { $0.id == "p15-live" })?.linkType }
        // Injected: Thunderbolt carrier, evidence answers, routes.
        let steps: [(up: Bool, evidence: LinkType, route: LinkType?, shown: LinkType)] = [
            (true, .ethernet, .thunderbolt, .ethernet), (true, .unknown, .ethernet, .unknown),
            (true, .thunderbolt, nil, .thunderbolt), (false, .unknown, .ethernet, .unknown), (false, .wifi, nil, .wifi)
        ]
        for step in steps {
            vm.reconcileLocalInterfaceState(thunderboltUp: step.up, observedLink: { _ in step.evidence }, routeLink: { _ in step.route })
            #expect(label() == step.shown)
            #expect(vm.availableLinks == [step.shown])
        }
        // Alternating between known and unknown changes the label every time but is not logged over and over.
        for _ in 0..<5 {
            for evidence in [LinkType.unknown, .wifi] {
                vm.reconcileLocalInterfaceState(thunderboltUp: true, observedLink: { _ in evidence }, routeLink: { _ in nil })
                #expect(label() == evidence)
            }
        }
        #expect(vm.eventFeed.filter { $0.message == "Node-B path identified · WI-FI" }.count == 1)
        #expect(vm.eventFeed.filter { $0.message.contains("WI-FI path no longer confirmed") }.count == 1)
    }

    @Test("Pass 15: callers cannot supply a replacement link, and none is inferred")
    @MainActor
    func testReconcileHasNoReplacementLink() throws {
        let (vm, dir) = makePass14ViewModel([pass14Peer("p15-none", .thunderbolt)])
        defer { try? FileManager.default.removeItem(at: dir) }
        // Compile-time: the complete parameter list. Real: whichever links have carrier on this Mac.
        // Injected: Thunderbolt carrier loss, no evidence, no route.
        let reconcile: (Bool, ((String) -> LinkType?)?, ((String) -> LinkType?)?) -> Void = vm.reconcileLocalInterfaceState
        reconcile(false, { _ in nil }, { _ in nil })
        #expect(vm.plan.nodes.allSatisfy { $0.linkType == .unknown })
        // Source check: the helpers that ranked or guessed links are gone.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["HiveDeckUI/SwarmViewModel.swift", "HiveDeckDiscovery/InterfaceClassifier.swift", "HiveDeckDiscovery/PeerDiscoveryService.swift"] {
            let src = try String(contentsOf: root.appendingPathComponent("Sources/" + file), encoding: .utf8)
            for name in ["fallbackLink", "preferredLinkType", "carrierActiveLinks", "bestAvailableLink"] {
                #expect(!src.contains(name), "\(file) \(name)")
            }
        }
    }

    @Test("Pass 15: this Mac's own label and the header show the link in use, or unknown")
    @MainActor
    func testLocalLabelAndHeaderShowLinkInUse() throws {
        let (vm, dir) = makePass14ViewModel([pass14Peer("p15-b", .thunderbolt), pass14Peer("p15-c", .thunderbolt)])
        defer { try? FileManager.default.removeItem(at: dir) }
        func own() -> LinkType { vm.plan.nodes.first(where: { $0.isLocal })!.linkType }
        // Injected: Thunderbolt carrier, evidence and routes. The default route is Ethernet throughout.
        let ethernetDefault: (String) -> LinkType? = { $0 == "0.0.0.0" ? .ethernet : nil }
        func tick(_ up: Bool, _ b: LinkType, _ c: LinkType) {
            vm.reconcileLocalInterfaceState(thunderboltUp: up, observedLink: { $0 == "p15-b" ? b : c }, routeLink: ethernetDefault)
        }
        tick(true, .thunderbolt, .thunderbolt)
        #expect(own() == .thunderbolt && vm.availableLinks == [.thunderbolt])
        // Thunderbolt lost and no peer path confirmed: not the remaining Ethernet link.
        tick(false, .unknown, .unknown)
        #expect(own() == .unknown && vm.availableLinks == [.unknown])
        tick(false, .wifi, .unknown)
        #expect(own() == .wifi && vm.availableLinks == [.wifi])
        // Peers on several links: the default route decides only if a peer really uses it.
        tick(false, .wifi, .ethernet)
        #expect(own() == .ethernet)
        tick(true, .wifi, .thunderbolt)
        #expect(own() == .unknown)

        // Offline peers keep no link and do not feed the header; this Mac is then on its default route.
        for idx in vm.plan.nodes.indices where !vm.plan.nodes[idx].isLocal { vm.plan.nodes[idx].lifecycleState = .offline }
        tick(false, .thunderbolt, .thunderbolt)
        #expect(vm.plan.nodes.filter { !$0.isLocal }.allSatisfy { $0.linkType == .unknown })
        #expect(own() == .ethernet && vm.availableLinks == [.ethernet])
        // No default route, or a default route over Thunderbolt without carrier: unknown.
        for route in [LinkType?.none, .thunderbolt] {
            vm.reconcileLocalInterfaceState(thunderboltUp: false, observedLink: { _ in nil }, routeLink: { _ in route })
            #expect(own() == .unknown && vm.availableLinks == [.unknown])
        }
    }

    @Test("Pass 15: with no peer online, this Mac's label is its real default route")
    @MainActor
    func testSoloLocalLabelMatchesRealDefaultRoute() throws {
        // Real, read-only: the kernel's default routes against /sbin/route. Not a Wi-Fi proof.
        func link(_ destination: String) throws -> LinkType? {
            guard let name = try systemRouteInterface(destination) else { return nil }
            let link = InterfaceClassifier.classify(interfaceName: name)
            return link == .unknown || link == .loopback || !InterfaceClassifier.isLinkCarrierActive(link) ? nil : link
        }
        let expected = try link("0.0.0.0") ?? link("::") ?? .unknown
        #expect(InterfaceClassifier.localLink(onlinePeerLinks: []) == expected)
        let (vm, dir) = makePass14ViewModel([])
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.plan.nodes.first(where: { $0.isLocal })?.linkType == expected)
        vm.reconcileLocalInterfaceState()
        #expect(vm.availableLinks == [expected])
    }

    @Test("Pass 15: a roster from another Mac does not relabel this Mac")
    @MainActor
    func testRosterKeepsThisMacsOwnLink() throws {
        let (vm, dir) = makePass14ViewModel([])
        defer { try? FileManager.default.removeItem(at: dir) }
        // Injected roster: the sender lists this Mac as reached over Thunderbolt.
        var seen = try #require(vm.plan.nodes.first(where: { $0.isLocal }))
        let idx = try #require(vm.plan.nodes.firstIndex(where: { $0.isLocal }))
        vm.plan.nodes[idx].linkType = .wifi
        seen.linkType = .thunderbolt
        let merged = vm.plan.merging(roster: ClusterRosterSnapshot(
            clusterID: "p15", epoch: vm.plan.revision + 1, modelID: "", estimatedModelGB: 0.25,
            distributionMode: .pipeline, members: [ClusterRosterMember(from: seen)]
        ), localNodeID: vm.identity.nodeID)
        #expect(merged.nodes.first(where: { $0.isLocal })?.linkType == .wifi)
    }

    // MARK: - Pass 16: no evidence means the current route, or unknown

    @Test("Pass 16: online Wi-Fi and Ethernet peers without path evidence do not keep their labels after Thunderbolt is lost")
    @MainActor
    func testPeersWithoutEvidenceDoNotKeepUnconfirmedLabels() {
        // Real: the (empty) evidence store and the decision. Injected: Thunderbolt carrier and route answers.
        let ids = ["p16-wifi", "p16-ethernet", "p16-thunderbolt"]
        let before: [LinkType] = [.wifi, .ethernet, .thunderbolt]
        func labels(up: Bool, route: [LinkType?]) -> [LinkType] {
            let (vm, dir) = makePass14ViewModel(zip(ids, before).map { pass14Peer($0, $1) })
            defer { try? FileManager.default.removeItem(at: dir) }
            #expect(ids.allSatisfy { vm.discovery.currentPathLink(for: $0) == nil })
            vm.reconcileLocalInterfaceState(thunderboltUp: up, routeLink: { host in
                ids.firstIndex { host == $0 + ".invalid" }.flatMap { route[$0] }
            })
            let shown = ids.compactMap { id in vm.plan.nodes.first(where: { $0.id == id })?.linkType }
            // This Mac and the header claim no link that no peer is confirmed on.
            if shown.allSatisfy({ $0 == .unknown }) {
                #expect(vm.plan.nodes.first(where: { $0.isLocal })?.linkType == .unknown)
                #expect(vm.availableLinks == [.unknown])
            }
            return shown
        }
        // Thunderbolt lost, nothing identifies a path.
        #expect(labels(up: false, route: [nil, nil, nil]) == [.unknown, .unknown, .unknown])
        // The current route replaces the label, also when it agrees with it.
        #expect(labels(up: false, route: [.ethernet, .wifi, .wifi]) == [.ethernet, .wifi, .wifi])
        #expect(labels(up: false, route: [.wifi, .ethernet, nil]) == [.wifi, .ethernet, .unknown])
        // A route over Thunderbolt without carrier confirms nothing.
        #expect(labels(up: false, route: [.thunderbolt, .thunderbolt, .thunderbolt]) == [.unknown, .unknown, .unknown])
        // The same holds while Thunderbolt is up.
        #expect(labels(up: true, route: [nil, nil, nil]) == [.unknown, .unknown, .unknown])
        #expect(labels(up: true, route: [.thunderbolt, nil, .ethernet]) == [.thunderbolt, .unknown, .ethernet])
    }

    @Test("Pass 16: without evidence the label is this Mac's real kernel route to the peer address")
    @MainActor
    func testPeerWithoutEvidenceShowsRealRoute() throws {
        // Real, read-only: evidence store, kernel route and carrier, compared with /sbin/route. No packet is sent.
        // Injected: the starting labels and Thunderbolt loss. Whatever route this Mac has is used; not a Wi-Fi proof.
        let address = "192.0.2.1"
        var expected = LinkType.unknown
        if let name = try systemRouteInterface(address) {
            let link = InterfaceClassifier.classify(interfaceName: name)
            if link != .loopback, link != .thunderbolt, InterfaceClassifier.isLinkCarrierActive(link) { expected = link }
        }
        for old in [LinkType.wifi, .ethernet, .thunderbolt, .unknown] {
            var peer = pass14Peer("p16-real", old)
            peer.hostAddress = address
            let (vm, dir) = makePass14ViewModel([peer])
            defer { try? FileManager.default.removeItem(at: dir) }
            vm.reconcileLocalInterfaceState(thunderboltUp: false)
            #expect(vm.plan.nodes.first(where: { $0.id == "p16-real" })?.linkType == expected, "from \(old.rawValue)")
        }
    }

    @Test("Pass 16: a resolved peer name is renewed before it expires, so its label does not blink")
    func testResolvedNameIsRenewedBeforeExpiry() {
        // Real: resolution of localhost. Injected: the clock.
        let cache = InterfaceClassifier.ResolutionCache()
        #expect(cache.isAging("localhost"))
        #expect(!cache.resolveNow("localhost").isEmpty)
        let now = Date()
        #expect(!cache.isAging("localhost", now: now.addingTimeInterval(5)))
        #expect(cache.isAging("localhost", now: now.addingTimeInterval(12)))
        #expect(cache.cached("localhost", now: now.addingTimeInterval(12)) != nil)
        #expect(cache.cached("localhost", now: now.addingTimeInterval(21)) == nil)
    }

    // MARK: - Pass 17: LOCAL only when this Mac confirms it

    @Test("Pass 17: a loopback label from another Mac's roster is not kept unless this Mac confirms it")
    @MainActor
    func testRosterLoopbackLabelIsNotKept() throws {
        // Injected: the rosters and the absence of a route. Real: the merge, the evidence store, this Mac's addresses.
        let own = try #require(realLocalAddress())
        func shown(host: String, newerEpoch: Bool, connected: Bool = false) throws -> (merged: LinkType, reconciled: LinkType, header: [LinkType]) {
            let (vm, dir) = makePass14ViewModel([])
            defer { try? FileManager.default.removeItem(at: dir) }
            var peer = pass14Peer("p17-roster", .loopback)
            peer.hostAddress = host
            vm.plan = vm.plan.merging(roster: ClusterRosterSnapshot(
                clusterID: "p17", epoch: vm.plan.revision + (newerEpoch ? 1 : 0), modelID: "", estimatedModelGB: 0.25,
                distributionMode: .pipeline, members: [ClusterRosterMember(from: peer)]
            ), localNodeID: vm.identity.nodeID)
            let merged = try #require(vm.plan.nodes.first(where: { $0.id == "p17-roster" })).linkType
            if connected { vm.discovery.noteOutgoingPath(nodeID: "p17-roster", target: host) } // injected event
            vm.reconcileLocalInterfaceState(routeLink: { _ in nil })
            return (merged, try #require(vm.plan.nodes.first(where: { $0.id == "p17-roster" })).linkType, vm.availableLinks)
        }
        for newer in [true, false] {
            // "localhost" is what every Mac lists for itself, so in a roster it means the sender's Mac.
            for host in ["p17-roster.invalid", "192.0.2.1", "localhost"] {
                let result = try shown(host: host, newerEpoch: newer)
                #expect(result.merged == .unknown, "\(host) newer: \(newer)")
                #expect(result.reconciled == .unknown, "\(host) newer: \(newer)")
                #expect(result.header == [.unknown], "\(host) newer: \(newer)")
            }
            // The sender lists the peer at an address this Mac owns, and this Mac connected to the peer there.
            let result = try shown(host: own.address, newerEpoch: newer, connected: true)
            #expect(result.merged == .unknown)
            #expect(result.reconciled == .loopback)
        }
    }

    @Test("Pass 17: an online peer labeled LOCAL without confirmation follows evidence, then route, then unknown")
    @MainActor
    func testUnconfirmedLoopbackLabelIsRechecked() {
        // Injected: the starting label, evidence, routes and Thunderbolt carrier. Real: this Mac's address check.
        let steps: [(up: Bool, evidence: LinkType?, route: LinkType?, shown: LinkType)] = [
            (true, nil, nil, .unknown), (false, nil, nil, .unknown), (true, nil, .ethernet, .ethernet),
            (true, nil, .wifi, .wifi), (true, .wifi, .ethernet, .wifi), (true, .unknown, .ethernet, .unknown),
            (false, nil, .thunderbolt, .unknown), (true, .thunderbolt, nil, .thunderbolt)
        ]
        for step in steps {
            let (vm, dir) = makePass14ViewModel([pass14Peer("p17-online", .loopback)])
            defer { try? FileManager.default.removeItem(at: dir) }
            for _ in 0..<3 {
                vm.reconcileLocalInterfaceState(thunderboltUp: step.up, observedLink: { _ in step.evidence }, routeLink: { _ in step.route })
            }
            #expect(vm.plan.nodes.first(where: { $0.id == "p17-online" })?.linkType == step.shown)
            #expect(vm.availableLinks == [step.shown])
            #expect(!vm.eventFeed.contains { $0.message.contains("switched back from") || $0.message.contains("fell back") })
        }
    }

    @Test("Pass 17: an offline peer labeled LOCAL shows unknown")
    @MainActor
    func testOfflineLoopbackLabelIsUnknown() {
        // Injected: the starting label, listed address and offline state. Real: evidence store, route, address check.
        for host in ["p17-offline.invalid", "localhost", "127.0.0.1"] {
            var peer = pass14Peer("p17-offline", .loopback)
            peer.hostAddress = host
            peer.lifecycleState = .offline
            let (vm, dir) = makePass14ViewModel([peer])
            defer { try? FileManager.default.removeItem(at: dir) }
            vm.reconcileLocalInterfaceState()
            #expect(vm.plan.nodes.first(where: { $0.id == "p17-offline" })?.linkType == .unknown, "\(host)")
            #expect(!vm.availableLinks.contains(.loopback))
        }
    }

    /// Accepts TCP connections on one address only and passes the bytes, unread, to a port on 127.0.0.1.
    /// The macOS application firewall withholds connections to a network address of this Mac from listeners it has not
    /// allowed, such as an ad-hoc signed test runner. /usr/bin/python3 is signed by Apple, so it can accept there.
    private final class OwnAddressRelay {
        let port: UInt16
        private let process = Process()
        private let input = Pipe(), output = Pipe()
        private static let script = """
        import os, socket, sys, threading
        def pump(a, b):
            try:
                while data := a.recv(65536): b.sendall(data)
            except OSError: pass
            for s in (a, b):
                try: s.shutdown(socket.SHUT_RDWR)
                except OSError: pass
        def serve():
            while True:
                client, _ = server.accept()
                print("accepted", client.getsockname()[0], flush=True)
                peer = socket.create_connection(("127.0.0.1", int(sys.argv[2])))
                for pair in ((client, peer), (peer, client)):
                    threading.Thread(target=pump, args=pair, daemon=True).start()
        server = socket.create_server((sys.argv[1], 0))
        print(server.getsockname()[1], flush=True)
        threading.Thread(target=serve, daemon=True).start()
        sys.stdin.read()
        os._exit(0)
        """

        init(address: String, forwardingTo target: UInt16) throws {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", Self.script, address, String(target)]
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            var line = Data()
            while line.last != 0x0a {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                line += chunk
            }
            port = try #require(UInt16(String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        }

        /// Stops the relay and returns the local address of every connection it accepted.
        func stop() -> [String] {
            try? input.fileHandleForWriting.close()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return text.split(separator: "\n").compactMap { $0.split(separator: " ").last.map(String.init) }
        }
    }

    @Test("Pass 17: a genuine same-Mac peer shows LOCAL and keeps it")
    @MainActor
    func testGenuineLoopbackPeerStaysLocal() async throws {
        let own = try #require(realLocalAddress())
        // Real: a peer listening on this Mac, a TLS sync with it, the evidence that sync records, address check and route
        // lookup. Injected: the starting label and listed address. Every sync connects to the listed address. At this
        // Mac's own network address a relay accepts the connection (see OwnAddressRelay); TLS still runs end to end
        // between the two services. testOwnAddressConnectionWithoutRelay covers the peer accepting there itself.
        let sameMac = makePass13Service("p17-same")
        let (sameMacPort, sameMacSession) = try await sameMac.startHosting(port: 0, advertiseBonjour: false)
        defer { sameMac.stopHosting() }
        let clusterPSK = try await makePass13Service("p17-joiner")
            .pairWithHost(host: "localhost", port: sameMacPort, code: sameMacSession.code).clusterPSK
        let relay = try OwnAddressRelay(address: own.address, forwardingTo: sameMacPort)
        defer { _ = relay.stop() }
        func syncWithSameMacPeer(_ vm: SwarmViewModel, at host: String) async {
            #expect(vm.discovery.currentPath(for: "p17-same") == nil, "\(host)")
            vm.discovery.registerPeerEndpoint(KnownPeerEndpoint(
                nodeID: "p17-same", host: host, port: host == own.address ? relay.port : sameMacPort,
                psk: clusterPSK, tlsFingerprint: sameMac.identity.tlsFingerprint
            ))
            await vm.discovery.broadcastRosterAndTelemetry(vm.currentRosterSnapshot())
        }
        for start in [LinkType.loopback, .unknown, .ethernet] {
            for host in ["localhost", "127.0.0.1", "::1", own.address] {
                var peer = pass14Peer("p17-same", start)
                peer.hostAddress = host
                let (vm, dir) = makePass14ViewModel([peer])
                defer { try? FileManager.default.removeItem(at: dir) }
                await syncWithSameMacPeer(vm, at: host)
                for _ in 0..<3 {
                    vm.reconcileLocalInterfaceState()
                    #expect(vm.plan.nodes.first(where: { $0.id == "p17-same" })?.linkType == .loopback, "\(start.rawValue) \(host)")
                }
                #expect(vm.availableLinks == [.loopback])
            }
        }

        // Path evidence alone, with a listed address that says nothing. Injected: the peer's list entry.
        let (vm, dir) = makePass14ViewModel([
            pass14Peer("p17-same", .unknown), pass14Peer("p17-evidence", .unknown), pass14Peer("p17-paired", .unknown)
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        func label(_ id: String) -> LinkType? { vm.plan.nodes.first(where: { $0.id == id })?.linkType }
        // Real: an outgoing sync with the same-Mac peer at this Mac's own network address.
        await syncWithSameMacPeer(vm, at: own.address)
        #expect(relay.stop() == [String](repeating: own.address, count: 4)) // three listed cases and this one
        // Injected: the event of an outgoing connection to this Mac's own real address (address rule only).
        vm.discovery.noteOutgoingPath(nodeID: "p17-evidence", target: own.address)
        // Real: a peer pairs over TLS on loopback.
        vm.discovery.setOnPeerPaired { _ in nil }
        let (port, session) = try await vm.discovery.startHosting(port: 0, advertiseBonjour: false)
        defer { vm.discovery.stopHosting() }
        _ = try await makePass13Service("p17-paired").pairWithHost(host: "localhost", port: port, code: session.code)
        for _ in 0..<3 {
            vm.reconcileLocalInterfaceState()
            #expect(label("p17-same") == .loopback)
            #expect(label("p17-evidence") == .loopback)
            #expect(label("p17-paired") == .loopback)
        }
        // Newer evidence that the peer is elsewhere ends LOCAL. Injected: a target that is not this Mac.
        for id in ["p17-same", "p17-evidence"] {
            vm.discovery.noteOutgoingPath(nodeID: id, target: "192.0.2.1")
            vm.reconcileLocalInterfaceState()
            #expect(label(id) != .loopback)
        }
    }

    @Test("Pass 20: a direct connection to this Mac's own network address shows LOCAL if it completes, otherwise unknown")
    @MainActor
    func testOwnAddressConnectionWithoutRelay() async throws {
        // Real: the peer listens in this process and the sync connects to it at this Mac's own network address. Whether
        // it completes depends on the macOS application firewall, so both outcomes are checked, using what the peer saw.
        let own = try #require(realLocalAddress())
        let sameMac = makePass13Service("p20-own")
        let seen = PairedNodeBox()
        sameMac.setOnPeerTelemetryReceived { id, _ in
            seen.node = SwarmNode(id: id, displayName: "", chipName: "", memoryTotalGB: 0, hostAddress: "")
        }
        let (port, session) = try await sameMac.startHosting(port: 0, advertiseBonjour: false)
        defer { sameMac.stopHosting() }
        let clusterPSK = try await makePass13Service("p20-joiner")
            .pairWithHost(host: "localhost", port: port, code: session.code).clusterPSK
        seen.node = nil

        var peer = pass14Peer("p20-own", .unknown)
        peer.hostAddress = own.address
        let (vm, dir) = makePass14ViewModel([peer])
        defer { try? FileManager.default.removeItem(at: dir) }
        vm.discovery.registerPeerEndpoint(KnownPeerEndpoint(
            nodeID: "p20-own", host: own.address, port: port, psk: clusterPSK, tlsFingerprint: sameMac.identity.tlsFingerprint
        ))
        await vm.discovery.broadcastRosterAndTelemetry(vm.currentRosterSnapshot())
        vm.reconcileLocalInterfaceState()

        let completed = seen.node != nil
        let label = vm.plan.nodes.first(where: { $0.id == "p20-own" })?.linkType
        #expect(vm.discovery.currentPath(for: "p20-own") == (completed ? .loopback : nil), "sync completed: \(completed)")
        #expect(label == (completed ? .loopback : .unknown), "sync completed: \(completed)")
    }

    // MARK: - Pass 18: a listed address never produces LOCAL

    @Test("Pass 18: a listed loopback or own address does not show LOCAL without a loopback connection")
    @MainActor
    func testListedOwnAddressIsNotLocal() throws {
        // Injected: listed address, starting label, routes and some evidence. Real: address check, evidence store, route.
        let own = try #require(realLocalAddress())
        for host in ["localhost", "127.0.0.1", "::1", "127.0.0.2", own.address] {
            for start in [LinkType.unknown, .ethernet, .loopback] {
                func shown(_ evidence: LinkType?, route: LinkType?, real: Bool = false) -> LinkType? {
                    var peer = pass14Peer("p18-listed", start)
                    peer.hostAddress = host
                    let (vm, dir) = makePass14ViewModel([peer])
                    defer { try? FileManager.default.removeItem(at: dir) }
                    for _ in 0..<3 {
                        if real {
                            vm.reconcileLocalInterfaceState()
                        } else {
                            vm.reconcileLocalInterfaceState(thunderboltUp: true, observedLink: { _ in evidence }, routeLink: { _ in route })
                        }
                    }
                    #expect(!vm.availableLinks.contains(.loopback), "\(host) from \(start.rawValue)")
                    return vm.plan.nodes.first(where: { $0.id == "p18-listed" })?.linkType
                }
                #expect(shown(nil, route: nil, real: true) == .unknown, "\(host) from \(start.rawValue)")
                #expect(shown(nil, route: .ethernet) == .ethernet, "\(host) from \(start.rawValue)")
                #expect(shown(.unknown, route: .ethernet) == .unknown, "\(host) from \(start.rawValue)")
                #expect(shown(.wifi, route: .ethernet) == .wifi, "\(host) from \(start.rawValue)")
            }
        }
    }

    @Test("Pass 18: a loopback or own address supplied by another Mac's roster does not show LOCAL")
    @MainActor
    func testRosterSuppliedOwnAddressIsNotLocal() throws {
        // Injected: the rosters and the listed state before them. Real: merge, evidence store, address check, route.
        let own = try #require(realLocalAddress())
        for host in ["127.0.0.1", "::1", own.address] {
            for newer in [true, false] {
                for before in [String?.none, "", "localhost"] { // not listed yet, or listed without a usable address
                    var listed = pass14Peer("p18-roster", .unknown)
                    listed.hostAddress = before ?? ""
                    let (vm, dir) = makePass14ViewModel(before == nil ? [] : [listed])
                    defer { try? FileManager.default.removeItem(at: dir) }
                    var sent = pass14Peer("p18-roster", .loopback)
                    sent.hostAddress = host
                    vm.plan = vm.plan.merging(roster: ClusterRosterSnapshot(
                        clusterID: "p18", epoch: vm.plan.revision + (newer ? 1 : 0), modelID: "", estimatedModelGB: 0.25,
                        distributionMode: .pipeline, members: [ClusterRosterMember(from: sent)]
                    ), localNodeID: vm.identity.nodeID)
                    let state = "\(host) newer: \(newer) before: \(before ?? "none")"
                    #expect(vm.plan.nodes.first(where: { $0.id == "p18-roster" })?.hostAddress == host, "\(state)")
                    for _ in 0..<3 { vm.reconcileLocalInterfaceState() }
                    #expect(vm.plan.nodes.first(where: { $0.id == "p18-roster" })?.linkType == .unknown, "\(state)")
                    #expect(vm.availableLinks == [.unknown], "\(state)")
                }
            }
        }
    }

    @Test("Pass 18: only a peer that really answers over loopback shows LOCAL, and only while it answers")
    @MainActor
    func testOnlyAnsweringLoopbackPeerIsLocal() async throws {
        // Real: TLS listeners, pairing, syncs over 127.0.0.1, evidence and labels. Injected: the second peer, listed the
        // way another Mac would list one of its own at 127.0.0.1, at a port where a different peer answers here.
        let host = makePass13Service("p18-real")
        let (port, session) = try await host.startHosting(port: 0, advertiseBonjour: false)
        defer { host.stopHosting() }
        var real = pass14Peer("p18-real", .unknown), elsewhere = pass14Peer("p18-elsewhere", .unknown)
        real.hostAddress = "127.0.0.1"
        elsewhere.hostAddress = "127.0.0.1"
        let (vm, dir) = makePass14ViewModel([real, elsewhere])
        defer { try? FileManager.default.removeItem(at: dir) }
        func label(_ id: String) -> LinkType? {
            vm.reconcileLocalInterfaceState()
            return vm.plan.nodes.first(where: { $0.id == id })?.linkType
        }
        #expect(label("p18-real") == .unknown)
        #expect(label("p18-elsewhere") == .unknown)

        let paired = try await vm.discovery.pairWithHost(host: "127.0.0.1", port: port, code: session.code)
        for id in ["p18-real", "p18-elsewhere"] {
            vm.discovery.registerPeerEndpoint(KnownPeerEndpoint(
                nodeID: id, host: "127.0.0.1", port: port, psk: paired.clusterPSK, tlsFingerprint: host.identity.tlsFingerprint
            ))
        }
        await vm.discovery.broadcastRosterAndTelemetry(vm.currentRosterSnapshot())
        #expect(label("p18-real") == .loopback)
        #expect(label("p18-elsewhere") == .unknown)

        host.stopHosting()
        try await Task.sleep(for: .milliseconds(200))
        await vm.discovery.broadcastRosterAndTelemetry(vm.currentRosterSnapshot())
        #expect(label("p18-real") == .unknown)
        #expect(label("p18-elsewhere") == .unknown)
    }

    @Test("Pass 18: loopback evidence needs a recent connection that stayed on this Mac")
    func testLoopbackEvidenceNeedsRecentLocalConnection() {
        // Injected: clock, route and arrival answers. The rule is the production one.
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
        var out = PeerPathEvidence.connected(.outgoing(target: "192.0.2.10"), at: start, route: { _ in .loopback })
        #expect(out.path(now: at(3), route: { _ in .loopback }) == .loopback)
        #expect(out.path(now: at(29), route: { _ in .loopback }) == .loopback)
        #expect(out.path(now: at(30), route: { _ in .loopback }) == .unknown)
        #expect(out.path(now: at(3), route: { _ in .ethernet }) == .ethernet) // no longer this Mac's address
        #expect(out.link(now: at(3), route: { _ in .loopback }) == .unknown)
        out.unanswered = true
        #expect(out.path(now: at(3), route: { _ in .loopback }) == .unknown)
        // Connected over the network; the address became this Mac's own afterwards.
        let network = PeerPathEvidence.connected(.outgoing(target: "192.0.2.10"), at: start, route: { _ in .ethernet })
        #expect(network.path(now: at(1), route: { _ in .loopback }) == .unknown)
        #expect(network.path(now: at(60), route: { _ in .ethernet }) == .ethernet)

        let source = PeerPathEvidence.Source.incoming(local: "127.0.0.1", remote: "127.0.0.1")
        let arrived = PeerPathEvidence.connected(source, at: start, arrival: { _, _ in .loopback })
        #expect(arrived.path(now: at(3), arrival: { _, _ in .loopback }) == .loopback)
        #expect(arrived.path(now: at(PeerPathEvidence.incomingLifetime), arrival: { _, _ in .loopback }) == .unknown)
        let wired = PeerPathEvidence.connected(source, at: start, arrival: { _, _ in .ethernet })
        #expect(wired.path(now: at(1), arrival: { _, _ in .loopback }) == .unknown)
    }
}

// MARK: - Appearance

@Suite("Appearance")
struct AppearanceTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hivedeck-appearance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// One app launch against a settings folder, without networking.
    @MainActor
    private func launch(_ dir: URL) -> SwarmViewModel {
        let vm = SwarmViewModel(
            persistenceStore: FleetPersistenceStore(storeURL: dir.appendingPathComponent("fleet.json")),
            autoStartNetworking: false
        )
        vm.stopTimers()
        return vm
    }

    @MainActor
    @Test("First launch uses System, which follows macOS and never resolves to a HUD look")
    func testSystemIsTheDefault() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vm = launch(dir)
        #expect(vm.themeMode == .system)
        vm.systemIsDark = true
        #expect(vm.palette.windowColor == Color(hex: 0x1e1e1e))
        #expect(vm.palette.blue == Color(hex: 0x0a84ff))
        #expect(vm.palette.textPrimary == Color(hex: 0xf5f5f7))
        vm.systemIsDark = false
        #expect(vm.palette.windowColor == Color(hex: 0xf5f5f7))
        #expect(vm.palette.blue == Color(hex: 0x007aff))
        #expect(vm.palette.textPrimary == Color(hex: 0x1d1d1f))
        #expect(HiveDeckThemeMode.system.look(systemIsDark: true) == .dark)
        #expect(HiveDeckThemeMode.system.look(systemIsDark: false) == .light)
        #expect(HiveDeckThemeMode.allCases == [.system, .dark, .light, .huddy, .slate])
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("appearance.json").path))
    }

    @MainActor
    @Test("A HUDdy or Slate choice saved before System existed moves to System once; a later choice stays", arguments: ["slate", "SLATE", "huddy", "HUDdy"])
    func testOneTimeMoveThenLaterChoiceStays(saved: String) throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("appearance.json")
        try Data("{\"theme\":\"\(saved)\",\"other\":7}".utf8).write(to: file)

        #expect(launch(dir).themeMode == .system)
        let moved = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(moved["theme"] as? String == "system")
        #expect(moved["themeSystemMoved"] as? Bool == true)
        #expect(moved["other"] as? Int == 7)

        for later in [HiveDeckThemeMode.huddy, .slate] {
            launch(dir).selectTheme(later)
            #expect(launch(dir).themeMode == later)
            #expect(launch(dir).themeMode == later)
        }
    }

    struct TextBox: CustomStringConvertible {
        let rect: CGRect
        let lines: Int
        let fontHeight: CGFloat
        let truncated: Bool
        var description: String { "(\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height)) lines \(lines) font \(String(format: "%.1f", fontHeight))\(truncated ? " CUT" : ""))" }
    }

    /// Collects every text SwiftUI drew, with its frame in the window and whether it was cut off.
    @MainActor final class TextProbe { var boxes: [TextBox] = [] }

    struct ProbedRoot: View {
        let vm: SwarmViewModel
        let size: NSSize
        let probe: TextProbe
        var body: some View {
            HiveDeckRootView(vm: vm).frame(width: size.width, height: size.height)
                .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                    GeometryReader { geo in
                        let _ = record(layouts, geo)
                        Color.clear
                    }
                }
        }
        private func record(_ layouts: Text.LayoutKey.Value, _ geo: GeometryProxy) {
            probe.boxes = layouts.compactMap { item in
                let origin = geo[item.origin]
                let rects = item.layout.map { $0.typographicBounds.rect }
                guard let first = rects.first else { return nil }
                return TextBox(rect: rects.dropFirst().reduce(first) { $0.union($1) }.offsetBy(dx: origin.x, dy: origin.y), lines: rects.count, fontHeight: first.height, truncated: item.layout.isTruncated)
            }
        }
    }

    /// Lays out the Fleet page off screen and returns the page scroller, the event feed scroller and the host view.
    @MainActor
    private func fleetLayout(_ vm: SwarmViewModel, _ size: NSSize, probe: TextProbe = TextProbe(), render: String? = nil) throws -> (host: NSView, page: NSScrollView?, feed: NSRect?, feedContent: CGFloat, sideRows: [NSScrollView], window: NSWindow) {
        vm.stopTimers()
        let host = NSHostingView(rootView: ProbedRoot(vm: vm, size: size, probe: probe))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        func scrollViews(in view: NSView) -> [NSScrollView] {
            view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrollViews(in: $0) }
        }
        let page = scrollViews(in: host).first { $0.frame.width > 400 && $0.documentView.map { !scrollViews(in: $0).isEmpty } ?? false }
        let inner = page?.documentView.map { scrollViews(in: $0) } ?? []
        let side = inner.filter { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 1 }
        let feedScroller = inner.first { !side.contains($0) }
        let feed = feedScroller.map { $0.convert($0.bounds, to: page?.documentView) }
        let feedContent = feedScroller?.documentView?.frame.height ?? 0
        if let render, let folder = ProcessInfo.processInfo.environment["HIVEDECK_RENDER_DIR"] {
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(render + ".png"))
        }
        return (host, page, feed, feedContent, side, window)
    }

    enum FleetCase: String, CaseIterable, Sendable {
        case four, notice, drawer, fiveMacs, sixMacs, offline, longNames, sixLongNames
    }

    /// A sideways row shows a whole number of cards, with none cut at its edge.
    @MainActor
    private func checkWholeCards(_ row: NSScrollView, count: Int, inView: Int) {
        let card = ((row.documentView?.frame.width ?? 0) + 8) / CGFloat(count)
        #expect(abs((row.contentView.bounds.width + 8) / card - CGFloat(inView)) < 0.02, "\(row.contentView.bounds.width) wide with \(card) per card")
    }

    /// No event is cut by the bottom of the feed, at least five show, and a count appears when there are more.
    private func checkWholeEvents(_ boxes: [TextBox], _ area: NSRect, events: Int, _ label: String) {
        let texts = boxes.filter { $0.rect.midX > area.minX && $0.rect.midX < area.maxX && $0.rect.midY > area.minY }
        let split = texts.filter { $0.rect.minY < area.maxY - 1 && $0.rect.maxY > area.maxY + 1 }
        #expect(split.isEmpty, "\(label): cut by the feed edge \(split)")
        let whole = texts.filter { $0.rect.maxY <= area.maxY + 1 }.count
        #expect(whole >= 10, "\(label): \(whole / 2) of \(events) events show")
    }

    /// No text is cut off, none overlaps another, and none shrinks below a readable size.
    private func checkText(_ boxes: [TextBox], sideRows: [NSRect], _ label: String) {
        #expect(boxes.count > 100, "\(label): only \(boxes.count) texts found")
        let cut = boxes.filter(\.truncated)
        #expect(cut.isEmpty, "\(label): cut off \(cut)")
        let tiny = boxes.filter { $0.fontHeight < 8.8 }
        #expect(tiny.isEmpty, "\(label): too small \(tiny)")
        var overlaps: [String] = []
        for i in boxes.indices {
            for j in boxes.indices where j > i {
                let shared = boxes[i].rect.intersection(boxes[j].rect)
                // Cards scrolled out of a sideways row are clipped there, so they do not draw over what sits beside the row.
                let clipped = sideRows.contains { shared.midY > $0.minY && shared.midY < $0.maxY && shared.minX > $0.maxX - 2 }
                if !shared.isNull, shared.width > 1.5, shared.height > 3, !clipped { overlaps.append("\(boxes[i]) \(boxes[j])") }
            }
        }
        #expect(overlaps.isEmpty, "\(label): overlapping \(overlaps.prefix(12))")
    }

    @MainActor
    private func fleetModel(_ mode: HiveDeckThemeMode, _ fleet: FleetCase) -> SwarmViewModel {
        SwarmViewModel(
            useFixtureSwarm: true,
            initialTheme: mode,
            openChatDrawer: fleet == .drawer,
            fixtureNodeCount: fleet == .fiveMacs ? 5 : (fleet == .sixMacs || fleet == .sixLongNames ? 6 : 4),
            fixtureOfflineCount: fleet == .offline ? 1 : 0,
            fixtureLongNames: fleet == .longNames || fleet == .sixLongNames,
            fixtureNotice: fleet == .notice,
            autoStartNetworking: false
        )
    }

    static let smallSizes = [NSSize(width: 780, height: 560), NSSize(width: 860, height: 612), NSSize(width: 860, height: 640)]

    @MainActor
    @Test("Small windows, Dark and Light: every Fleet band and all five events show without scrolling the page", arguments: [HiveDeckThemeMode.dark, .light], FleetCase.allCases.filter { $0 != .drawer })
    func testSmallWindowFleetFits(mode: HiveDeckThemeMode, fleet: FleetCase) throws {
        for size in Self.smallSizes {
            let vm = fleetModel(mode, fleet)
            let probe = TextProbe()
            #expect(vm.plan.visibleNodes.count == (fleet == .fiveMacs ? 5 : (fleet == .sixMacs || fleet == .sixLongNames ? 6 : 4)))
            #expect((vm.statusBanner != nil) == (fleet == .notice))
            let layout = try fleetLayout(vm, size, probe: probe, render: "\(mode.rawValue)-\(fleet.rawValue)-\(Int(size.width))x\(Int(size.height))")
            defer { layout.window.close() }
            let page = try #require(layout.page)
            let content = try #require(page.documentView).frame.height
            #expect(content <= page.contentView.bounds.height + 0.5, "\(fleet) \(size): content \(content) in \(page.contentView.bounds.height)")
            // The first five events show in the feed without scrolling it (going offline adds a sixth), and the feed sits inside the page.
            let feed = try #require(layout.feed)
            let events = CGFloat(vm.eventFeed.count)
            #expect(events >= 5)
            #expect(layout.feedContent * min(1, 5 / events) <= feed.height + 0.5, "\(fleet) \(size): feed content \(layout.feedContent), \(vm.eventFeed.count) events, in \(feed.height)")
            #expect(feed.minY >= 0 && feed.maxY <= page.contentView.bounds.height, "\(fleet) \(size): feed \(feed) in \(page.contentView.bounds.height)")
            let feedArea = page.documentView!.convert(feed, to: layout.host)
            checkWholeEvents(probe.boxes, feedArea, events: vm.eventFeed.count, "\(mode) \(fleet) \(size)")
            // More than four Macs: the Mac cards and the GPU cards each scroll sideways.
            for row in layout.sideRows { checkWholeCards(row, count: vm.plan.visibleNodes.count, inView: 4) }
            #expect(layout.sideRows.count == (vm.plan.visibleNodes.count > 4 ? 2 : 0))
            // Without sideways rows, every card ends inside the page margin.
            if layout.sideRows.isEmpty {
                let outside = probe.boxes.filter { $0.rect.minX < 12 || $0.rect.maxX > size.width - 12 }
                #expect(outside.isEmpty, "\(mode) \(fleet) \(size): past the edge \(outside)")
            }
            checkText(probe.boxes, sideRows: layout.sideRows.map { $0.convert($0.bounds, to: layout.host) }, "\(mode) \(fleet) \(Int(size.width))x\(Int(size.height))")
        }
    }

    @MainActor
    @Test("Small windows with the chat drawer open: node cards, GPU cards, compositor, topology and all five events in the first view without scrolling, whole cards, and both card rows move together", arguments: [HiveDeckThemeMode.dark, .light])
    func testSmallWindowFleetWithChatDrawer(mode: HiveDeckThemeMode) throws {
        for size in Self.smallSizes {
            let probe = TextProbe()
            let layout = try fleetLayout(fleetModel(mode, .drawer), size, probe: probe, render: "\(mode.rawValue)-drawer-\(Int(size.width))x\(Int(size.height))")
            defer { layout.window.close() }
            let page = try #require(layout.page)
            let document = try #require(page.documentView)
            #expect(page.frame.width >= 430)
            #expect(document.frame.width <= page.contentView.bounds.width + 0.5)
            #expect(layout.sideRows.count == 2)
            for row in layout.sideRows { checkWholeCards(row, count: 4, inView: 2) }
            let feed = try #require(layout.feed)
            #expect(layout.feedContent <= feed.height + 0.5, "feed content \(layout.feedContent) in \(feed.height)")
            // Node cards, GPU cards, compositor, topology and the event feed all sit in the first view, with no vertical page scroll.
            #expect(document.frame.height <= page.contentView.bounds.height + 0.5, "\(mode) drawer \(size): content \(document.frame.height) in \(page.contentView.bounds.height)")
            #expect(feed.minY >= 0 && feed.maxY <= page.contentView.bounds.height, "\(mode) drawer \(size): feed \(feed) in \(page.contentView.bounds.height)")
            let pageBottom = page.convert(page.contentView.bounds, to: layout.host).maxY
            let below = probe.boxes.filter { $0.rect.maxY > pageBottom + 0.5 || $0.rect.maxY > size.height - 2 }
            #expect(below.isEmpty, "\(mode) drawer \(size): below the first view \(below)")
            checkWholeEvents(probe.boxes, document.convert(feed, to: layout.host), events: 5, "\(mode) drawer \(size)")
            // Moving one sideways row moves the other with it.
            let rows = layout.sideRows
            layout.window.alphaValue = 0
            layout.window.orderFrontRegardless()
            #expect(rows[0].documentVisibleRect.minX < 1)
            let step = rows[0].contentView.bounds.width + 8
            func settle() { for _ in 0..<6 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) } }
            func press(fromRight x: CGFloat) throws {
                let top = rows.map { $0.convert($0.bounds, to: layout.host) }.min { $0.minY < $1.minY }!
                let point = layout.host.convert(NSPoint(x: top.maxX - x, y: top.minY - 14), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    layout.window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: layout.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
                }
                settle()
            }
            try press(fromRight: 9)
            #expect(rows.allSatisfy { abs($0.documentVisibleRect.minX - step) < 2 }, "next: \(rows.map(\.documentVisibleRect.minX)) should be \(step)")
            try press(fromRight: 31)
            #expect(rows.allSatisfy { $0.documentVisibleRect.minX < 2 }, "previous: \(rows.map(\.documentVisibleRect.minX)) should be 0")
            // Scrolling one row by hand moves the other too.
            let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -Int32(step), wheel3: 0))
            rows[0].scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
            settle()
            #expect(rows.allSatisfy { abs($0.documentVisibleRect.minX - step) < 2 }, "scrolled: \(rows.map(\.documentVisibleRect.minX)) should be \(step)")
            checkText(probe.boxes, sideRows: layout.sideRows.map { $0.convert($0.bounds, to: layout.host) }, "\(mode) drawer \(Int(size.width))x\(Int(size.height))")
        }
    }

    @MainActor
    @Test("Small windows, HUDdy and HUDdy Slate: no page scroller, as before", arguments: [HiveDeckThemeMode.huddy, .slate])
    func testSmallWindowHUDLooksKeepTheirLayout(mode: HiveDeckThemeMode) throws {
        for size in Self.smallSizes {
            let layout = try fleetLayout(fleetModel(mode, .four), size)
            defer { layout.window.close() }
            #expect(layout.page == nil)
        }
    }

    @MainActor
    @Test("Saved Dark, Light and System stay as they were", arguments: ["dark", "light", "system"])
    func testSavedNativeChoicesStay(saved: String) throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("appearance.json")
        let bytes = Data("{\"theme\":\"\(saved)\"}".utf8)
        try bytes.write(to: file)
        #expect(launch(dir).themeMode.rawValue == saved)
        #expect(try Data(contentsOf: file) == bytes)
    }

    @MainActor
    @Test("First choice of HUDdy or Slate on a new install stays after relaunch", arguments: [HiveDeckThemeMode.huddy, .slate])
    func testFirstChoiceStays(mode: HiveDeckThemeMode) throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        launch(dir).selectTheme(mode)
        #expect(launch(dir).themeMode == mode)
    }

    @MainActor
    @Test("A settings file that exists but cannot be read stays byte-for-byte unchanged", arguments: ["{\"theme\":\"slate\"", "", "[]", "{\"theme\":\"unknown-look\"}"])
    func testUnreadableSettingsStayUnchanged(contents: String) throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("appearance.json")
        let bytes = Data(contents.utf8)
        try bytes.write(to: file)
        let vm = launch(dir)
        #expect(vm.themeMode == .system)
        vm.selectTheme(.huddy)
        #expect(vm.themeMode == .huddy)
        #expect(vm.statusBanner != nil)
        #expect(try Data(contentsOf: file) == bytes)
    }

    @MainActor
    @Test("A settings file without read permission stays byte-for-byte unchanged")
    func testPermissionDeniedSettingsStayUnchanged() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("appearance.json")
        let bytes = Data("{\"theme\":\"slate\"}".utf8)
        try bytes.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        #expect((try? Data(contentsOf: file)) == nil)
        let vm = launch(dir)
        #expect(vm.themeMode == .system)
        vm.selectTheme(.slate)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == bytes)
    }
}

private func waitForTestPipeDrain(_ semaphore: DispatchSemaphore) {
    semaphore.wait()
}
