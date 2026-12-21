import Foundation
import HiveDeckCore
import HiveDeckTelemetry
import HiveDeckMLX

public struct HealthCheckItem: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable {
        case pass = "PASS"
        case warn = "WARN"
        case fail = "FAIL"
    }

    public let id: String
    public let name: String
    public let status: Status
    public let detail: String

    public init(id: String = UUID().uuidString, name: String, status: Status, detail: String) {
        self.id = id
        self.name = name
        self.status = status
        self.detail = detail
    }
}

public struct DoctorHealthReport: Equatable, Sendable {
    public let checkedAt: Date
    public let checks: [HealthCheckItem]

    public var overallPassed: Bool {
        !checks.contains(where: { $0.status == .fail })
    }

    public var passCount: Int { checks.filter { $0.status == .pass }.count }
    public var warnCount: Int { checks.filter { $0.status == .warn }.count }
    public var failCount: Int { checks.filter { $0.status == .fail }.count }

    public init(checkedAt: Date = Date(), checks: [HealthCheckItem]) {
        self.checkedAt = checkedAt
        self.checks = checks
    }
}

public struct QuorumStatus: Equatable, Sendable {
    public let hasQuorum: Bool
    public let ownersCount: Int
    public let doctorsCount: Int
    public let witnessesCount: Int
    public let leaseEpoch: Int
    public let summary: String

    public init(hasQuorum: Bool, ownersCount: Int, doctorsCount: Int, witnessesCount: Int, leaseEpoch: Int, summary: String) {
        self.hasQuorum = hasQuorum
        self.ownersCount = ownersCount
        self.doctorsCount = doctorsCount
        self.witnessesCount = witnessesCount
        self.leaseEpoch = leaseEpoch
        self.summary = summary
    }
}

public struct SelfHealEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let timestamp: Date
    public let failedNodeID: String
    public let failedNodeName: String
    public let reason: String
    public let actionsTaken: [String]
    public let recoveredSwarmState: SwarmState
    public let fellBackToPlainDecode: Bool
    public let promotedNodeName: String?

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        failedNodeID: String,
        failedNodeName: String,
        reason: String,
        actionsTaken: [String],
        recoveredSwarmState: SwarmState,
        fellBackToPlainDecode: Bool,
        promotedNodeName: String?
    ) {
        self.id = id
        self.timestamp = timestamp
        self.failedNodeID = failedNodeID
        self.failedNodeName = failedNodeName
        self.reason = reason
        self.actionsTaken = actionsTaken
        self.recoveredSwarmState = recoveredSwarmState
        self.fellBackToPlainDecode = fellBackToPlainDecode
        self.promotedNodeName = promotedNodeName
    }
}

public struct SwarmLeaseAttestation: Codable, Equatable, Sendable {
    public let epoch: Int
    public let ownerNodeID: String
    public let coordinatorNodeID: String
    public let witnessNodeIDs: [String]
    public let issuedAt: Date

    public init(epoch: Int, ownerNodeID: String, coordinatorNodeID: String, witnessNodeIDs: [String], issuedAt: Date = Date()) {
        self.epoch = epoch
        self.ownerNodeID = ownerNodeID
        self.coordinatorNodeID = coordinatorNodeID
        self.witnessNodeIDs = witnessNodeIDs
        self.issuedAt = issuedAt
    }
}

