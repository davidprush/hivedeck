import Foundation

/// Authoritative member entry in a signed HiveDeck cluster roster.
public struct ClusterRosterMember: Codable, Equatable, Sendable, Identifiable {
    public var id: String { nodeID }
    public var nodeID: String
    public var displayName: String
    public var chipName: String
    public var memoryTotalGB: Double
    public var hostAddress: String
    public var port: UInt16
    public var linkType: LinkType
    public var linkRTTMs: Double
    public var linkGoodputGbps: Double
    public var computeRole: ComputeRole
    public var resilience: ResilienceFlags
    public var lifecycleState: NodeLifecycleState
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var lastSeen: Date
    public var telemetry: NodeTelemetrySnapshot
    public var footnote: String
    /// Nil when a legacy roster omitted the field. Merge keeps the locally known value in that case.
    public var localModelsEnabled: Bool?

    public init(
        nodeID: String,
        displayName: String,
        chipName: String,
        memoryTotalGB: Double,
        hostAddress: String,
        port: UInt16,
        linkType: LinkType,
        linkRTTMs: Double,
        linkGoodputGbps: Double,
        computeRole: ComputeRole,
        resilience: ResilienceFlags,
        lifecycleState: NodeLifecycleState,
        tlsFingerprint: String,
        publicKeyBase64: String = "",
        lastSeen: Date = Date(),
        telemetry: NodeTelemetrySnapshot = NodeTelemetrySnapshot(),
        footnote: String = "",
        localModelsEnabled: Bool? = true
    ) {
        self.nodeID = nodeID
        self.displayName = displayName
        self.chipName = chipName
        self.memoryTotalGB = memoryTotalGB
        self.hostAddress = hostAddress
        self.port = port
        self.linkType = linkType
        self.linkRTTMs = linkRTTMs
        self.linkGoodputGbps = linkGoodputGbps
        self.computeRole = computeRole
        self.resilience = resilience
        self.lifecycleState = lifecycleState
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.lastSeen = lastSeen
        self.telemetry = telemetry
        self.footnote = footnote
        self.localModelsEnabled = localModelsEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case nodeID, displayName, chipName, memoryTotalGB, hostAddress, port
        case linkType, linkRTTMs, linkGoodputGbps, computeRole, resilience
        case lifecycleState, tlsFingerprint, publicKeyBase64, lastSeen
        case telemetry, footnote, localModelsEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodeID = try c.decode(String.self, forKey: .nodeID)
        displayName = try c.decode(String.self, forKey: .displayName)
        chipName = try c.decode(String.self, forKey: .chipName)
        memoryTotalGB = try c.decode(Double.self, forKey: .memoryTotalGB)
        hostAddress = try c.decode(String.self, forKey: .hostAddress)
        port = try c.decode(UInt16.self, forKey: .port)
        linkType = try c.decode(LinkType.self, forKey: .linkType)
        linkRTTMs = try c.decode(Double.self, forKey: .linkRTTMs)
        linkGoodputGbps = try c.decode(Double.self, forKey: .linkGoodputGbps)
        computeRole = try c.decode(ComputeRole.self, forKey: .computeRole)
        resilience = try c.decode(ResilienceFlags.self, forKey: .resilience)
        lifecycleState = try c.decode(NodeLifecycleState.self, forKey: .lifecycleState)
        tlsFingerprint = try c.decode(String.self, forKey: .tlsFingerprint)
        publicKeyBase64 = try c.decode(String.self, forKey: .publicKeyBase64)
        lastSeen = try c.decode(Date.self, forKey: .lastSeen)
        telemetry = try c.decode(NodeTelemetrySnapshot.self, forKey: .telemetry)
        footnote = try c.decode(String.self, forKey: .footnote)
        localModelsEnabled = try c.decodeIfPresent(Bool.self, forKey: .localModelsEnabled)
    }

