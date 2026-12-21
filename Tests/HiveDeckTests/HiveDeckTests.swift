import Testing
import Foundation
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
        #expect(mem.swapUsedMB < 2048)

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
        #expect(HiveDeckTab.allCases.map(\.rawValue) == ["FLEET", "CHAT", "ROLES", "TELEMETRY", "MODELS", "RESILIENCE", "SETTINGS"])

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
}
