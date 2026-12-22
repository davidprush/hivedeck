import Foundation

public struct ValidationIssue: Equatable, Sendable, Identifiable {
    public enum Severity: String, Sendable {
        case error
        case warning
    }
    public let id: String
    public let severity: Severity
    public let message: String

    public init(id: String = UUID().uuidString, severity: Severity, message: String) {
        self.id = id
        self.severity = severity
        self.message = message
    }
}

public enum LifecycleActionKind: String, Sendable {
    case join = "Join"
    case drain = "Drain"
    case remove = "Remove"
    case changeComputeRole = "Change Compute Role"
    case toggleResilience = "Toggle Resilience Role"
    case reassignRoles = "Reassign Roles"
}

public struct PlanActionPreview: Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: LifecycleActionKind
    public let nodeID: String
    public let nodeName: String
    public let summary: String
    public let warnings: [ValidationIssue]
    public let proposedPlan: SwarmPlan

    public init(
        id: String = UUID().uuidString,
        kind: LifecycleActionKind,
        nodeID: String,
        nodeName: String,
        summary: String,
        warnings: [ValidationIssue],
        proposedPlan: SwarmPlan
    ) {
        self.id = id
        self.kind = kind
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.summary = summary
        self.warnings = warnings
        self.proposedPlan = proposedPlan
    }
}

public struct UndoRecord: Equatable, Sendable, Identifiable {
    public let id: String
    public let description: String
    public let previousPlan: SwarmPlan
    public let timestamp: Date

    public init(id: String = UUID().uuidString, description: String, previousPlan: SwarmPlan, timestamp: Date = Date()) {
        self.id = id
        self.description = description
        self.previousPlan = previousPlan
        self.timestamp = timestamp
    }
}

public struct RolePlanner: Sendable {
    public init() {}

    public func validate(_ plan: SwarmPlan) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        let active = plan.activeNodes
        let visible = plan.visibleNodes

        let coordinators = active.filter { $0.computeRole == .coordinator }
        if !active.isEmpty && coordinators.isEmpty {
            issues.append(ValidationIssue(severity: .error, message: "Swarm requires exactly one active Coordinator."))
        } else if coordinators.count > 1 {
            issues.append(ValidationIssue(severity: .error, message: "Multiple active Coordinators detected (\(coordinators.count)); only one is allowed."))
        }

        let shardNodes = active.filter { $0.computeRole == .coordinator || $0.computeRole == .shardedWorker }
        let usableMemoryGB = shardNodes.reduce(0.0) { $0 + ($1.memoryTotalGB * 0.72) }
        if !shardNodes.isEmpty && plan.estimatedModelGB > usableMemoryGB {
            issues.append(ValidationIssue(
                severity: .error,
                message: String(format: "Model (%.1f GB) exceeds safe unified memory budget (%.1f GB across %d shard nodes).", plan.estimatedModelGB, usableMemoryGB, shardNodes.count)
            ))
        }

        let online = plan.onlineNodes
        let owners = online.filter { $0.resilience.owner }
        if !online.isEmpty && owners.isEmpty {
            issues.append(ValidationIssue(severity: .warning, message: "No online Owner resilience role assigned; plan mutations lack an authority node."))
        }

        let doctors = online.filter { $0.resilience.doctor }
        if !online.isEmpty && doctors.isEmpty {
            issues.append(ValidationIssue(severity: .warning, message: "No online Doctor resilience role assigned; automated self-heal monitoring is disabled."))
        }

        let witnesses = online.filter { $0.resilience.witness }
        if !online.isEmpty && witnesses.isEmpty {
            issues.append(ValidationIssue(severity: .warning, message: "No online Witness resilience role assigned; quorum tie-breaking is inactive."))
        }