public final class ResilienceEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var leaseEpoch: Int = 1
    private var eventLog: [SelfHealEvent] = []

    public init() {}

    public var selfHealEvents: [SelfHealEvent] {
        lock.withLock { eventLog }
    }

    public func currentEpoch() -> Int {
        lock.withLock { leaseEpoch }
    }

    /// Owner authority check: verifies at least one visible node holds the Owner toggle.
    public func hasOwnerAuthority(in plan: SwarmPlan) -> Bool {
        plan.visibleNodes.contains(where: { $0.resilience.owner })
    }

    /// Witness quorum verification (lightweight tie-breaker, zero GPU allocation).
    public func verifyQuorum(in plan: SwarmPlan) -> QuorumStatus {
        let visible = plan.visibleNodes
        let owners = visible.filter { $0.resilience.owner }.count
        let doctors = visible.filter { $0.resilience.doctor }.count
        let witnesses = visible.filter { $0.resilience.witness }.count
        let epoch = currentEpoch()

        let hasQuorum: Bool
        if visible.count <= 1 {
            hasQuorum = owners >= 1
        } else {
            // Quorum holds when we have an Owner plus at least one Doctor or Witness tie-breaker
            hasQuorum = owners >= 1 && (witnesses >= 1 || doctors >= 1)
        }

        let summary = hasQuorum
            ? "Quorum healthy (epoch \(epoch): \(owners) Owner, \(doctors) Doctor, \(witnesses) Witness)."
            : "Quorum degraded (epoch \(epoch): assign Owner + Doctor/Witness for tie-breaking)."

        return QuorumStatus(
            hasQuorum: hasQuorum,
            ownersCount: owners,
            doctorsCount: doctors,
            witnessesCount: witnesses,
            leaseEpoch: epoch,
            summary: summary
        )
    }

    /// Witness signs a lease attestation for the active Owner + Coordinator.
    public func attestLease(plan: SwarmPlan, witnessIdentity: NodeIdentity) throws -> SignedStatusEnvelope<SwarmLeaseAttestation> {
        let epoch = lock.withLock {
            leaseEpoch += 1
            return leaseEpoch
        }
        let ownerID = plan.visibleNodes.first(where: { $0.resilience.owner })?.id ?? witnessIdentity.nodeID
        let coordID = plan.activeNodes.first(where: { $0.computeRole == .coordinator })?.id ?? ownerID
        let witnesses = plan.visibleNodes.filter { $0.resilience.witness }.map(\.id)
        let lease = SwarmLeaseAttestation(epoch: epoch, ownerNodeID: ownerID, coordinatorNodeID: coordID, witnessNodeIDs: witnesses)
        return try witnessIdentity.sign(lease)
    }

    /// Doctor automated health audit covering links, TLS pins, memory/swap, thermal, MLX readiness, and parity.
    public func runDoctorAudit(
        plan: SwarmPlan,
        mlxReady: Bool,
        mlxDetail: String,
        parityResult: ParityGateResult?
    ) -> DoctorHealthReport {
        var checks: [HealthCheckItem] = []
        let planner = RolePlanner()
        let planIssues = planner.validate(plan)

        let planErrors = planIssues.filter { $0.severity == .error }
        checks.append(HealthCheckItem(
            name: "Role Plan & Single-Coordinator Invariant",
            status: planErrors.isEmpty ? .pass : .fail,
            detail: planErrors.isEmpty
                ? "Valid plan (rev \(plan.revision), \(plan.activeNodes.count) active, \(plan.shardCount) shard(s))."
                : planErrors.map(\.message).joined(separator: " ")
        ))

        let remoteNodes = plan.visibleNodes.filter { !$0.isLocal }
        let unpinned = remoteNodes.filter { $0.tlsFingerprint.isEmpty }
        checks.append(HealthCheckItem(
            name: "TLS Identity Pinning",
            status: unpinned.isEmpty ? .pass : .fail,
            detail: remoteNodes.isEmpty
                ? "Single local Mac active; ready for 6-digit TLS-pinned pairing."
                : (unpinned.isEmpty ? "All \(remoteNodes.count) paired peer(s) TLS-pinned." : "\(unpinned.count) peer(s) missing TLS fingerprint.")
        ))

        let maxSwap = plan.visibleNodes.map(\.telemetry.swapUsedMB).max() ?? 0
        checks.append(HealthCheckItem(
            name: "Unified Memory & Swap Guard (< 2048 MB)",
            status: maxSwap < 1800 ? .pass : (maxSwap < 2048 ? .warn : .fail),
            detail: String(format: "Peak swap %.1f MB across %d node(s).", maxSwap, plan.visibleNodes.count)
        ))

        let worstThermal = plan.visibleNodes.map(\.telemetry.thermal).first(where: { $0 == .critical || $0 == .serious })
        checks.append(HealthCheckItem(
            name: "Thermal State",
            status: worstThermal == .critical ? .fail : (worstThermal == .serious ? .warn : .pass),
            detail: worstThermal.map { "Elevated thermal state: \($0.rawValue)." } ?? "All nodes Nominal/Fair."
        ))

        let quorum = verifyQuorum(in: plan)
        checks.append(HealthCheckItem(
            name: "Owner / Doctor / Witness Ring",
            status: quorum.hasQuorum ? .pass : .warn,
            detail: quorum.summary
        ))

        checks.append(HealthCheckItem(
            name: "MLX Apple Silicon Runtime",
            status: mlxReady ? .pass : .warn,
            detail: mlxDetail
        ))

        if let parity = parityResult {
            checks.append(HealthCheckItem(
                name: "Single-Mac Parity Gate",
                status: parity.passed ? .pass : .fail,
                detail: parity.summary
            ))
        } else {
            checks.append(HealthCheckItem(
                name: "Single-Mac Parity Gate",
                status: .warn,
                detail: "Not yet run in this session."
            ))
        }

        return DoctorHealthReport(checks: checks)
    }

    /// Self-Heal Gate: auto-drains a failed/degraded node, promotes Standby if available,
    /// falls back to plain decode if Draft node dropped, and ensures a healthy Coordinator remains.
    public func executeSelfHeal(
        plan: SwarmPlan,
        failedNodeID: String,
        reason: String,
        speculator: AdaptiveSpeculator? = nil
    ) -> (updatedPlan: SwarmPlan, event: SelfHealEvent) {
        var next = plan
        var actions: [String] = []
        var fellBackToPlain = false
        var promotedName: String? = nil

        guard let failedIdx = next.nodes.firstIndex(where: { $0.id == failedNodeID }) else {
            let event = SelfHealEvent(
                failedNodeID: failedNodeID,
                failedNodeName: "Unknown",
                reason: reason,
                actionsTaken: ["Node not found; no changes made."],
                recoveredSwarmState: next.swarmState,
                fellBackToPlainDecode: false,
                promotedNodeName: nil
            )
            return (next, event)
        }

        let failedName = next.nodes[failedIdx].displayName
        let failedRole = next.nodes[failedIdx].computeRole

        // 1. Auto-drain failed node to standby
        next.nodes[failedIdx].lifecycleState = .standby
        next.nodes[failedIdx].computeRole = .standby
        next.nodes[failedIdx].telemetry.decodeTokPerSec = 0
        actions.append("Auto-drained \(failedName) (\(failedRole.rawValue)) to Standby.")

        // 2. If Draft / Speculator dropped, fall back to plain decode (depth = 0)
        if failedRole == .draftSpeculator {
            speculator?.setPlainDecodeFallback()
            fellBackToPlain = true
            actions.append("Fell back to lossless plain MLX decode (draft depth 0).")
        }

        // 3. If Sharded Worker dropped, promote a healthy Standby node if one exists
        if failedRole == .shardedWorker {
            if let standbyIdx = next.nodes.firstIndex(where: {
                $0.id != failedNodeID && ($0.lifecycleState == .standby || $0.lifecycleState == .paired)
            }) {
                next.nodes[standbyIdx].lifecycleState = .active
                next.nodes[standbyIdx].computeRole = .shardedWorker
                promotedName = next.nodes[standbyIdx].displayName
                actions.append("Promoted Standby node \(next.nodes[standbyIdx].displayName) to MLX Sharded Worker.")
            } else {
                next.distributionMode = .singleNode
                actions.append("No Standby available; switched MLX distribution to single-node serving.")
            }
        }

        // 4. If Coordinator dropped, elect a new Coordinator (prefer Owner or active Sharded Worker)
        if failedRole == .coordinator {
            if let electIdx = next.nodes.firstIndex(where: { $0.id != failedNodeID && $0.lifecycleState == .active && $0.resilience.owner })
                ?? next.nodes.firstIndex(where: { $0.id != failedNodeID && $0.lifecycleState == .active })
                ?? next.nodes.firstIndex(where: { $0.id != failedNodeID && $0.lifecycleState != .removed }) {
                next.nodes[electIdx].lifecycleState = .active
                next.nodes[electIdx].computeRole = .coordinator
                promotedName = next.nodes[electIdx].displayName
                actions.append("Owner/Witness elected \(next.nodes[electIdx].displayName) as new Coordinator.")
            }
        }

        // 5. Ensure at least one Owner remains
        if !next.visibleNodes.contains(where: { $0.resilience.owner }),
           let coordIdx = next.nodes.firstIndex(where: { $0.lifecycleState == .active && $0.computeRole == .coordinator }) {
            next.nodes[coordIdx].resilience.owner = true
            actions.append("Transferred Owner authority to \(next.nodes[coordIdx].displayName).")
        }

        next.revision += 1
        next.updatedAt = Date()

        let event = SelfHealEvent(
            failedNodeID: failedNodeID,
            failedNodeName: failedName,
            reason: reason,
            actionsTaken: actions,
            recoveredSwarmState: next.swarmState,
            fellBackToPlainDecode: fellBackToPlain,
            promotedNodeName: promotedName
        )

        lock.withLock {
            leaseEpoch += 1
            eventLog.insert(event, at: 0)
            if eventLog.count > 25 { eventLog.removeLast() }
        }

        return (next, event)
    }
}
