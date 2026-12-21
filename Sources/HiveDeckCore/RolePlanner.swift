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

        let owners = visible.filter { $0.resilience.owner }
        if !visible.isEmpty && owners.isEmpty {
            issues.append(ValidationIssue(severity: .warning, message: "No Owner resilience role assigned; plan mutations lack an authority node."))
        }

        let doctors = visible.filter { $0.resilience.doctor }
        if !visible.isEmpty && doctors.isEmpty {
            issues.append(ValidationIssue(severity: .warning, message: "No Doctor resilience role assigned; automated self-heal monitoring is disabled."))
        }

        let witnesses = visible.filter { $0.resilience.witness }
        if visible.count >= 2 && witnesses.isEmpty {
            issues.append(ValidationIssue(severity: .warning, message: "No Witness resilience role assigned; quorum tie-breaking is inactive."))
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
}