        return issues
    }

    public func previewComputeRoleChange(plan: SwarmPlan, nodeID: String, newRole: ComputeRole) -> PlanActionPreview? {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var next = plan
        let nodeName = next.nodes[idx].displayName
        let oldRole = next.nodes[idx].computeRole

        if newRole == .coordinator {
            // Demote any existing coordinator to shardedWorker so single-coordinator invariant holds
            for i in next.nodes.indices where i != idx && next.nodes[i].computeRole == .coordinator && next.nodes[i].lifecycleState == .active {
                next.nodes[i].computeRole = .shardedWorker
            }
        }

        next.nodes[idx].computeRole = newRole
        if newRole == .standby {
            next.nodes[idx].lifecycleState = .standby
        } else if next.nodes[idx].lifecycleState == .standby || next.nodes[idx].lifecycleState == .paired {
            next.nodes[idx].lifecycleState = .active
        }
        next.revision += 1
        next.updatedAt = Date()

        let issues = validate(next)
        return PlanActionPreview(
            kind: .changeComputeRole,
            nodeID: nodeID,
            nodeName: nodeName,
            summary: "Change \(nodeName) from \(oldRole.rawValue) to \(newRole.rawValue) (applies on next request).",
            warnings: issues,
            proposedPlan: next
        )
    }

    public func previewToggleResilience(plan: SwarmPlan, nodeID: String, role: ResilienceRole) -> PlanActionPreview? {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var next = plan
        let nodeName = next.nodes[idx].displayName
        let enabling = !next.nodes[idx].resilience.isEnabled(role)
        next.nodes[idx].resilience.toggle(role)
        next.revision += 1
        next.updatedAt = Date()

        let issues = validate(next)
        return PlanActionPreview(
            kind: .toggleResilience,
            nodeID: nodeID,
            nodeName: nodeName,
            summary: "\(enabling ? "Enable" : "Disable") \(role.rawValue) resilience role on \(nodeName).",
            warnings: issues,
            proposedPlan: next
        )
    }

    public func previewJoin(plan: SwarmPlan, nodeID: String) -> PlanActionPreview? {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var next = plan
        let nodeName = next.nodes[idx].displayName
        next.nodes[idx].lifecycleState = .active
        if next.nodes[idx].computeRole == .standby {
            let hasCoordinator = next.activeNodes.contains(where: { $0.computeRole == .coordinator })
            next.nodes[idx].computeRole = hasCoordinator ? .shardedWorker : .coordinator
        }
        next.revision += 1
        next.updatedAt = Date()
        let issues = validate(next)
        return PlanActionPreview(
            kind: .join,
            nodeID: nodeID,
            nodeName: nodeName,
            summary: "Join \(nodeName) into active MLX swarm as \(next.nodes[idx].computeRole.rawValue).",
            warnings: issues,
            proposedPlan: next
        )
    }

    public func previewDrain(plan: SwarmPlan, nodeID: String) -> PlanActionPreview? {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var next = plan
        let nodeName = next.nodes[idx].displayName
        let wasCoordinator = next.nodes[idx].computeRole == .coordinator
        next.nodes[idx].lifecycleState = .standby
        next.nodes[idx].computeRole = .standby
        next.nodes[idx].telemetry.decodeTokPerSec = 0

        if wasCoordinator {
            if let promoteIdx = next.nodes.firstIndex(where: { $0.id != nodeID && $0.lifecycleState == .active && $0.computeRole == .shardedWorker }) {
                next.nodes[promoteIdx].computeRole = .coordinator
            }
        }
        next.revision += 1
        next.updatedAt = Date()
        let issues = validate(next)
        return PlanActionPreview(
            kind: .drain,
            nodeID: nodeID,
            nodeName: nodeName,
            summary: "Drain in-flight MLX requests on \(nodeName) and transition it to Standby.",
            warnings: issues,
            proposedPlan: next
        )
    }

    public func previewRemove(plan: SwarmPlan, nodeID: String) -> PlanActionPreview? {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var next = plan
        let nodeName = next.nodes[idx].displayName
        let wasCoordinator = next.nodes[idx].computeRole == .coordinator
        next.nodes[idx].lifecycleState = .removed
        next.nodes[idx].computeRole = .standby
        next.nodes[idx].resilience = ResilienceFlags()

        if wasCoordinator {
            if let promoteIdx = next.nodes.firstIndex(where: { $0.id != nodeID && $0.lifecycleState == .active }) {
                next.nodes[promoteIdx].computeRole = .coordinator
            }
        }
        next.revision += 1
        next.updatedAt = Date()
        let issues = validate(next)
        return PlanActionPreview(
            kind: .remove,
            nodeID: nodeID,
            nodeName: nodeName,
            summary: "Unenroll and remove \(nodeName) from this swarm (can be undone).",
            warnings: issues,
            proposedPlan: next
        )
    }

    /// Transfers Layer 1/2 roles from an offline (or any source) node onto a surviving online node,
    /// preserving the target node's existing Layer 2 resilience roles (multi-role absorption).
    public func previewReassignRoles(plan: SwarmPlan, fromNodeID: String, toNodeID: String) -> PlanActionPreview? {
        guard fromNodeID != toNodeID,
              let fromIdx = plan.nodes.firstIndex(where: { $0.id == fromNodeID }),
              let toIdx = plan.nodes.firstIndex(where: { $0.id == toNodeID }),
              plan.nodes[toIdx].lifecycleState != .offline,
              plan.nodes[toIdx].lifecycleState != .removed else {
            return nil
        }

        var next = plan
        let fromName = next.nodes[fromIdx].displayName
        let toName = next.nodes[toIdx].displayName
        let sourceRes = next.nodes[fromIdx].resilience
        let sourceCompute = next.nodes[fromIdx].computeRole

        var transferred: [String] = []

        if sourceCompute == .coordinator {
            for i in next.nodes.indices where i != toIdx && next.nodes[i].computeRole == .coordinator && next.nodes[i].lifecycleState == .active {
                next.nodes[i].computeRole = .shardedWorker
            }
            next.nodes[toIdx].computeRole = .coordinator
            next.nodes[toIdx].lifecycleState = .active
            transferred.append("Coordinator")
        } else if sourceCompute != .standby && (next.nodes[toIdx].computeRole == .standby || next.nodes[toIdx].lifecycleState != .active) {
            next.nodes[toIdx].computeRole = sourceCompute
            next.nodes[toIdx].lifecycleState = .active
            transferred.append(sourceCompute.rawValue)
        }

        if sourceRes.owner {
            next.nodes[toIdx].resilience.owner = true
            transferred.append("Owner")
        }
        if sourceRes.doctor {
            next.nodes[toIdx].resilience.doctor = true
            transferred.append("Doctor")
        }
        if sourceRes.witness {
            next.nodes[toIdx].resilience.witness = true
            transferred.append("Witness")
        }

        // If the offline node had already had its roles cleared during auto-failover, ensure target holds missing online resilience roles.
        if transferred.isEmpty {
            if !next.onlineNodes.contains(where: { $0.resilience.owner }) {
                next.nodes[toIdx].resilience.owner = true
                transferred.append("Owner")
            }
            if !next.onlineNodes.contains(where: { $0.resilience.doctor }) {
                next.nodes[toIdx].resilience.doctor = true
                transferred.append("Doctor")
            }
            if !next.onlineNodes.contains(where: { $0.resilience.witness }) {
                next.nodes[toIdx].resilience.witness = true
                transferred.append("Witness")
            }
            if transferred.isEmpty {
                // Transfer any remaining compute role intent or grant Witness/Doctor backup on target
                if !next.nodes[toIdx].resilience.witness {
                    next.nodes[toIdx].resilience.witness = true
                    transferred.append("Witness")
                } else if !next.nodes[toIdx].resilience.doctor {
                    next.nodes[toIdx].resilience.doctor = true
                    transferred.append("Doctor")
                }
            }
        }

        // Visibly clear all transferred roles off the offline node
        next.nodes[fromIdx].resilience = ResilienceFlags()
        next.nodes[fromIdx].computeRole = .standby
        next.revision += 1
        next.updatedAt = Date()

        let roleDesc = transferred.isEmpty ? "roles" : transferred.joined(separator: " + ")
        let issues = validate(next)
        return PlanActionPreview(
            kind: .reassignRoles,
            nodeID: fromNodeID,
            nodeName: fromName,
            summary: "Reassigned \(roleDesc) from \(fromName) to \(toName).",
            warnings: issues,
            proposedPlan: next
        )
    }

    /// Marks a node OFFLINE (preserving it as a dimmed card with zeroed live telemetry) and automatically
    /// fails over Coordinator/Owner and any orphaned Layer 2 roles onto surviving online node(s).
    public func markNodeOfflineAndFailover(plan: SwarmPlan, nodeID: String) -> (plan: SwarmPlan, summary: String?) {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }),
              !plan.nodes[idx].isLocal,
              plan.nodes[idx].lifecycleState != .removed else {
            return (plan, nil)
        }

        var next = plan
        let failedName = next.nodes[idx].displayName
        let wasCoordinator = next.nodes[idx].computeRole == .coordinator
        let oldRes = next.nodes[idx].resilience

        next.nodes[idx].lifecycleState = .offline
        next.nodes[idx].telemetry.gpuUtilizationPercent = 0
        next.nodes[idx].telemetry.memoryUsedGB = 0
        next.nodes[idx].telemetry.kvCacheHitRate = nil
        next.nodes[idx].telemetry.decodeTokPerSec = 0
        next.nodes[idx].telemetry.prefillTokPerSec = 0

        let onlineIndices = next.nodes.indices.filter {
            $0 != idx && next.nodes[$0].lifecycleState != .offline && next.nodes[$0].lifecycleState != .removed
        }

        var actions: [String] = []
        if let primaryIdx = onlineIndices.first(where: { next.nodes[$0].computeRole == .coordinator })
            ?? onlineIndices.first(where: { next.nodes[$0].resilience.owner })
            ?? onlineIndices.first(where: { next.nodes[$0].lifecycleState == .active })
            ?? onlineIndices.first {

            // Fail over Coordinator if needed
            if wasCoordinator || !onlineIndices.contains(where: { next.nodes[$0].computeRole == .coordinator && next.nodes[$0].lifecycleState == .active }) {
                next.nodes[primaryIdx].lifecycleState = .active
                next.nodes[primaryIdx].computeRole = .coordinator
                next.nodes[idx].computeRole = .standby
                actions.append("Coordinator failed over to \(next.nodes[primaryIdx].displayName)")
            }

            // Fail over Owner if no online node holds Owner
            if oldRes.owner || !onlineIndices.contains(where: { next.nodes[$0].resilience.owner }) {
                next.nodes[primaryIdx].resilience.owner = true
                next.nodes[idx].resilience.owner = false
                if oldRes.owner {
                    actions.append("Owner absorbed by \(next.nodes[primaryIdx].displayName)")
                }
            }

            // Absorb orphaned Doctor onto surviving online node (prefer secondary online node if 2+, else primary)
            if oldRes.doctor && !onlineIndices.contains(where: { next.nodes[$0].resilience.doctor }) {
                let docTarget = onlineIndices.first(where: { $0 != primaryIdx }) ?? primaryIdx
                next.nodes[docTarget].resilience.doctor = true
                next.nodes[idx].resilience.doctor = false
                actions.append("Doctor absorbed by \(next.nodes[docTarget].displayName)")
            }

            // Absorb orphaned Witness onto surviving online node (prefer primary/coordinator or surviving node)
            if oldRes.witness && !onlineIndices.contains(where: { next.nodes[$0].resilience.witness }) {
                let witTarget = onlineIndices.first(where: { $0 != primaryIdx && !next.nodes[$0].resilience.doctor }) ?? primaryIdx
                next.nodes[witTarget].resilience.witness = true
                next.nodes[idx].resilience.witness = false
                actions.append("Witness absorbed by \(next.nodes[witTarget].displayName)")
            }

            // Clear offline node's compute role to standby when its roles were absorbed
            if !actions.isEmpty {
                next.nodes[idx].computeRole = .standby
                next.nodes[idx].resilience = ResilienceFlags()
            }

            // Update distribution mode cleanly for single surviving node
            let activeShards = next.nodes.filter {
                $0.lifecycleState == .active && ($0.computeRole == .coordinator || $0.computeRole == .shardedWorker)
            }.count
            next.distributionMode = activeShards >= 2 ? .pipeline : .singleNode
        }

        // Only increment clusterEpoch when actual role assignments changed (never on transient offline flaps)
        if !actions.isEmpty {
            next.revision += 1
            next.updatedAt = Date()
        }
        let detail = actions.isEmpty
            ? "\(failedName) unreachable · marked OFFLINE (swarm continues serving)"
            : "\(failedName) offline · " + actions.joined(separator: " · ") + " · swarm serving"
        return (next, detail)
    }

    /// Restores a previously OFFLINE node when it comes back online, preserving the single-Coordinator invariant.
    public func markNodeOnline(plan: SwarmPlan, nodeID: String, telemetry: NodeTelemetrySnapshot? = nil) -> (plan: SwarmPlan, reconnected: Bool) {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == nodeID }),
              plan.nodes[idx].lifecycleState == .offline else {
            return (plan, false)
        }

        var next = plan
        let prevRole = next.nodes[idx].computeRole
        let hasOnlineCoordinator = next.onlineNodes.contains(where: { $0.computeRole == .coordinator && $0.lifecycleState == .active })
        if next.nodes[idx].computeRole == .coordinator && hasOnlineCoordinator {
            next.nodes[idx].computeRole = .shardedWorker
        } else if next.nodes[idx].computeRole == .standby {
            next.nodes[idx].computeRole = hasOnlineCoordinator ? .shardedWorker : .coordinator
        }
        next.nodes[idx].lifecycleState = .active
        next.nodes[idx].lastSeen = Date()
        if let telemetry {
            next.nodes[idx].telemetry = telemetry
        }

        let activeShards = next.nodes.filter {
            $0.lifecycleState == .active && ($0.computeRole == .coordinator || $0.computeRole == .shardedWorker)
        }.count
        if activeShards >= 2 {
            next.distributionMode = .pipeline
        }
        // Only increment clusterEpoch if a compute role actually changed (never on routine reconnect!)
        if next.nodes[idx].computeRole != prevRole {
            next.revision += 1
            next.updatedAt = Date()
        }
        return (next, true)
    }
}
