import Testing
import Foundation
@testable import HiveDeckCore
@testable import HiveDeckDiscovery
@testable import HiveDeckMLX
@testable import HiveDeckUI

@Suite("HiveDeck Fleet Addressing & Tailscale Fallback Tests")
struct HiveDeckFleetAddressingTests {

    private final class RecordedOrder: @unchecked Sendable {
        private let lock = NSLock()
        private var hosts: [String] = []
        func append(_ host: String) {
            lock.lock(); defer { lock.unlock() }
            hosts.append(host)
        }
        var snapshot: [String] {
            lock.lock(); defer { lock.unlock() }
            return hosts
        }
    }

    private enum MockAttemptError: Error, LocalizedError {
        case unreachable(String)
        var errorDescription: String? {
            switch self {
            case .unreachable(let msg): return msg
            }
        }
    }

    @Test("Ordered fallback tries addresses in exact user order and first success wins")
    func testOrderedAttemptsAndFirstSuccessWins() async throws {
        let recorded = RecordedOrder()
        let addresses = [
            "192.0.2.10",             // Thunderbolt bridge (unreachable)
            "198.51.100.20",          // LAN (succeeds)
            "peer-node.local",        // .local (must NOT be called)
            "peer-node.example.ts.net"// Tailscale (must NOT be called)
        ]

        let result = try await AddressFallbackRunner.run(
            addresses: addresses,
            port: 47821,
            perAttemptTimeout: 1.0
        ) { host, _, _ in
            recorded.append(host)
            if host == "198.51.100.20" {
                return "connected:\(host)"
            }
            throw MockAttemptError.unreachable("no route to \(host)")
        }

        #expect(result.host == "198.51.100.20")
        #expect(result.value == "connected:198.51.100.20")
        #expect(recorded.snapshot == ["192.0.2.10", "198.51.100.20"])
        #expect(result.attempts.count == 2)
        #expect(result.attempts[0].succeeded == false)
        #expect(result.attempts[1].succeeded == true)
    }

    @Test("Skip on timeout and failure moves cleanly to the Tailscale fallback")
    func testSkipOnTimeoutAndFailureMovesToTailscale() async throws {
        let recorded = RecordedOrder()
        let addresses = [
            "192.0.2.11",              // hangs -> times out
            "peer-isolated.local",     // fails immediately (VLAN isolated)
            "peer-isolated.example.ts.net" // Tailscale succeeds
        ]

        let result = try await AddressFallbackRunner.run(
            addresses: addresses,
            port: 47821,
            perAttemptTimeout: 0.12
        ) { host, _, _ in
            recorded.append(host)
            if host == "192.0.2.11" {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return "too-late"
            }
            if host == "peer-isolated.local" {
                throw MockAttemptError.unreachable("NXDOMAIN")
            }
            return "ok:\(host)"
        }

        #expect(result.host == "peer-isolated.example.ts.net")
        #expect(result.value == "ok:peer-isolated.example.ts.net")
        #expect(recorded.snapshot == addresses)
        #expect(result.attempts.count == 3)
        #expect(result.attempts[0].succeeded == false)
        #expect(result.attempts[0].errorDescription?.contains("timed out") == true)
        #expect(result.attempts[1].succeeded == false)
        #expect(result.attempts[2].succeeded == true)
    }