    public init(from node: SwarmNode, publicKeyBase64: String = "") {
        self.nodeID = node.id
        self.displayName = node.displayName
        self.chipName = node.chipName
        self.memoryTotalGB = node.memoryTotalGB
        self.hostAddress = node.hostAddress
        self.port = node.port
        self.linkType = node.linkType
        self.linkRTTMs = node.linkRTTMs
        self.linkGoodputGbps = node.linkGoodputGbps
        self.computeRole = node.computeRole
        self.resilience = node.resilience
        self.lifecycleState = node.lifecycleState
        self.tlsFingerprint = node.tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.lastSeen = node.lastSeen
        self.telemetry = node.telemetry
        self.footnote = node.footnote
        self.localModelsEnabled = node.localModelsEnabled
    }

    public func toSwarmNode(localNodeID: String) -> SwarmNode {
        let isLocal = (nodeID == localNodeID)
        return SwarmNode(
            id: nodeID,
            displayName: displayName,
            chipName: chipName,
            memoryTotalGB: memoryTotalGB,
            hostAddress: hostAddress,
            port: port,
            linkType: linkType,
            linkRTTMs: linkRTTMs,
            linkGoodputGbps: linkGoodputGbps,
            computeRole: computeRole,
            resilience: resilience,
            lifecycleState: lifecycleState,
            tlsFingerprint: tlsFingerprint,
            isLocal: isLocal,
            lastSeen: lastSeen,
            telemetry: telemetry,
            footnote: isLocal
                ? "this Mac · runs HiveDeck"
                : ((footnote.isEmpty || footnote.lowercased().contains("this mac")) ? "paired · TLS pinned" : footnote),
            localModelsEnabled: localModelsEnabled ?? true
        )
    }
}

/// Epoch/version-stamped cluster roster gossiped across all TLS-pinned peers.
public struct ClusterRosterSnapshot: Codable, Equatable, Sendable {
    public var clusterID: String
    public var epoch: Int
    public var modelID: String
    public var estimatedModelGB: Double
    public var distributionMode: MLXDistributionMode
    public var members: [ClusterRosterMember]
    public var updatedAt: Date

    /// Returns true if this roster omits `localNodeID` (or marks it .removed), indicating unenrollment.
    public func excludesLocalNode(_ localNodeID: String) -> Bool {
        guard let entry = members.first(where: { $0.nodeID == localNodeID }) else {
            return true
        }
        return entry.lifecycleState == .removed
    }

    public init(
        clusterID: String,
        epoch: Int,
        modelID: String,
        estimatedModelGB: Double,
        distributionMode: MLXDistributionMode,
        members: [ClusterRosterMember],
        updatedAt: Date = Date()
    ) {
        self.clusterID = clusterID
        self.epoch = epoch
        self.modelID = modelID
        self.estimatedModelGB = estimatedModelGB
        self.distributionMode = distributionMode
        self.members = members
        self.updatedAt = updatedAt
    }
}

public extension SwarmPlan {
    func hasIdenticalMembershipAndRoles(as other: SwarmPlan) -> Bool {
        let lhs = visibleNodes.map { ($0.id, $0.computeRole, $0.resilience) }.sorted { $0.0 < $1.0 }
        let rhs = other.visibleNodes.map { ($0.id, $0.computeRole, $0.resilience) }.sorted { $0.0 < $1.0 }
        guard lhs.count == rhs.count else { return false }
        for (a, b) in zip(lhs, rhs) {
            if a.0 != b.0 || a.1 != b.1 || a.2 != b.2 { return false }
        }
        return true
    }

    func toClusterRoster(clusterID: String, publicKeys: [String: String] = [:]) -> ClusterRosterSnapshot {
        ClusterRosterSnapshot(
            clusterID: clusterID,
            epoch: revision,
            modelID: modelID,
            estimatedModelGB: estimatedModelGB,
            distributionMode: distributionMode,
            members: visibleNodes.map { ClusterRosterMember(from: $0, publicKeyBase64: publicKeys[$0.id] ?? "") },
            updatedAt: updatedAt
        )
    }

