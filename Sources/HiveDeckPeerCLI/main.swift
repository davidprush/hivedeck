import Foundation
import HiveDeckCore
import HiveDeckDiscovery
import HiveDeckTelemetry
import HiveDeckMLX
import HiveDeckResilience

@main
struct HiveDeckPeerCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "telemetry"

        do {
            switch command {
            case "telemetry":
                let collector = UserlandTelemetryCollector()
                let id = NodeIdentity()
                let signed = try collector.signedSample(using: id)
                let verified = signed.verify(expectedFingerprint: id.tlsFingerprint)
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                let data = try enc.encode(signed)
                print(String(decoding: data, as: UTF8.self))
                fputs("signature_verified=\(verified)\n", stderr)

            case "host":
                let port = parseUInt16(args, flag: "--port") ?? 0
                let code = parseString(args, flag: "--code") ?? "482913"
                let name = parseString(args, flag: "--name") ?? "Peer-Host"
                let detected = LocalHostDetector.detect()
                let info = LocalHostInfo(
                    displayName: name,
                    chipName: detected.chipName,
                    memoryTotalGB: detected.memoryTotalGB,
                    modelIdentifier: detected.modelIdentifier
                )
                let collector = UserlandTelemetryCollector()
                let service = PeerDiscoveryService(identity: NodeIdentity(), localInfo: info)
                service.setTelemetryProvider { collector.sample() }
                let (boundPort, session) = try await service.startHosting(port: port, fixedPairingCode: code, advertiseBonjour: false)
                print("HOST_READY port=\(boundPort) code=\(session.code) fingerprint=\(service.identity.tlsFingerprint)")
                fflush(stdout)
                // Stay alive until SIGTERM/SIGINT or 30 seconds
                try await Task.sleep(for: .seconds(30))

            case "pair":
                guard let host = parseString(args, flag: "--host"),
                      let port = parseUInt16(args, flag: "--port"),
                      let code = parseString(args, flag: "--code") else {
                    fputs("Usage: HiveDeckPeerCLI pair --host <host> --port <port> --code <6-digits>\n", stderr)
                    exit(2)
                }
                let name = parseString(args, flag: "--name") ?? "Peer-Joiner"
                let detected = LocalHostDetector.detect()
                let info = LocalHostInfo(
                    displayName: name,
                    chipName: detected.chipName,
                    memoryTotalGB: detected.memoryTotalGB,
                    modelIdentifier: detected.modelIdentifier
                )
                let service = PeerDiscoveryService(identity: NodeIdentity(), localInfo: info)
                let paired = try await service.pairWithHost(host: host, port: port, code: code)
                let fetched = try await service.fetchSignedStatus(
                    host: host,
                    port: port,
                    code: code,
                    expectedFingerprint: paired.node.tlsFingerprint
                )
                print("PAIR_OK peer=\(paired.node.displayName) tls_pin=\(paired.node.tlsFingerprint.prefix(16)) gpu=\(fetched.payload.gpuUtilizationPercent)% mem=\(fetched.payload.memoryUsedGB)/\(fetched.payload.memoryTotalGB)GB swap=\(fetched.payload.swapUsedMB)MB thermal=\(fetched.payload.thermal.rawValue) signed_ok=true")

            case "verify-e2e":
                let modelID = parseString(args, flag: "--model") ?? "mlx-community/Qwen2.5-0.5B-Instruct-4bit"
                let prompt = parseString(args, flag: "--prompt") ?? "State in one short sentence what unified memory means on Apple Silicon."
                try await runEndToEndVerification(modelID: modelID, prompt: prompt)

            default:
                fputs("Unknown command: \(command). Supported: telemetry, host, pair, verify-e2e\n", stderr)
                exit(2)
            }
        } catch {
            fputs("ERROR: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runEndToEndVerification(modelID: String, prompt: String) async throws {
        let detected = LocalHostDetector.detect()
        let collectorA = UserlandTelemetryCollector()
        let collectorB = UserlandTelemetryCollector()

        let infoA = LocalHostInfo(displayName: "Node-A", chipName: detected.chipName, memoryTotalGB: detected.memoryTotalGB, modelIdentifier: detected.modelIdentifier)
        let infoB = LocalHostInfo(displayName: "Node-B", chipName: detected.chipName, memoryTotalGB: detected.memoryTotalGB, modelIdentifier: detected.modelIdentifier)

        let peerA = PeerDiscoveryService(identity: NodeIdentity(), localInfo: infoA)
        let peerB = PeerDiscoveryService(identity: NodeIdentity(), localInfo: infoB)
        peerA.setTelemetryProvider { collectorA.sample() }
        peerB.setTelemetryProvider { collectorB.sample() }

        let (portA, sessionA) = try await peerA.startHosting(port: 0, advertiseBonjour: false)
        defer { peerA.stopHosting() }

        // 1. Verify wrong 6-digit code is rejected
        let wrongCode = sessionA.code == "000000" ? "999999" : "000000"
        var wrongCodeRejected = false
        do {
            _ = try await peerB.pairWithHost(host: "localhost", port: portA, code: wrongCode)
        } catch {
            wrongCodeRejected = true
        }
        guard wrongCodeRejected else {
            throw PairingError.rejected("Wrong pairing code was unexpectedly accepted!")
        }

        // 2. Verify valid 6-digit TLS-pinned pairing succeeds
        let paired = try await peerB.pairWithHost(host: "localhost", port: portA, code: sessionA.code)
        let signedStatus = try await peerB.fetchSignedStatus(
            host: "localhost",
            port: portA,
            code: sessionA.code,
            expectedFingerprint: paired.node.tlsFingerprint
        )

        // 3. Build 3-node plan (Node-A Coordinator/Owner, Node-B Sharded Worker/Doctor, Node-C Standby/Witness)
        let nodeA = SwarmNode(
            id: peerA.identity.nodeID,
            displayName: "Node-A",
            chipName: detected.chipName,
            memoryTotalGB: detected.memoryTotalGB,
            hostAddress: "localhost",
            port: portA,
            linkType: .loopback,
            linkRTTMs: paired.node.linkRTTMs,
            linkGoodputGbps: paired.node.linkGoodputGbps,
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: false, witness: false),
            lifecycleState: .active,
            tlsFingerprint: peerA.identity.tlsFingerprint,
            isLocal: true,
            telemetry: signedStatus.payload
        )
        let nodeB = SwarmNode(
            id: peerB.identity.nodeID,
            displayName: "Node-B",
            chipName: detected.chipName,
            memoryTotalGB: detected.memoryTotalGB,
            hostAddress: "localhost",
            port: 0,
            linkType: .loopback,
            linkRTTMs: paired.node.linkRTTMs,
            linkGoodputGbps: paired.node.linkGoodputGbps,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            tlsFingerprint: peerB.identity.tlsFingerprint,
            isLocal: false,
            telemetry: collectorB.sample()
        )
        let nodeC = SwarmNode(
            id: "standby-witness-node",
            displayName: "Node-C",
            chipName: detected.chipName,
            memoryTotalGB: detected.memoryTotalGB,
            hostAddress: "node-c.local",
            port: 0,
            linkType: .ethernet,
            linkRTTMs: 0.7,
            linkGoodputGbps: 1.0,
            computeRole: .standby,
            resilience: ResilienceFlags(owner: false, doctor: false, witness: true),
            lifecycleState: .standby,
            tlsFingerprint: "11223344556677889900aabbccddeeff",
            isLocal: false,
            telemetry: collectorB.sample()
        )

        let plan = SwarmPlan(modelID: modelID, estimatedModelGB: 0.25, distributionMode: .pipeline, nodes: [nodeA, nodeB, nodeC])

        // 4. Run real verified MLX inference + Parity Gate
        let mlx = MLXRuntimeEngine()
        let (mlxReady, mlxDetail) = await mlx.checkRuntimeReadiness()
        let parity = try await mlx.runParityGate(
            prompt: prompt,
            modelID: modelID,
            maxTokens: 32,
            plan: plan,
            telemetryCollector: collectorA
        )

        // 5. Run Doctor Audit + Witness Lease Attestation + Self-Heal Gate (simulate Node-B worker drop)
        let resilience = ResilienceEngine()
        let doctor = resilience.runDoctorAudit(plan: plan, mlxReady: mlxReady, mlxDetail: mlxDetail, parityResult: parity)
        let lease = try resilience.attestLease(plan: plan, witnessIdentity: peerB.identity)
        let leaseVerified = lease.verify(expectedFingerprint: peerB.identity.tlsFingerprint)

        let (healedPlan, healEvent) = resilience.executeSelfHeal(
            plan: plan,
            failedNodeID: nodeB.id,
            reason: "Simulated worker drop",
            speculator: mlx.speculator
        )

        let summary: [String: Any] = [
            "pairing_wrong_code_rejected": wrongCodeRejected,
            "pairing_tls_pinned": paired.node.tlsFingerprint == peerA.identity.tlsFingerprint,
            "signed_status_verified": signedStatus.verify(expectedFingerprint: peerA.identity.tlsFingerprint),
            "telemetry_gpu_util_percent": signedStatus.payload.gpuUtilizationPercent,
            "telemetry_mem_used_gb": signedStatus.payload.memoryUsedGB,
            "telemetry_mem_total_gb": signedStatus.payload.memoryTotalGB,
            "telemetry_swap_used_mb": signedStatus.payload.swapUsedMB,
            "telemetry_thermal": signedStatus.payload.thermal.rawValue,
            "telemetry_power": signedStatus.payload.powerSource,
            "mlx_ready": mlxReady,
            "mlx_detail": mlxDetail,
            "parity_gate_passed": parity.passed,
            "parity_single_node_decode_tps": parity.singleNodeDecodeTokPerSec,
            "parity_swarm_decode_tps": parity.swarmDecodeTokPerSec,
            "parity_speedup_ratio": parity.speedupRatio,
            "parity_rollbacks": parity.rollbackCount,
            "parity_output": parity.swarmOutput,
            "doctor_overall_passed": doctor.overallPassed,
            "doctor_pass_count": doctor.passCount,
            "witness_lease_verified": leaseVerified,
            "self_heal_promoted_node": healEvent.promotedNodeName ?? "none",
            "self_heal_recovered_state": healedPlan.swarmState.rawValue,
            "self_heal_actions": healEvent.actionsTaken
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: jsonData, as: UTF8.self))

        guard parity.passed && doctor.overallPassed && leaseVerified && healedPlan.swarmState == .serving else {
            exit(1)
        }
    }

    private static func parseString(_ args: [String], flag: String) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func parseUInt16(_ args: [String], flag: String) -> UInt16? {
        guard let s = parseString(args, flag: flag) else { return nil }
        return UInt16(s)
    }
}