    @Test("All-fail reports a clear error listing every attempted address")
    func testAllFailReportsClearError() async {
        let addresses = ["192.0.2.31", "198.51.100.32", "node.example.ts.net"]
        do {
            _ = try await AddressFallbackRunner.run(
                addresses: addresses,
                port: 47821,
                perAttemptTimeout: 0.5
            ) { host, _, _ -> String in
                throw MockAttemptError.unreachable("refused")
            }
            Issue.record("Expected AddressFallbackError.allFailed")
        } catch let err as AddressFallbackError {
            guard case .allFailed(let attempts) = err else {
                Issue.record("Unexpected error case: \(err)")
                return
            }
            #expect(attempts.count == 3)
            let desc = err.localizedDescription
            #expect(desc.contains("All 3 peer addresses failed"))
            #expect(desc.contains("192.0.2.31:47821"))
            #expect(desc.contains("198.51.100.32:47821"))
            #expect(desc.contains("node.example.ts.net:47821"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("Duplicate and empty entries are stripped while preserving exact order")
    func testDuplicateAndEmptyEntriesHandled() {
        let parsed = PeerAddressConfig.parseAddressList(
            "  192.0.2.10 , , PEER.LOCAL; 192.0.2.10\npeer.local\n\n100.64.0.20, 100.64.0.20  "
        )
        #expect(parsed == ["192.0.2.10", "PEER.LOCAL", "100.64.0.20"])

        let normalized = PeerAddressConfig.normalizedAddresses(["", "  ", "192.0.2.5", "192.0.2.5", "node.example.ts.net"])
        #expect(normalized == ["192.0.2.5", "node.example.ts.net"])
    }

    @Test("Private peer-addresses.json persists and reloads ordered lists with 0600 permissions")
    func testPrivateConfigPersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hivedeck-addr-cfg-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("peer-addresses.json")
        let store = PeerAddressConfigStore(configURL: configURL)
        #expect(store.load() == .empty)

        var cfg = PeerAddressConfig(localTailscaleEndpoint: "local-node.example.ts.net")
        cfg.upsertProfile(
            id: "peer-1",
            displayName: "Isolated Mac",
            addresses: ["192.0.2.40", "198.51.100.40", "isolated.example.ts.net", "100.64.0.40"],
            defaultPort: 47821
        )
        try store.save(cfg)

        let attrs = try FileManager.default.attributesOfItem(atPath: configURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let reloaded = store.load()
        #expect(reloaded.localTailscaleEndpoint == "local-node.example.ts.net")
        #expect(reloaded.addresses(for: "peer-1") == ["192.0.2.40", "198.51.100.40", "isolated.example.ts.net", "100.64.0.40"])
    }

    @Test("Tailscale classification distinguishes Tailscale from other VPNs and prioritizes after desk links")
    func testTailscaleClassificationAndPriority() {
        // Tailscale MagicDNS, CGNAT 100.64.0.0/10, and ULA fd7a:115c:a1e0::/48
        #expect(InterfaceClassifier.isTailscaleHost("node.example.ts.net") == true)
        #expect(InterfaceClassifier.isTailscaleHost("100.64.0.20") == true)
        #expect(InterfaceClassifier.isTailscaleHost("100.127.255.254") == true)
        #expect(InterfaceClassifier.isTailscaleHost("fd7a:115c:a1e0::1") == true)

        // Non-Tailscale hosts/VPNs must NOT classify as Tailscale
        #expect(InterfaceClassifier.isTailscaleHost("100.63.255.255") == false)
        #expect(InterfaceClassifier.isTailscaleHost("100.128.0.1") == false)
        #expect(InterfaceClassifier.isTailscaleHost("192.0.2.10") == false)
        #expect(InterfaceClassifier.isTailscaleHost("peer.local") == false)

        // utun with Tailscale CGNAT -> .tailscale; utun with generic/other VPN address -> .unknown
        #expect(InterfaceClassifier.classify(interfaceName: "utun8", addresses: ["100.64.0.10"]) == .tailscale)
        #expect(InterfaceClassifier.classify(interfaceName: "utun9", addresses: ["fd7a:115c:a1e0::42"]) == .tailscale)
        #expect(InterfaceClassifier.classify(interfaceName: "utun12", addresses: ["192.0.2.20"]) == .unknown)
        #expect(InterfaceClassifier.classify(interfaceName: "utun12", addresses: []) == .unknown)

        // Priority: Thunderbolt < Ethernet < Wi-Fi < Tailscale < Loopback < Unknown
        #expect(LinkFallbackPolicy.priority(.thunderbolt) < LinkFallbackPolicy.priority(.ethernet))
        #expect(LinkFallbackPolicy.priority(.ethernet) < LinkFallbackPolicy.priority(.wifi))
        #expect(LinkFallbackPolicy.priority(.wifi) < LinkFallbackPolicy.priority(.tailscale))
        #expect(LinkFallbackPolicy.priority(.tailscale) < LinkFallbackPolicy.priority(.loopback))
        #expect(LinkFallbackPolicy.priority(.loopback) < LinkFallbackPolicy.priority(.unknown))

        // Fallback order: Ethernet -> Wi-Fi -> Tailscale -> Unknown
        let candidates = [
            PeerPathCandidate(host: "peer-unk", port: 47821, linkType: .unknown),
            PeerPathCandidate(host: "peer.example.ts.net", port: 47821, linkType: .tailscale),
            PeerPathCandidate(host: "peer-wifi", port: 47821, linkType: .wifi),
            PeerPathCandidate(host: "peer-eth", port: 47821, linkType: .ethernet),
            PeerPathCandidate(host: "peer-tb", port: 47821, linkType: .thunderbolt),
        ]
        let ordered = LinkFallbackPolicy.orderedFallbackCandidates(candidates, excludingHost: "peer-tb")
        #expect(ordered.map(\.host) == ["peer-eth", "peer-wifi", "peer.example.ts.net", "peer-unk"])

        // Explicit user-ordered list takes precedence over discovered alternates
        let combined = LinkFallbackPolicy.orderedCandidatesWithExplicitList(
            explicitHosts: ["192.0.2.10", "peer.example.ts.net"],
            port: 47821,
            discoveredCandidates: candidates,
            excludingHost: "peer-tb"
        )
        #expect(combined.prefix(2).map(\.host) == ["192.0.2.10", "peer.example.ts.net"])
        #expect(combined.map(\.host).contains("peer-eth"))
        #expect(combined.filter { $0.host == "peer.example.ts.net" }.count == 1)
    }

    @Test("Cross-subnet Tailscale fixture integrates with SwarmNode, TransportParallelismSelector, and defaults contain no fleet names")
    @MainActor
    func testCrossSubnetTailscaleFixtureAndNoFleetNamesInDefaults() {
        let nodes = [
            SwarmNode(displayName: "Node-A", chipName: "Apple Silicon", memoryTotalGB: 24, hostAddress: "192.0.2.1", linkType: .thunderbolt, linkRTTMs: 0.2, linkGoodputGbps: 20.0, computeRole: .coordinator, lifecycleState: .active, isLocal: true),
            SwarmNode(displayName: "Node-B", chipName: "Apple Silicon", memoryTotalGB: 24, hostAddress: "192.0.2.2", linkType: .ethernet, linkRTTMs: 0.8, linkGoodputGbps: 1.0, computeRole: .shardedWorker, lifecycleState: .active),
            SwarmNode(displayName: "Node-C", chipName: "Apple Silicon", memoryTotalGB: 16, hostAddress: "node-c.example.ts.net", linkType: .tailscale, linkRTTMs: 12.0, linkGoodputGbps: 0.5, computeRole: .draftSpeculator, lifecycleState: .active),
        ]
        #expect(LinkType.tailscale.shortBadge == "TS")
        let selection = TransportParallelismSelector.select(nodes: nodes)
        #expect(selection.bottleneckLink == .tailscale)
        #expect(selection.strategy == .adaptivePipelineWithRemoteDraft)
        #expect(selection.tierLabel.contains("Tailscale"))

        // Defaults and fixture swarm are strictly generic (zero hardcoded personal hosts or endpoints)
        #expect(PeerAddressConfig.empty.profiles.isEmpty)
        #expect(PeerAddressConfig.empty.localTailscaleEndpoint == nil)
        let vm = SwarmViewModel(useFixtureSwarm: true, autoStartNetworking: false)
        #expect(vm.manualHost.isEmpty)
        #expect(vm.localTailscaleEndpoint.isEmpty)
        for node in vm.plan.nodes {
            #expect(node.displayName.hasPrefix("Node-"))
            #expect(!node.hostAddress.contains(".ts.net"))
        }
    }

    @Test("Real loopback pairWithAddresses & fetchSignedStatus: fallback skips unreachable host, pins identity independent of address, and exchanges Tailscale alternate")
    func testRealLoopbackMultiAddressPairingPinIndependenceAndTailscaleAdvertisement() async throws {
        let hostID = NodeIdentity()
        let joinerID = NodeIdentity()
        let hostService = PeerDiscoveryService(
            identity: hostID,
            localInfo: LocalHostInfo(displayName: "Host-Mac", chipName: "Apple Silicon", memoryTotalGB: 24, modelIdentifier: "Mac16,1")
        )
        let joinerService = PeerDiscoveryService(
            identity: joinerID,
            localInfo: LocalHostInfo(displayName: "Joiner-Mac", chipName: "Apple Silicon", memoryTotalGB: 24, modelIdentifier: "Mac16,1")
        )
        defer {
            hostService.stopHosting()
            joinerService.stopHosting()
        }

        hostService.setAdvertisedAlternateHosts(["host-mac.example.ts.net", "100.64.0.50"])
        joinerService.setAdvertisedAlternateHosts(["joiner-mac.example.ts.net"])

        let (port, session) = try await hostService.startHosting(port: 0, advertiseBonjour: false)

        // First address is non-routable RFC 5737 documentation IP (times out/fails), second is 127.0.0.1 (succeeds)
        let paired = try await joinerService.pairWithAddresses(
            hosts: ["192.0.2.1", "127.0.0.1", "198.51.100.1"],
            port: port,
            code: session.code,
            perAttemptTimeout: 0.6
        )

        #expect(paired.node.id == hostID.nodeID)
        #expect(paired.node.hostAddress == "127.0.0.1")
        #expect(paired.node.tlsFingerprint == hostID.tlsFingerprint)
        #expect(joinerService.pinnedFingerprint(for: hostID.nodeID) == hostID.tlsFingerprint)

        // Ordered addresses retained for monitoring fallback
        #expect(joinerService.orderedAddresses(for: hostID.nodeID) == ["192.0.2.1", "127.0.0.1", "198.51.100.1"])

        // Advertised Tailscale endpoints exchanged over the wire and classified as .tailscale
        let hostAlts = joinerService.alternatePaths(for: hostID.nodeID)
        #expect(hostAlts.contains { $0.host == "host-mac.example.ts.net" && $0.linkType == LinkType.tailscale })
        #expect(hostAlts.contains { $0.host == "100.64.0.50" && $0.linkType == LinkType.tailscale })

        // Verify pin independence across addresses: fetchSignedStatus using "localhost" (different host string than "127.0.0.1")
        // after skipping an unreachable first entry verifies the exact same TLS identity fingerprint.
        let statusOutcome = try await joinerService.fetchSignedStatus(
            hosts: ["192.0.2.2", "localhost"],
            port: port,
            code: paired.clusterPSK,
            expectedFingerprint: hostID.tlsFingerprint,
            perAttemptTimeout: 0.6
        )
        #expect(statusOutcome.host == "localhost")
        #expect(statusOutcome.envelope.verify(expectedFingerprint: hostID.tlsFingerprint) == true)
    }
}