    /// Merges an incoming verified ClusterRosterSnapshot into this local plan.
    /// - If incoming.epoch > local.revision (or forceAdopt == true, e.g. when joining an existing swarm):
    ///   adopts authoritative roles, membership, modelID, and distributionMode from incoming roster,
    ///   while keeping fresher local telemetry for localNodeID and fresher remote telemetry by timestamp.
    /// - If incoming.epoch <= local.revision and !forceAdopt:
    ///   keeps local authoritative roles, but still merges any newer telemetry snapshots and newly discovered members.
    func merging(roster: ClusterRosterSnapshot, localNodeID: String, forceAdopt: Bool = false) -> SwarmPlan {
        var next = self
        let existingByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })

        if forceAdopt || roster.epoch > revision {
            next.revision = max(roster.epoch, 1)
            next.modelID = roster.modelID
            next.estimatedModelGB = roster.estimatedModelGB
            next.distributionMode = roster.distributionMode
            next.updatedAt = roster.updatedAt

            var mergedNodes: [SwarmNode] = []
            for member in roster.members {
                var node = member.toSwarmNode(localNodeID: localNodeID)
                // Hard invariant: local node must NEVER be dropped, removed, or marked offline by a remote snapshot.
                if node.isLocal && (node.lifecycleState == .offline || node.lifecycleState == .removed) {
                    node.lifecycleState = existingByID[node.id]?.lifecycleState ?? .active
                    if node.lifecycleState == .offline || node.lifecycleState == .removed {
                        node.lifecycleState = .active
                    }
                }
                if let prev = existingByID[node.id] {
                    // Local Mac's own localModelsEnabled capability flag is always authoritative.
                    // A legacy roster that omitted the field must not re-enable a paired Mac this Mac already disabled.
                    if node.isLocal {
                        node.localModelsEnabled = prev.localModelsEnabled
                    } else if member.localModelsEnabled == nil {
                        node.localModelsEnabled = prev.localModelsEnabled
                    }
                    // Reachability is determined by local probes/traffic; never regress a live active peer to OFFLINE from another peer's stale snapshot.
                    if !node.isLocal && prev.lifecycleState == .active && node.lifecycleState == .offline {
                        node.lifecycleState = .active
                    }
                    // Reachability is owned by local authenticated probes: roster gossip must not resurrect a
                    // peer this Mac has marked OFFLINE (that caused repeated OFFLINE/reconnect feed entries).
                    if !node.isLocal && prev.lifecycleState == .offline && node.lifecycleState != .removed {
                        node.lifecycleState = .offline
                    }
                    // Keep the locally observed link in use (for peers and for this Mac itself) rather than a
                    // remote snapshot's view of the path.
                    node.linkType = prev.linkType
                    if !node.isLocal {
                        if !prev.hostAddress.isEmpty && prev.hostAddress.lowercased() != "localhost" {
                            node.hostAddress = prev.hostAddress
                        }
                    }
                    if node.isLocal && prev.telemetry.memoryUsedGB > 0 && prev.telemetry.timestamp >= node.telemetry.timestamp {
                        node.telemetry = prev.telemetry
                    } else if node.telemetry.memoryUsedGB <= 0 && prev.telemetry.memoryUsedGB > 0 {
                        node.telemetry = prev.telemetry
                    } else if prev.telemetry.timestamp > node.telemetry.timestamp && prev.telemetry.memoryUsedGB > 0 {
                        node.telemetry = prev.telemetry
                    }
                    if node.port == 0 && prev.port > 0 { node.port = prev.port }
                    if (node.hostAddress.isEmpty || node.hostAddress == "localhost") && !prev.hostAddress.isEmpty && prev.hostAddress != "localhost" {
                        node.hostAddress = prev.hostAddress
                    }
                } else {
                    node.dropSenderPath()
                }
                if !node.isLocal && node.hostAddress.lowercased() == "localhost" {
                    // "localhost" in a roster is the sender's own Mac, not this one.
                    node.hostAddress = existingByID[node.id]?.hostAddress ?? ""
                }
                mergedNodes.append(node)
            }

            // Preserve any existing non-removed local peers not explicitly mentioned in the incoming roster
            let incomingIDs = Set(roster.members.map(\.nodeID))
            for prev in nodes where prev.lifecycleState != .removed && !incomingIDs.contains(prev.id) {
                var copy = prev
                if copy.computeRole == .coordinator && mergedNodes.contains(where: { $0.lifecycleState == .active && $0.computeRole == .coordinator }) {
                    copy.computeRole = .shardedWorker
                    copy.resilience.owner = false
                }
                mergedNodes.append(copy)
            }

            // Ensure local node is always present
            if !mergedNodes.contains(where: { $0.id == localNodeID }), let localPrev = existingByID[localNodeID] {
                var localCopy = localPrev
                if mergedNodes.contains(where: { $0.lifecycleState == .active && $0.computeRole == .coordinator }) {
                    localCopy.computeRole = .shardedWorker
                    localCopy.resilience.owner = false
                }
                mergedNodes.append(localCopy)
            }

            next.nodes = mergedNodes
        } else {
            // Same or older epoch: merge fresher telemetry & any missing members without overwriting newer roles
            var updatedNodes = next.nodes
            for member in roster.members {
                if let idx = updatedNodes.firstIndex(where: { $0.id == member.nodeID }) {
                    if updatedNodes[idx].id != localNodeID {
                        // Do not resurrect a locally OFFLINE peer from gossip; only authenticated contact
                        // (probe ack / inbound signed status) brings it back online.
                        let incomingHasRealMem = member.telemetry.memoryUsedGB > 0
                        let localMissingMem = updatedNodes[idx].telemetry.memoryUsedGB <= 0
                        if incomingHasRealMem && (localMissingMem || member.telemetry.timestamp >= updatedNodes[idx].telemetry.timestamp) {
                            updatedNodes[idx].telemetry = member.telemetry
                        }
                        if member.lastSeen > updatedNodes[idx].lastSeen {
                            updatedNodes[idx].lastSeen = member.lastSeen
                        }
                        if member.port > 0 && updatedNodes[idx].port != member.port {
                            updatedNodes[idx].port = member.port
                        }
                        let lowerHost = member.hostAddress.lowercased()
                        let isValidRemoteHost = !member.hostAddress.isEmpty && lowerHost != "localhost"
                        if isValidRemoteHost && (updatedNodes[idx].hostAddress.isEmpty || updatedNodes[idx].hostAddress.lowercased() == "localhost") {
                            updatedNodes[idx].hostAddress = member.hostAddress
                        }
                    }
                } else {
                    var added = member.toSwarmNode(localNodeID: localNodeID)
                    added.dropSenderPath()
                    if added.computeRole == .coordinator && updatedNodes.contains(where: { $0.lifecycleState == .active && $0.computeRole == .coordinator }) {
                        added.computeRole = .shardedWorker
                        added.resilience.owner = false
                    }
                    updatedNodes.append(added)
                }
            }
            next.nodes = updatedNodes
        }

        // Guarantee single-Coordinator invariant
        let activeCoords = next.nodes.indices.filter {
            next.nodes[$0].lifecycleState == .active && next.nodes[$0].computeRole == .coordinator
        }
        if activeCoords.count > 1 {
            // Keep the first coordinator (prefer Owner if present), demote extras to shardedWorker
            let keeper = activeCoords.first(where: { next.nodes[$0].resilience.owner }) ?? activeCoords[0]
            for idx in activeCoords where idx != keeper {
                next.nodes[idx].computeRole = .shardedWorker
            }
        }

        return next
    }
}

private extension SwarmNode {
    /// For a peer first seen through another Mac's roster: its label, LOCAL included, is the sender's path, not ours.
    /// It stays unknown (with the matching nominal bandwidth) until this Mac identifies the path itself, and the
    /// sender's "localhost" is not an address of the peer.
    mutating func dropSenderPath() {
        guard !isLocal else { return }
        linkType = .unknown
        linkGoodputGbps = 0.5
        if hostAddress.lowercased() == "localhost" { hostAddress = "" }
    }
}
