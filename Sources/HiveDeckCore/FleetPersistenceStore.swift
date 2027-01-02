import Foundation
import CryptoKit

public struct PersistedIdentityRecord: Codable, Equatable, Sendable {
    public var nodeID: String
    public var privateKeyBase64: String

    public init(nodeID: String, privateKeyBase64: String) {
        self.nodeID = nodeID
        self.privateKeyBase64 = privateKeyBase64
    }
}

public struct PersistedPeerRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var chipName: String
    public var memoryTotalGB: Double
    public var hostAddress: String
    public var port: UInt16
    public var linkType: LinkType
    public var linkRTTMs: Double
    public var linkGoodputGbps: Double
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var clusterPSK: String
    public var computeRole: ComputeRole
    public var resilience: ResilienceFlags
    public var lastSeen: Date
    public var footnote: String
    public var wasStandby: Bool
    /// Other known paths (hosts) on which this peer was previously reached or advertised (link fallback).
    public var alternateHosts: [String]?
    public var localModelsEnabled: Bool?

    public init(
        id: String,
        displayName: String,
        chipName: String,
        memoryTotalGB: Double,
        hostAddress: String,
        port: UInt16,
        linkType: LinkType,
        linkRTTMs: Double,
        linkGoodputGbps: Double,
        tlsFingerprint: String,
        publicKeyBase64: String,
        clusterPSK: String,
        computeRole: ComputeRole,
        resilience: ResilienceFlags,
        lastSeen: Date,
        footnote: String,
        wasStandby: Bool,
        alternateHosts: [String]? = nil,
        localModelsEnabled: Bool? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.chipName = chipName
        self.memoryTotalGB = memoryTotalGB
        self.hostAddress = hostAddress
        self.port = port
        self.linkType = linkType
        self.linkRTTMs = linkRTTMs
        self.linkGoodputGbps = linkGoodputGbps
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.clusterPSK = clusterPSK
        self.computeRole = computeRole
        self.resilience = resilience
        self.lastSeen = lastSeen
        self.footnote = footnote
        self.wasStandby = wasStandby
        self.alternateHosts = alternateHosts
        self.localModelsEnabled = localModelsEnabled
    }

    public init(node: SwarmNode, publicKeyBase64: String, clusterPSK: String, alternateHosts: [String]? = nil) {
        self.id = node.id
        self.displayName = node.displayName
        self.chipName = node.chipName
        self.memoryTotalGB = node.memoryTotalGB
        self.hostAddress = node.hostAddress
        self.port = node.port
        self.linkType = node.linkType
        self.linkRTTMs = node.linkRTTMs
        self.linkGoodputGbps = node.linkGoodputGbps
        self.tlsFingerprint = node.tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.clusterPSK = clusterPSK
        self.computeRole = node.computeRole
        self.resilience = node.resilience
        self.lastSeen = node.lastSeen
        self.footnote = node.footnote
        self.wasStandby = node.lifecycleState == .standby || node.lifecycleState == .paired || node.computeRole == .standby
        self.alternateHosts = alternateHosts
        self.localModelsEnabled = node.localModelsEnabled
    }

    /// Reconstructs a persisted remote peer as OFFLINE on launch until the background reconnect probe confirms liveness.
    public func toOfflineSwarmNode() -> SwarmNode {
        SwarmNode(
            id: id,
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
            lifecycleState: .offline,
            tlsFingerprint: tlsFingerprint,
            isLocal: false,
            lastSeen: lastSeen,
            telemetry: NodeTelemetrySnapshot(
                timestamp: lastSeen,
                gpuUtilizationPercent: 0,
                memoryUsedGB: 0,
                memoryTotalGB: memoryTotalGB,
                kvCacheHitRate: nil,
                decodeTokPerSec: 0,
                prefillTokPerSec: 0,
                thermal: .nominal
            ),
            footnote: footnote.isEmpty ? "saved peer · reconnecting" : footnote,
            localModelsEnabled: localModelsEnabled ?? true
        )
    }
}

public struct PersistedFleetRecord: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var clusterID: String
    public var clusterPSK: String?
    public var revision: Int
    public var modelID: String
    public var estimatedModelGB: Double
    public var distributionMode: MLXDistributionMode
    public var localComputeRole: ComputeRole?
    public var localResilience: ResilienceFlags?
    public var localModelsEnabled: Bool?
    public var peers: [PersistedPeerRecord]
    public var savedAt: Date

    public init(
        schemaVersion: Int = 1,
        clusterID: String,
        clusterPSK: String? = nil,
        revision: Int,
        modelID: String,
        estimatedModelGB: Double,
        distributionMode: MLXDistributionMode,
        localComputeRole: ComputeRole? = nil,
        localResilience: ResilienceFlags? = nil,
        localModelsEnabled: Bool? = nil,
        peers: [PersistedPeerRecord],
        savedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.clusterID = clusterID
        self.clusterPSK = clusterPSK
        self.revision = revision
        self.modelID = modelID
        self.estimatedModelGB = estimatedModelGB
        self.distributionMode = distributionMode
        self.localComputeRole = localComputeRole
        self.localResilience = localResilience
        self.localModelsEnabled = localModelsEnabled
        self.peers = peers
        self.savedAt = savedAt
    }
}

/// Atomically persists paired & transitively learned peers + local node identity under
/// ~/Library/Application Support/HiveDeck/ (or an injected URL for isolated unit tests).
public final class FleetPersistenceStore: @unchecked Sendable {
    public let storeURL: URL
    public let identityURL: URL
    private let lock = NSLock()

    public static func defaultStoreURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("HiveDeck", isDirectory: true)
            .appendingPathComponent("fleet.json")
    }

    public init(storeURL: URL = FleetPersistenceStore.defaultStoreURL()) {
        self.storeURL = storeURL
        self.identityURL = storeURL.deletingLastPathComponent().appendingPathComponent("identity.json")
    }

    public func load() -> PersistedFleetRecord? {
        lock.withLock {
            guard let data = try? Data(contentsOf: storeURL) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try? decoder.decode(PersistedFleetRecord.self, from: data)
        }
    }

    public func save(_ record: PersistedFleetRecord) throws {
        try lock.withLock {
            let dir = storeURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(record)
            try data.write(to: storeURL, options: .atomic)
        }
    }

    public func removePeer(id: String) throws {
        try lock.withLock {
            guard let data = try? Data(contentsOf: storeURL) else { return }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard var record = try? decoder.decode(PersistedFleetRecord.self, from: data) else { return }
            record.peers.removeAll { $0.id == id }
            record.savedAt = Date()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let encoded = try encoder.encode(record)
            try encoded.write(to: storeURL, options: .atomic)
        }
    }

    /// Loads or creates a persistent Ed25519 NodeIdentity so TLS pins stay valid across relaunches.
    public func loadOrCreateIdentity() -> NodeIdentity {
        lock.withLock {
            let decoder = JSONDecoder()
            if let data = try? Data(contentsOf: identityURL),
               let rec = try? decoder.decode(PersistedIdentityRecord.self, from: data),
               let keyData = Data(base64Encoded: rec.privateKeyBase64),
               let signer = try? Curve25519.Signing.PrivateKey(rawRepresentation: keyData) {
                return NodeIdentity(nodeID: rec.nodeID, signer: signer)
            }
            let fresh = NodeIdentity()
            let rec = PersistedIdentityRecord(
                nodeID: fresh.nodeID,
                privateKeyBase64: fresh.signer.rawRepresentation.base64EncodedString()
            )
            let dir = identityURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let encoded = try? encoder.encode(rec) {
                try? encoded.write(to: identityURL, options: .atomic)
            }
            return fresh
        }
    }
}
